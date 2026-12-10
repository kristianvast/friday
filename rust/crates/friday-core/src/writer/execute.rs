use std::collections::HashSet;
use std::time::Instant;

use crate::log::Log;

use super::deliver::deliver_text;
use super::field_face::VoiceFaceInput;
use super::ports::{VertexWriterModel, WriterModelInput};
use super::request::{PayloadContext, build_payload, classify_request, parse_generation};
use super::service::WriterService;
use super::state::{build_clarify_editor, mode_from_editor};
use super::text_ops::is_blank;
use super::types::{
    ClarifyTurn, Generation, Replacement, UiRect, WriterError, WriterMode, WriterOutcome,
    WriterRequest, WriterTarget,
};

impl WriterService {
    pub async fn run_direct(
        &self,
        target: WriterTarget,
        instruction: Option<String>,
        dictated: bool,
    ) -> Result<WriterOutcome, WriterError> {
        self.execute(target, instruction, dictated, Vec::new())
            .await
    }

    pub(super) async fn execute(
        &self,
        target: WriterTarget,
        instruction: Option<String>,
        dictated: bool,
        clarifications: Vec<ClarifyTurn>,
    ) -> Result<WriterOutcome, WriterError> {
        let (generation_id, thinking_ui) = self.with_state(|s| {
            if s.busy {
                return Err(WriterError::Busy);
            }
            s.generation = s.generation.wrapping_add(1);
            s.busy = true;
            s.notice.clear();
            s.ui.mode = WriterMode::Thinking;
            s.ui.anchor = target.bounds.map(UiRect::from);
            self.sync_field_face_locked(s, None, VoiceFaceInput::default());
            Ok((s.generation, s.ui.clone()))
        })?;
        let _sent = self.ui_tx.send(thinking_ui);

        let request = classify_request(target.clone(), instruction, dictated, clarifications);
        let began = Instant::now();
        let outcome = self.generate_and_apply(&request, generation_id).await;
        log_outcome(&target.app, &outcome, began.elapsed().as_millis());
        outcome
    }

    async fn generate_and_apply(
        &self,
        request: &WriterRequest,
        generation_id: u64,
    ) -> Result<WriterOutcome, WriterError> {
        let local = self
            .deps
            .window_context
            .front_window_text()
            .unwrap_or_default();
        let images = if request.target.paste && local.is_empty() {
            self.deps
                .window_context
                .capture_screen_jpeg()
                .await
                .into_iter()
                .collect()
        } else {
            Vec::new()
        };
        let tail: String = local
            .chars()
            .rev()
            .take(600)
            .collect::<String>()
            .chars()
            .rev()
            .collect();
        let recall_query = format!(
            "{}\n{}\n{tail}",
            request.instruction.as_deref().unwrap_or(""),
            request.target.text,
        );
        let mut excluded = HashSet::new();
        let memory_text =
            self.deps
                .memory
                .passive_recall(&recall_query, &mut excluded, 5, Some(false));
        let style_text = self.deps.memory.core();
        let (payload, unfinished, can_clarify) = build_payload(&PayloadContext {
            request,
            window_text: &local,
            memory_text: &memory_text,
            style_text: &style_text,
        });
        let model_input = WriterModelInput {
            instruction: VertexWriterModel::instruction_from_settings(&self.deps.settings),
            prompt: payload.to_string(),
            images,
        };
        let reply = match self.deps.model.generate(model_input).await {
            Ok(reply) => reply,
            Err(err) => {
                if self.is_cancelled(generation_id) {
                    return Ok(WriterOutcome::Cancelled);
                }
                self.finish_with_error(&err, request.target.bounds.map(UiRect::from));
                return Err(err);
            }
        };
        if self.is_cancelled(generation_id) {
            return Ok(WriterOutcome::Cancelled);
        }
        let parsed = match parse_generation(&reply, request, unfinished, can_clarify) {
            Ok(parsed) => parsed,
            Err(err) => {
                self.finish_with_error(&err, request.target.bounds.map(UiRect::from));
                return Err(err);
            }
        };
        match parsed {
            Generation::Clarify(question) => Ok(self.open_clarify(request, question)),
            Generation::Replace(replacement) => {
                self.apply_parsed(request, &replacement, generation_id)
            }
        }
    }

    fn apply_parsed(
        &self,
        request: &WriterRequest,
        replacement: &Replacement,
        generation_id: u64,
    ) -> Result<WriterOutcome, WriterError> {
        if is_blank(&replacement.text) {
            let err = WriterError::EmptyReply;
            self.finish_with_error(&err, request.target.bounds.map(UiRect::from));
            return Err(err);
        }
        let range = if replacement.insert {
            request.target.selection
        } else {
            request.range
        };
        match deliver_text(
            &*self.deps.field,
            &request.target,
            range,
            &replacement.text,
            replacement.erase,
        ) {
            Ok(()) => {
                self.clear_after_success(generation_id);
                Ok(WriterOutcome::Applied {
                    scope: request.scope,
                    inserted: replacement.insert,
                    chars: replacement.text.chars().count(),
                })
            }
            Err(err) => {
                self.finish_with_error(&err, request.target.bounds.map(UiRect::from));
                Err(err)
            }
        }
    }

    fn open_clarify(&self, request: &WriterRequest, question: String) -> WriterOutcome {
        let editor = build_clarify_editor(request, question.clone());
        let snap = self.with_state(|s| {
            s.busy = false;
            s.ui.mode = mode_from_editor(&editor);
            s.ui.anchor = request.target.bounds.map(UiRect::from);
            s.editor = Some(editor);
            self.sync_field_face_locked(s, None, VoiceFaceInput::default());
            s.ui.clone()
        });
        let _sent = self.ui_tx.send(snap);
        WriterOutcome::Clarifying {
            question,
            round: request.clarifications.len() + 1,
        }
    }

    fn is_cancelled(&self, generation_id: u64) -> bool {
        self.with_state(|s| s.generation != generation_id)
    }

    fn clear_after_success(&self, generation_id: u64) {
        let snap = self.with_state(|s| {
            if s.generation == generation_id {
                s.busy = false;
                s.editor = None;
                s.ui.mode = WriterMode::Hidden;
                s.ui.anchor = None;
                self.sync_field_face_locked(s, None, VoiceFaceInput::default());
            }
            s.ui.clone()
        });
        let _sent = self.ui_tx.send(snap);
    }

    fn finish_with_error(&self, err: &WriterError, anchor: Option<UiRect>) {
        self.with_state(|s| {
            s.busy = false;
            s.editor = None;
        });
        self.set_status(err.to_string(), anchor);
    }
}

fn log_outcome(app: &str, outcome: &Result<WriterOutcome, WriterError>, elapsed_ms: u128) {
    match outcome {
        Ok(WriterOutcome::Applied {
            scope,
            inserted,
            chars,
        }) => Log::write(&format!(
            "writer: {app} scope={} {} {chars} chars ({elapsed_ms} ms)",
            scope.as_str(),
            if *inserted { "inserted" } else { "replaced" }
        )),
        Ok(WriterOutcome::Clarifying { round, question }) => Log::write(&format!(
            "writer: {app} clarify round {round}: {question} ({elapsed_ms} ms)"
        )),
        Ok(WriterOutcome::Cancelled) => Log::write("writer: cancelled"),
        Err(err) => Log::write(&format!("writer: stopped: {err} ({elapsed_ms} ms)")),
    }
}
