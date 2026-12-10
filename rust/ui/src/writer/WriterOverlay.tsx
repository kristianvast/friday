import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { useEffect, useRef, useState, type KeyboardEvent } from "react";
import { DropBubbleRow } from "../drop/DropBubbleRow";
import type { DropBubbleItem } from "../drop/dropSizing";
import { resolveDropGlassSurface } from "../drop/glassStyle";
import type { FaceInputs } from "../face/faceTypes";
import { FridayFace } from "../face/FridayFace";
import { DropIcon } from "../island/DropIcon";
import { useReducedMotion } from "../island/useReducedMotion";
import { useAppState } from "../state/useAppState";
import { ISLAND_COLORS } from "../theme/tokens";
import {
  DEFAULT_WRITER_UI,
  deriveWriterLayout,
  parseWriterUiSnapshot,
  type WriterMode,
  type WriterUiSnapshot,
} from "./writerTypes";

function initialSnapshotFromSearch(): WriterUiSnapshot {
  if (typeof window === "undefined") return DEFAULT_WRITER_UI;
  const params = new URLSearchParams(window.location.search);
  const mode = params.get("mode");
  if (mode === "edit") {
    return {
      ...DEFAULT_WRITER_UI,
      mode: {
        kind: "edit",
        hint: params.get("hint") ?? "This draft · Hold Right Ctrl to dictate",
        listening: params.get("listening") === "1",
        transcribing: false,
        micLevel: params.get("listening") === "1" ? 0.45 : 0,
        clarifyMessages: [],
        clarifyQuestion: params.get("question"),
      },
    };
  }
  if (mode === "thinking") {
    return { ...DEFAULT_WRITER_UI, mode: { kind: "thinking" } };
  }
  if (mode === "status") {
    return {
      ...DEFAULT_WRITER_UI,
      mode: { kind: "status", text: params.get("text") ?? "" },
    };
  }
  return DEFAULT_WRITER_UI;
}

function isTauriRuntime(): boolean {
  return typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;
}

function buildClarifyBubbles(
  mode: Extract<WriterMode, { readonly kind: "edit" }>,
): readonly DropBubbleItem[] {
  const items: DropBubbleItem[] = mode.clarifyMessages.map((msg, idx) => ({
    id: `clarify-${idx}`,
    fromUser: msg.fromUser,
    text: msg.text,
    isNudge: false,
  }));
  if (mode.clarifyQuestion) {
    items.push({
      id: "clarify-active",
      fromUser: false,
      text: mode.clarifyQuestion,
      isNudge: false,
    });
  }
  return items;
}

export function WriterOverlay() {
  const { state } = useAppState();
  const reduceMotion = useReducedMotion();
  const [writer, setWriter] = useState<WriterUiSnapshot>(initialSnapshotFromSearch);
  const [draft, setDraft] = useState<string>(() =>
    typeof window !== "undefined"
      ? (new URLSearchParams(window.location.search).get("draft") ?? "")
      : "",
  );
  const inputRef = useRef<HTMLInputElement | null>(null);

  useEffect(() => {
    if (!isTauriRuntime()) return;
    let active = true;
    void invoke<unknown>("writer_state")
      .then((raw) => {
        if (active) setWriter(parseWriterUiSnapshot(raw));
      })
      .catch(() => undefined);

    const unlistenState = listen<unknown>("writer-state", (event) => {
      const next = parseWriterUiSnapshot(event.payload);
      setWriter(next);
      if (next.mode.kind !== "edit") {
        setDraft("");
      }
    });
    return () => {
      active = false;
      void unlistenState.then((fn) => fn());
    };
  }, []);

  useEffect(() => {
    if (writer.mode.kind !== "edit") return;
    const id = window.requestAnimationFrame(() => inputRef.current?.focus());
    return () => window.cancelAnimationFrame(id);
  }, [writer.mode.kind, writer.mode.kind === "edit" ? writer.mode.clarifyQuestion : null]);

  const surface = resolveDropGlassSurface(state.glass, state.appearance);
  const { mode } = writer;

  if (mode.kind === "hidden") {
    return null;
  }

  const handleCancel = () => {
    if (isTauriRuntime()) {
      void invoke("writer_cancel").catch(() => undefined);
    }
  };

  if (mode.kind === "thinking" || mode.kind === "status") {
    const faceInputs: FaceInputs = {
      phase: mode.kind === "thinking" ? "thinking" : "idle",
      micClosed: false,
      micLevel: 0,
      outLevel: 0,
      awake: true,
      startAwake: true,
    };
    const isThinking = mode.kind === "thinking";
    return (
      <div className="writer-stage">
        <button
          type="button"
          className={
            surface.useBlur
              ? "writer-chip drop-bubble--glass"
              : "writer-chip"
          }
          style={{
            backgroundColor: surface.backgroundColor,
            boxShadow: surface.boxShadow,
            color: surface.textColor,
            cursor: isThinking ? "pointer" : "default",
          }}
          aria-label={isThinking ? "Cancel writing" : mode.text}
          title={isThinking ? "Cancel writing" : undefined}
          onClick={isThinking ? handleCancel : undefined}
        >
          <FridayFace
            inputs={faceInputs}
            width={28}
            height={24}
            avatar={state.face.avatar}
            color={state.face.color}
            mood={state.face.mood}
            isLight={state.appearance === "light"}
            reduceMotion={reduceMotion}
          />
          {mode.kind === "status" && mode.text.length > 0 ? (
            <span className="writer-chip-text">{mode.text}</span>
          ) : null}
        </button>
      </div>
    );
  }

  const layout = deriveWriterLayout(mode, draft);
  const clarifyItems = buildClarifyBubbles(mode);
  const faceInputs: FaceInputs = {
    phase: mode.listening
      ? "listening"
      : mode.transcribing
        ? "thinking"
        : "idle",
    micClosed: false,
    micLevel: mode.listening ? mode.micLevel : 0,
    outLevel: 0,
    awake: true,
    startAwake: true,
  };

  const submit = (guessIfEmpty: boolean) => {
    if (!layout.canSubmit && !guessIfEmpty) return;
    const text = draft;
    setDraft("");
    if (isTauriRuntime()) {
      void invoke("writer_submit", {
        instruction: text,
        dictated: false,
        guessIfEmpty,
      }).catch(() => undefined);
    }
  };

  const handleChange = (value: string) => {
    setDraft(value);
    if (isTauriRuntime()) {
      void invoke("writer_draft_changed", { draft: value }).catch(() => undefined);
      if (mode.listening) {
        void invoke("writer_dictate_cancel").catch(() => undefined);
      }
    }
  };

  const handleKeyDown = (event: KeyboardEvent<HTMLInputElement>) => {
    if (event.nativeEvent.isComposing || event.keyCode === 229) return;
    if (event.key === "Enter" && !event.shiftKey) {
      event.preventDefault();
      submit(false);
    } else if (event.key === "Escape") {
      event.preventDefault();
      handleCancel();
    }
  };

  return (
    <div className="writer-stage">
      <div
        className={
          surface.useBlur ? "writer-panel drop-bubble--glass" : "writer-panel"
        }
        style={{
          width: layout.width,
          backgroundColor: surface.backgroundColor,
          boxShadow: surface.boxShadow,
          color: surface.textColor,
        }}
      >
        {clarifyItems.length > 0 ? (
          <div className="writer-clarify-thread">
            {clarifyItems.map((item, idx) => (
              <DropBubbleRow
                key={item.id}
                item={item}
                maxBubbleWidth={layout.width - 44}
                staggerIndex={idx}
                visible={true}
                exiting={false}
                glass={state.glass}
                appearance={state.appearance}
                reduceMotion={reduceMotion}
              />
            ))}
          </div>
        ) : null}

        <div className="drop-composer writer-composer">
          <div className="drop-composer-row">
            <div className="drop-composer-face">
              <FridayFace
                inputs={faceInputs}
                width={28}
                height={28}
                avatar={state.face.avatar}
                color={state.face.color}
                mood={state.face.mood}
                isLight={state.appearance === "light"}
                reduceMotion={reduceMotion}
              />
            </div>

            <div className="drop-composer-input-wrap">
              <input
                ref={inputRef}
                type="text"
                value={draft}
                placeholder={layout.placeholder}
                aria-label={
                  layout.isClarifying
                    ? "Clarification reply"
                    : "Edit instruction"
                }
                className="drop-composer-input writer-input"
                style={{
                  color: surface.textColor,
                  caretColor: ISLAND_COLORS.accentSystem,
                }}
                onChange={(e) => handleChange(e.target.value)}
                onKeyDown={handleKeyDown}
              />
            </div>

            <div className="drop-composer-trailing-wrap">
              <button
                type="button"
                className={
                  layout.canSubmit
                    ? "drop-send-btn drop-send-btn--ready"
                    : "drop-send-btn"
                }
                disabled={!layout.canSubmit}
                aria-label="Apply edit"
                onClick={() => submit(draft.trim().length === 0)}
              >
                <DropIcon kind="sendArrow" size={12} lineWidth={2} />
              </button>
            </div>
          </div>
          <div className="writer-hint">{mode.hint}</div>
        </div>
      </div>
    </div>
  );
}
