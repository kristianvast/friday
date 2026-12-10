use std::fmt;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Instant, SystemTime};

use friday_platform::{CharRange, TextField};
use tokio::sync::watch;

use crate::mask::mask_secrets;
use crate::memory::Memory;
use crate::settings::Settings;
use crate::talk::Route;

use super::deliver::{snapshot_focused, target_from_field};
use super::field_face::{VoiceFaceInput, compute_field_face};
use super::ports::{DictationTranscriber, WindowContextProvider, WriterModel};
use super::state::{ActiveEditor, WriterState, apply_status, mode_from_editor};
use super::text_ops::format_edit_bar_words;
use super::types::{
    ClarifyTurn, EDIT_IDLE_HINT, EditBarWords, RECENT_WORDS_TTL_SECS, UiRect, WriterError,
    WriterMode, WriterOutcome, WriterTarget, WriterUiSnapshot,
};

pub struct WriterDeps {
    pub field: Arc<dyn TextField>,
    pub model: Arc<dyn WriterModel>,
    pub memory: Arc<Memory>,
    pub settings: Arc<Settings>,
    pub window_context: Arc<dyn WindowContextProvider>,
    pub dictation: Arc<dyn DictationTranscriber>,
}

impl fmt::Debug for WriterDeps {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("WriterDeps").finish_non_exhaustive()
    }
}

#[derive(Debug)]
pub struct WriterService {
    pub(super) deps: WriterDeps,
    state: Mutex<WriterState>,
    pub(super) ui_tx: watch::Sender<WriterUiSnapshot>,
}

impl WriterService {
    pub fn new(deps: WriterDeps) -> Self {
        let (ui_tx, _) = watch::channel(WriterUiSnapshot::default());
        Self {
            deps,
            state: Mutex::new(WriterState::default()),
            ui_tx,
        }
    }

    pub fn subscribe_ui(&self) -> watch::Receiver<WriterUiSnapshot> {
        self.ui_tx.subscribe()
    }

    pub fn snapshot_ui(&self) -> WriterUiSnapshot {
        self.with_state(|s| s.ui.clone())
    }

    pub fn is_editing(&self) -> bool {
        self.with_state(|s| s.editor.is_some())
    }

    pub fn is_busy(&self) -> bool {
        self.with_state(|s| s.busy)
    }

    pub fn notice(&self) -> String {
        self.with_state(|s| s.notice.clone())
    }

    pub fn clarify_question(&self) -> Option<String> {
        self.with_state(|s| s.editor.as_ref().and_then(|e| e.clarify_question.clone()))
    }

    pub fn recent_words(&self) -> String {
        self.recent_words_at(SystemTime::now())
    }

    pub fn recent_words_at(&self, now: SystemTime) -> String {
        let Some(words) = self.with_state(|s| s.last_words.clone()) else {
            return String::new();
        };
        let Ok(elapsed) = now.duration_since(words.at) else {
            return String::new();
        };
        if elapsed.as_secs() >= RECENT_WORDS_TTL_SECS {
            return String::new();
        }
        format_edit_bar_words(
            &mask_secrets(&words.text),
            &words.app,
            elapsed.as_secs() / 60,
        )
    }

    pub fn route_for_press(&self, voice_active: bool) -> Route {
        if self.is_editing() {
            Route::Editor
        } else if voice_active {
            Route::Conversation
        } else if matches!(self.deps.field.focused(), Ok(Some(_))) {
            Route::Field
        } else {
            Route::Voice
        }
    }

    pub fn open_edit(&self) -> Result<WriterUiSnapshot, WriterError> {
        if self.is_busy() {
            return Err(WriterError::Busy);
        }
        let target = match snapshot_focused(&*self.deps.field) {
            Ok(target) => target,
            Err(WriterError::PasswordField) => {
                self.set_status(WriterError::PasswordField.to_string(), None);
                return Err(WriterError::PasswordField);
            }
            Err(err) => return Err(err),
        };
        let anchor = target.bounds.map(UiRect::from);
        let editor = ActiveEditor {
            target,
            instruction: None,
            dictated: false,
            clarifications: Vec::new(),
            clarify_messages: Vec::new(),
            clarify_question: None,
            hint: EDIT_IDLE_HINT.to_owned(),
            listening: false,
            transcribing: false,
            mic_level: 0.0,
        };
        let snap = self.with_state(|s| {
            s.notice.clear();
            s.ui.mode = mode_from_editor(&editor);
            s.ui.anchor = anchor;
            s.editor = Some(editor);
            self.sync_field_face_locked(s, None, VoiceFaceInput::default());
            s.ui.clone()
        });
        let _sent = self.ui_tx.send(snap.clone());
        Ok(snap)
    }

    pub async fn submit_edit(
        &self,
        instruction: &str,
        dictated: bool,
        guess_if_empty: bool,
    ) -> Result<WriterOutcome, WriterError> {
        let trimmed = instruction.trim();
        let editor = self
            .with_state(|s| s.editor.clone())
            .ok_or(WriterError::NoField)?;
        if trimmed.is_empty() && (!guess_if_empty || editor.clarify_question.is_some()) {
            return Ok(WriterOutcome::Cancelled);
        }
        if !trimmed.is_empty() {
            self.with_state(|s| {
                s.last_words = Some(EditBarWords {
                    text: trimmed.to_owned(),
                    app: editor.target.app.clone(),
                    at: SystemTime::now(),
                });
            });
        }
        let current = match self.deps.field.focused() {
            Ok(Some(field)) if field.secure => {
                self.cancel();
                self.set_status(
                    WriterError::PasswordField.to_string(),
                    editor.target.bounds.map(UiRect::from),
                );
                return Err(WriterError::PasswordField);
            }
            Ok(Some(field)) => target_from_field(field),
            _ => WriterTarget {
                text: String::new(),
                selection: CharRange { start: 0, len: 0 },
                paste: true,
                ..editor.target.clone()
            },
        };
        let (next_instruction, next_dictated, next_clarifications) =
            if let Some(question) = editor.clarify_question {
                let mut turns = editor.clarifications;
                turns.push(ClarifyTurn {
                    question,
                    answer: trimmed.to_owned(),
                });
                (editor.instruction, editor.dictated, turns)
            } else {
                (
                    (!trimmed.is_empty()).then(|| trimmed.to_owned()),
                    dictated,
                    Vec::new(),
                )
            };
        self.execute(
            current,
            next_instruction,
            next_dictated,
            next_clarifications,
        )
        .await
    }

    pub async fn send_edit(&self, draft: &str) -> Result<WriterOutcome, WriterError> {
        self.submit_edit(draft, false, true).await
    }

    pub fn cancel(&self) {
        let snap = self.with_state(|s| {
            s.generation = s.generation.wrapping_add(1);
            s.busy = false;
            s.editor = None;
            s.ui.mode = WriterMode::Hidden;
            s.ui.anchor = None;
            self.sync_field_face_locked(s, None, VoiceFaceInput::default());
            s.ui.clone()
        });
        let _sent = self.ui_tx.send(snap);
    }

    pub(super) fn set_status(&self, text: String, anchor: Option<UiRect>) {
        let snap = self.with_state(|s| {
            apply_status(s, text, anchor);
            self.sync_field_face_locked(s, None, VoiceFaceInput::default());
            s.ui.clone()
        });
        let _sent = self.ui_tx.send(snap);
    }

    pub(super) fn update_editor(&self, mutate: impl FnOnce(&mut ActiveEditor)) {
        let snap = self.with_state(|s| {
            if let Some(editor) = s.editor.as_mut() {
                mutate(editor);
                s.ui.mode = mode_from_editor(editor);
                self.sync_field_face_locked(s, None, VoiceFaceInput::default());
            }
            s.ui.clone()
        });
        let _sent = self.ui_tx.send(snap);
    }

    pub(super) fn sync_field_face_locked(
        &self,
        state: &mut WriterState,
        focused: Option<&friday_platform::FieldText>,
        voice: VoiceFaceInput,
    ) {
        state.ui.field_face = compute_field_face(
            &self.deps.settings,
            &state.ui.mode,
            state.ui.anchor,
            focused,
            voice,
            state.last_key_at,
            Instant::now(),
        );
    }

    pub(super) fn with_state<R>(&self, f: impl FnOnce(&mut WriterState) -> R) -> R {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        f(&mut guard)
    }
}
