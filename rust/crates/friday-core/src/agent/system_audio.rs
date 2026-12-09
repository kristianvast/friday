use std::collections::VecDeque;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, OnceLock, mpsc};
use std::thread;
use std::time::{Duration, Instant};

use friday_audio::{Audio, AudioError, Captured, DevicePair, PLAYBACK_RATE};
use tokio::sync::watch;

use crate::log::Log;

use super::handle::AgentHandle;
use super::ports::{AudioDevice, f32_to_pcm_le16, pcm_le16_to_f32, pcm_level};

const FRAMES_PER_CHUNK: usize = 4;
const CAPTURE_WAIT: Duration = Duration::from_millis(10);

enum Command {
    Capture(mpsc::SyncSender<Result<(), String>>),
    Meter(bool),
    Play(Vec<f32>),
    Flush,
    Stop,
}

#[derive(Debug)]
pub struct SystemAudio {
    commands: mpsc::Sender<Command>,
    playing: Arc<AtomicBool>,
    agent: Arc<OnceLock<AgentHandle>>,
    mic_level: watch::Receiver<f32>,
}

impl SystemAudio {
    pub fn start() -> std::io::Result<Self> {
        let (commands, inbox) = mpsc::channel();
        let (level, mic_level) = watch::channel(0.0);
        let playing = Arc::new(AtomicBool::new(false));
        let agent = Arc::new(OnceLock::new());
        let worker = Worker {
            inbox,
            playing: Arc::clone(&playing),
            agent: Arc::clone(&agent),
            mic_level: level,
            audio: None,
            capturing: false,
            metering: false,
            sounding: false,
            queued: VecDeque::new(),
            drained_at: Instant::now(),
            chunk: Vec::new(),
            chunk_frames: 0,
            raw_level: 0.0,
        };
        thread::Builder::new()
            .name("friday-audio".to_owned())
            .spawn(move || worker.run())?;
        Ok(Self {
            commands,
            playing,
            agent,
            mic_level,
        })
    }

    pub fn attach(&self, agent: AgentHandle) {
        let _already_attached = self.agent.set(agent);
    }

    pub fn meter(&self, on: bool) {
        self.send(Command::Meter(on));
    }

    pub fn mic_level(&self) -> watch::Receiver<f32> {
        self.mic_level.clone()
    }

    fn send(&self, command: Command) {
        let _worker_gone = self.commands.send(command);
    }
}

impl AudioDevice for SystemAudio {
    fn start_capture(&self) -> Result<(), String> {
        let (reply, opened) = mpsc::sync_channel(1);
        self.send(Command::Capture(reply));
        opened
            .recv()
            .map_err(|_| "The audio thread has stopped.".to_owned())?
    }

    fn stop(&self) {
        self.playing.store(false, Ordering::Relaxed);
        self.send(Command::Stop);
    }

    fn play(&self, pcm_24k_le16: &[u8]) {
        self.playing.store(true, Ordering::Relaxed);
        self.send(Command::Play(pcm_le16_to_f32(pcm_24k_le16)));
    }

    fn flush_playback(&self) {
        self.playing.store(false, Ordering::Relaxed);
        self.send(Command::Flush);
    }

    fn is_playing(&self) -> bool {
        self.playing.load(Ordering::Relaxed)
    }
}

struct Worker {
    inbox: mpsc::Receiver<Command>,
    playing: Arc<AtomicBool>,
    agent: Arc<OnceLock<AgentHandle>>,
    mic_level: watch::Sender<f32>,
    audio: Option<Audio>,
    capturing: bool,
    metering: bool,
    sounding: bool,
    queued: VecDeque<f32>,
    drained_at: Instant,
    chunk: Vec<u8>,
    chunk_frames: usize,
    raw_level: f32,
}

impl Worker {
    fn run(mut self) {
        loop {
            if self.audio.is_none() {
                match self.inbox.recv() {
                    Ok(command) => self.handle(command),
                    Err(mpsc::RecvError) => return,
                }
                continue;
            }
            loop {
                match self.inbox.try_recv() {
                    Ok(command) => self.handle(command),
                    Err(mpsc::TryRecvError::Empty) => break,
                    Err(mpsc::TryRecvError::Disconnected) => return,
                }
            }
            if let Err(error) = self.pump() {
                self.fail(&error);
            }
        }
    }

    fn handle(&mut self, command: Command) {
        match command {
            Command::Capture(reply) => {
                let opened = self.open();
                self.capturing = opened.is_ok();
                let _caller_gone = reply.send(opened);
            }
            Command::Meter(on) => {
                self.metering = on && self.open().is_ok();
                self.close_if_unused();
            }
            Command::Play(samples) => {
                if self.open().is_ok() {
                    self.sounding = true;
                    self.playing.store(true, Ordering::Relaxed);
                    self.queued.extend(samples);
                } else {
                    self.playing.store(false, Ordering::Relaxed);
                }
            }
            Command::Flush => {
                self.silence();
                self.close_if_unused();
            }
            Command::Stop => {
                self.capturing = false;
                self.silence();
                self.close_if_unused();
            }
        }
    }

    fn open(&mut self) -> Result<(), String> {
        if self.audio.is_some() {
            return Ok(());
        }
        match DevicePair::defaults().and_then(|devices| Audio::open(&devices)) {
            Ok(audio) => {
                self.audio = Some(audio);
                self.drained_at = Instant::now();
                Ok(())
            }
            Err(error) => {
                Log::write(&format!("audio: could not open the devices: {error}"));
                Err(format!(
                    "Friday can't use the microphone or speaker: {error}"
                ))
            }
        }
    }

    fn close_if_unused(&mut self) {
        if !self.capturing && !self.metering && !self.sounding {
            self.audio = None;
            self.chunk.clear();
            self.chunk_frames = 0;
            self.mic_level.send_replace(0.0);
        }
    }

    fn silence(&mut self) {
        self.queued.clear();
        if let Some(audio) = &self.audio {
            audio.flush();
        }
        self.drained_at = Instant::now();
        self.sounding = false;
        self.playing.store(false, Ordering::Relaxed);
        if let Some(agent) = self.agent.get() {
            agent.report_output_level(0.0);
        }
    }

    fn pump(&mut self) -> Result<(), AudioError> {
        let Some(audio) = &self.audio else {
            return Ok(());
        };
        if !self.queued.is_empty() {
            let accepted = audio.play(self.queued.make_contiguous())?;
            if accepted > 0 {
                let played: Vec<f32> = self.queued.drain(..accepted).collect();
                let micros = u64::try_from(accepted)
                    .unwrap_or(u64::MAX)
                    .saturating_mul(1_000_000)
                    / u64::from(PLAYBACK_RATE);
                self.drained_at =
                    self.drained_at.max(Instant::now()) + Duration::from_micros(micros);
                if let Some(agent) = self.agent.get() {
                    agent.report_output_level(pcm_level(&f32_to_pcm_le16(&played)));
                }
            }
        }
        let captured = audio.capture(CAPTURE_WAIT)?;
        if let Some(frame) = captured {
            self.heard(&frame);
        }
        if self.sounding && self.queued.is_empty() && Instant::now() >= self.drained_at {
            self.sounding = false;
            self.playing.store(false, Ordering::Relaxed);
            if let Some(agent) = self.agent.get() {
                agent.report_output_level(0.0);
                agent.notify_playback_finished();
            }
            self.close_if_unused();
        }
        Ok(())
    }

    fn heard(&mut self, frame: &Captured) {
        self.raw_level = self
            .raw_level
            .max(pcm_level(&f32_to_pcm_le16(&frame.microphone)));
        if self.capturing {
            self.chunk.extend(f32_to_pcm_le16(&frame.cleaned));
        }
        self.chunk_frames += 1;
        if self.chunk_frames < FRAMES_PER_CHUNK {
            return;
        }
        self.mic_level.send_replace(self.raw_level);
        let pcm = std::mem::take(&mut self.chunk);
        if self.capturing
            && let Some(agent) = self.agent.get()
        {
            let level = pcm_level(&pcm);
            agent.report_raw_mic_level(self.raw_level);
            agent.feed_microphone(pcm, level);
        }
        self.chunk_frames = 0;
        self.raw_level = 0.0;
    }

    fn fail(&mut self, error: &AudioError) {
        Log::write(&format!("audio: the devices stopped: {error}"));
        self.capturing = false;
        self.metering = false;
        self.silence();
        self.close_if_unused();
        if let Some(agent) = self.agent.get() {
            agent.end(format!("the microphone or speaker stopped: {error}"));
        }
    }
}
