use std::fmt;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use tokio::sync::{Notify, broadcast, mpsc, watch};
use tokio::task::JoinSet;
use tokio::time::{Instant, Interval, MissedTickBehavior};

use crate::connections::ConnectedServices;
use crate::home::FridayHome;
use crate::input_tools::InputTools;
use crate::memory::{Memory, MemoryModel};
use crate::plugins::PluginManager;
use crate::provider::Provider;
use crate::screen::ScreenToolHandler;
use crate::settings::Settings;
use crate::voice::latency::LatencyTracker;
use crate::voice::{VoiceEvent, VoiceInput, VoiceSession};

use super::ports::{
    AudioDevice, NullAudioDevice, NullScreenCapture, NullTranscriber, ScreenCapture,
    SessionFactory, TalkOverTranscriber, pcm_level,
};
use super::state::{ActorChannels, RuntimeState};
use super::types::{AgentCommand, AgentConfig, AgentNotice, AgentPhase, AgentState};

pub struct AgentDeps {
    pub settings: Arc<Settings>,
    pub memory: Arc<Memory>,
    pub session_factory: Arc<dyn SessionFactory>,
    pub audio: Arc<dyn AudioDevice>,
    pub screen: Arc<dyn ScreenCapture>,
    pub transcriber: Arc<dyn TalkOverTranscriber>,
    pub plugins: Option<Arc<PluginManager>>,
    pub provider: Option<Arc<Provider>>,
    pub services: Option<Arc<ConnectedServices>>,
    pub memory_model: Option<Arc<dyn MemoryModel>>,
    pub latency: Option<Arc<Mutex<LatencyTracker>>>,
    pub input: Option<Arc<InputTools>>,
    pub desktop: Option<Arc<dyn ScreenToolHandler>>,
}

impl AgentDeps {
    pub fn headless(
        settings: Arc<Settings>,
        memory: Arc<Memory>,
        session_factory: Arc<dyn SessionFactory>,
    ) -> Self {
        let services = settings
            .path()
            .parent()
            .and_then(|dir| dir.to_str())
            .and_then(|dir| FridayHome::resolve_with(Some(dir), None).ok())
            .map(|home| Arc::new(ConnectedServices::new(home, Arc::clone(&settings), None)));
        Self {
            settings,
            memory,
            session_factory,
            audio: Arc::new(NullAudioDevice),
            screen: Arc::new(NullScreenCapture),
            transcriber: Arc::new(NullTranscriber),
            plugins: None,
            provider: None,
            services,
            memory_model: None,
            latency: None,
            input: None,
            desktop: None,
        }
    }
}

impl fmt::Debug for AgentDeps {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("AgentDeps")
            .field("has_plugins", &self.plugins.is_some())
            .field("has_provider", &self.provider.is_some())
            .field("has_memory_model", &self.memory_model.is_some())
            .finish_non_exhaustive()
    }
}

pub(super) struct AgentActor {
    pub(super) config: AgentConfig,
    pub(super) deps: AgentDeps,
    pub(super) state: AgentState,
    pub(super) state_tx: watch::Sender<AgentState>,
    pub(super) notices_tx: broadcast::Sender<AgentNotice>,
    commands: mpsc::Receiver<AgentCommand>,
    pub(super) session: Option<Box<dyn VoiceSession>>,
    pub(super) ch: ActorChannels,
    pub(super) rt: RuntimeState,
    pub(super) background: JoinSet<()>,
    pub(super) playback_notify: Arc<Notify>,
    pub(super) last_activity_at: Instant,
    pub(super) onboarding_greeting: Option<String>,
    pub(super) idle_interval: Interval,
    pub(super) error_reset_at: Option<Instant>,
}

impl AgentActor {
    pub(super) fn new(
        config: AgentConfig,
        deps: AgentDeps,
        state_tx: watch::Sender<AgentState>,
        notices_tx: broadcast::Sender<AgentNotice>,
        commands: mpsc::Receiver<AgentCommand>,
    ) -> Self {
        let mut idle_interval = tokio::time::interval(Duration::from_secs(1));
        idle_interval.set_missed_tick_behavior(MissedTickBehavior::Delay);
        let onboarding_greeting = config.onboarding_greeting.clone();
        Self {
            config,
            deps,
            state: AgentState::default(),
            state_tx,
            notices_tx,
            commands,
            session: None,
            ch: ActorChannels::new(),
            rt: RuntimeState::default(),
            background: JoinSet::new(),
            playback_notify: Arc::new(Notify::new()),
            last_activity_at: Instant::now(),
            onboarding_greeting,
            idle_interval,
            error_reset_at: None,
        }
    }

    pub(super) async fn run(mut self) {
        if !self.config.headless && self.deps.settings.wake_word() {
            let _wake = self.deps.audio.start_wake();
        }
        loop {
            let has_session = self.session.is_some();
            let check_idle = has_session && self.config.idle_timeout.is_some();
            let error_deadline = self.error_reset_at;
            tokio::select! {
                cmd = self.commands.recv() => {
                    let Some(cmd) = cmd else { break };
                    if self.handle_command(cmd).await { break; }
                }
                event = next_session_event(&mut self.session), if has_session => {
                    if let Some(event) = event {
                        self.handle_voice_event(event).await;
                    }
                }
                Some((generation, jpeg)) = self.ch.screen_rx.recv() => {
                    if generation == self.rt.frames_generation && self.session.as_ref().is_some_and(|s| s.is_ready()) {
                        self.rt.frames_sent = self.rt.frames_sent.saturating_add(1);
                        self.send_session(VoiceInput::Frame(jpeg));
                    }
                }
                Some((generation, label)) = self.ch.action_rx.recv() => {
                    if generation == self.rt.tool_generation && self.rt.tool_work.is_some() {
                        self.state.phase = AgentPhase::Acting;
                        self.state.action_text = label;
                        self.publish_state();
                    }
                }
                Some(outcome) = self.ch.tool_result_rx.recv() => {
                    self.finish_tool_batch(outcome).await;
                }
                Some(update) = self.ch.narration_rx.recv() => {
                    self.handle_narration_update(update);
                }
                Some(result) = self.ch.talk_over_rx.recv() => {
                    self.handle_talk_over_result(result).await;
                }
                _ = self.idle_interval.tick(), if check_idle => {
                    self.check_idle().await;
                }
                () = sleep_until_opt(error_deadline), if error_deadline.is_some() => {
                    self.error_reset_at = None;
                    if self.state.phase == AgentPhase::Error {
                        self.state.phase = AgentPhase::Idle;
                        self.state.error_text.clear();
                        self.publish_state();
                    }
                }
            }
        }
        if self.session.is_some() {
            self.end("shutdown").await;
        }
        while self.background.join_next().await.is_some() {}
    }

    async fn handle_command(&mut self, cmd: AgentCommand) -> bool {
        match cmd {
            AgentCommand::Start => self.start(),
            AgentCommand::Say(text) => self.say(&text),
            AgentCommand::Notify(note) => self.notify(note),
            AgentCommand::SendAudio(pcm) => {
                let level = pcm_level(&pcm);
                let heard = self.hear(pcm, level);
                self.state.mic_level = if heard { level } else { 0.0 };
                self.publish_state();
            }
            AgentCommand::FeedMicrophone { pcm, level } => {
                self.rt.mic.count(
                    &mut self.rt.while_speaking,
                    level,
                    self.deps.audio.is_playing(),
                );
                let heard = self.hear(pcm, level);
                self.state.mic_level = if heard { level } else { 0.0 };
                self.publish_state();
            }
            AgentCommand::RawMicLevel(level) => {
                if self.deps.audio.is_playing() {
                    self.rt.while_speaking.raw = self.rt.while_speaking.raw.max(level);
                }
            }
            AgentCommand::OutputLevel(level) => {
                self.state.out_level = level;
                self.publish_state();
            }
            AgentCommand::PlaybackFinished => self.playback_finished().await,
            AgentCommand::Toggle => self.toggle().await,
            AgentCommand::Gesture(event) => self.handle_gesture(event).await,
            AgentCommand::Wake(wake) => self.handle_wake(&wake),
            AgentCommand::Woke(preroll) => self.woke(preroll),
            AgentCommand::TalkKeyDown => self.talk_key_down(),
            AgentCommand::TalkKeyUp { held } => self.talk_key_up(held).await,
            AgentCommand::TalkKeyCancelled => self.talk_key_cancelled().await,
            AgentCommand::End(reason) => self.end(&reason).await,
            AgentCommand::StopEverything => self.stop_everything().await,
            AgentCommand::DropConnection => self.send_session(VoiceInput::DropConnection),
            AgentCommand::SetIdleTimeout(timeout) => {
                self.config.idle_timeout = timeout;
                if timeout.is_some() {
                    self.idle_interval.reset();
                }
            }
            AgentCommand::Metrics(reply) => {
                let _sent = reply.send(self.metrics());
            }
            AgentCommand::Settle(reply) => {
                while self.background.join_next().await.is_some() {}
                let _sent = reply.send(());
            }
            AgentCommand::Shutdown(reply) => {
                if self.session.is_some() {
                    self.end("shutdown").await;
                }
                while self.background.join_next().await.is_some() {}
                let _sent = reply.send(());
                return true;
            }
        }
        false
    }
}

async fn next_session_event(session: &mut Option<Box<dyn VoiceSession>>) -> Option<VoiceEvent> {
    match session {
        Some(active) => active.next_event().await,
        None => std::future::pending().await,
    }
}

async fn sleep_until_opt(deadline: Option<Instant>) {
    match deadline {
        Some(at) => tokio::time::sleep_until(at).await,
        None => std::future::pending().await,
    }
}
