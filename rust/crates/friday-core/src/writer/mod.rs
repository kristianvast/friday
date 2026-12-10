pub mod deliver;
mod dictate_ops;
pub mod dictation;
mod execute;
pub mod field_face;
pub mod ports;
pub mod request;
pub mod selftest;
mod selftest_fixture;
mod selftest_flows;
mod selftest_gestures;
mod selftest_mock;
pub mod service;
mod state;
pub mod text_ops;
mod tools;
pub mod types;

pub use dictation::{
    LazySpeechDictationTranscriber, SpeechDictationTranscriber, dictation_selftest,
    resample_24k_to_16k, synthesize_dictation_16k,
};
pub use field_face::{VoiceFaceInput, compute_field_face, field_face_enabled};
pub use ports::{
    DictationTranscriber, NullDictationTranscriber, NullWindowContext, VertexWriterModel,
    WRITER_TOOL_NAMES, WindowContextProvider, WriterFuture, WriterModel, WriterModelInput,
    WriterToolHandler,
};
pub use request::{PayloadContext, build_payload, classify_request, parse_generation};
pub use selftest::run_writer_scenarios;
pub use selftest_fixture::{MemoryFixtureHarness, MemoryTextField, WriterFixtureHarness};
pub use selftest_gestures::run_gesture_matrix;
pub use service::{WriterDeps, WriterService};
pub use text_ops::{
    apply_replacement, format_edit_bar_words, is_blank, is_draft_unfinished, line_range_at,
    slice_chars,
};
pub use types::{
    CLARIFY_HINT, ClarifyMessage, ClarifyTurn, DICTATING_HINT, EDIT_IDLE_HINT, EditBarWords,
    FIELD_FACE_ENABLED_KEY, FieldFacePhase, FieldFaceSnapshot, Generation, MAX_CLARIFY_ROUNDS,
    NO_FIELD_MESSAGE, PASSWORD_FIELD_MESSAGE, RECENT_WORDS_TTL_SECS, Replacement, Scope,
    TRANSCRIBING_HINT, UiPoint, UiRect, WriterError, WriterMode, WriterOutcome, WriterRequest,
    WriterTarget, WriterUiSnapshot,
};
