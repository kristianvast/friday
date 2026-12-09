mod actor;
mod events;
mod handle;
mod lifecycle;
mod narration;
mod ports;
pub(crate) mod selftest;
mod selftest_flows;
mod selftest_lasso;
mod selftest_memory;
mod selftest_mock;
mod selftest_soak;
mod selftest_timing;
mod selftest_visual;
mod session;
mod state;
mod system_audio;
mod talk_key;
mod talk_over;
mod tool_dispatch;
mod tool_runner;
mod tools;
mod types;

pub use actor::AgentDeps;
pub use handle::AgentHandle;
pub use narration::{PLUGIN_STARTING_MESSAGE, PLUGIN_SUMMARY_MESSAGE, VisualNarration};
pub use ports::{
    AgentFuture, AudioDevice, LiveSessionFactory, NullAudioDevice, NullScreenCapture,
    NullTranscriber, SPEECH_LEVEL, ScreenCapture, SessionFactory, TalkOverTranscriber,
    f32_to_pcm_le16, pcm_le16_to_f32, pcm_level,
};
pub use system_audio::SystemAudio;
pub use talk_key::{DRAWING_NOTE, HOLD_THRESHOLD, KEY_PREROLL, PENDING_AUDIO_LIMIT, WAKE_PREROLL};
pub use talk_over::{
    TALK_OVER_HELD_MAX_BYTES, TALK_OVER_HOP_BYTES, TALK_OVER_LEVEL, TALK_OVER_REPLAY_CHUNK,
    TALK_OVER_SIMILARITY_LIMIT, TALK_OVER_WINDOW_BYTES, TalkOverListener, sounds_like, talks_over,
};
pub use tools::{
    NO_SCREEN, RESULT_LIMIT, ToolHandlerKind, ToolRegistry, refusal, refusal_selftest,
    without_screen,
};
pub use types::{
    AgentConfig, AgentMetrics, AgentNotice, AgentPhase, AgentState, DEFAULT_IDLE_TIMEOUT,
    ERROR_RESET_DELAY, NOISE_LIMIT,
};
