import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { useEffect, useState } from "react";
import { FridayFace } from "../face/FridayFace";
import { useReducedMotion } from "../island/useReducedMotion";
import { useAppState } from "../state/useAppState";
import {
  buildFieldFaceInputs,
  computeFieldFaceGaze,
  DEFAULT_WRITER_UI,
  parseWriterUiSnapshot,
  type FieldFaceSnapshot,
} from "./writerTypes";

function initialFaceFromSearch(): FieldFaceSnapshot {
  if (typeof window === "undefined") return DEFAULT_WRITER_UI.fieldFace;
  const params = new URLSearchParams(window.location.search);
  const phase = params.get("phase");
  if (!phase) return DEFAULT_WRITER_UI.fieldFace;
  return parseWriterUiSnapshot({
    mode: { kind: "hidden" },
    fieldFace: {
      visible: true,
      phase,
      micLevel: phase === "listening" ? 0.5 : 0,
      outLevel: phase === "speaking" ? 0.7 : 0,
    },
  }).fieldFace;
}

function isTauriRuntime(): boolean {
  return typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;
}

export function FieldFaceOverlay() {
  const { state } = useAppState();
  const reduceMotion = useReducedMotion();
  const [face, setFace] = useState<FieldFaceSnapshot>(initialFaceFromSearch);

  useEffect(() => {
    if (!isTauriRuntime()) return;
    let active = true;
    void invoke<unknown>("writer_state")
      .then((raw) => {
        if (active) setFace(parseWriterUiSnapshot(raw).fieldFace);
      })
      .catch(() => undefined);
    const unlisten = listen<unknown>("writer-state", (event) => {
      setFace(parseWriterUiSnapshot(event.payload).fieldFace);
    });
    return () => {
      active = false;
      void unlisten.then((fn) => fn());
    };
  }, []);

  if (!face.visible) return null;

  const isLight = state.appearance === "light";
  const darkEyes = isLight && state.face.color === "white";
  const center = face.anchor
    ? {
        x: Math.max(2, face.anchor.x - 33) + 14,
        y: face.anchor.y + Math.min(face.anchor.height, 30) / 2,
      }
    : { x: 14, y: 9 };
  const gaze = computeFieldFaceGaze(face, center);

  return (
    <div
      className={
        isLight ? "field-face-pill field-face-pill--light" : "field-face-pill"
      }
    >
      <FridayFace
        className={darkEyes ? "field-face-eyes field-face-eyes--glow" : "field-face-eyes"}
        inputs={buildFieldFaceInputs(face)}
        width={24}
        height={16}
        avatar={state.face.avatar}
        color={state.face.color}
        mood={state.face.mood}
        isLight={isLight}
        reduceMotion={reduceMotion}
        gazeOverride={gaze}
      />
    </div>
  );
}
