import { invoke } from "@tauri-apps/api/core";
import { emit, listen } from "@tauri-apps/api/event";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { createDefaultOnboardingState } from "./catalog";
import { applyLocalAction } from "./reducer";
import type { JumpStep, OnboardingAction, OnboardingState } from "./types";

export { applyLocalAction, currentJumpStep, expectedGestureForStep } from "./reducer";

function isTauriRuntime(): boolean {
  return (
    typeof window !== "undefined" &&
    ("__TAURI_INTERNALS__" in window || "__TAURI__" in window)
  );
}

function nextFrame(): Promise<void> {
  if (typeof requestAnimationFrame !== "function") {
    return Promise.resolve();
  }
  return new Promise((resolve) => {
    requestAnimationFrame(() => resolve());
  });
}

export async function waitForOnboardingPainted(): Promise<void> {
  if (!isTauriRuntime()) return;
  await nextFrame();
  await nextFrame();
}

export async function emitOnboardingReady(
  step: JumpStep,
  completed: boolean,
): Promise<void> {
  if (!isTauriRuntime()) return;
  await emit("onboarding-ready", { step, completed });
}

export async function loadOnboardingState(): Promise<OnboardingState> {
  if (!isTauriRuntime()) return createDefaultOnboardingState();
  return invoke<OnboardingState>("onboarding_state");
}

export async function dispatchOnboardingAction(
  current: OnboardingState,
  action: OnboardingAction,
): Promise<OnboardingState> {
  if (!isTauriRuntime()) return applyLocalAction(current, action);
  return invoke<OnboardingState>("onboarding_action", { action });
}

export async function subscribeOnboardingState(
  onUpdate: (next: OnboardingState) => void,
): Promise<() => void> {
  if (!isTauriRuntime()) return () => {};
  const unlisten = await listen<OnboardingState>("onboarding-state", (event) => {
    onUpdate(event.payload);
  });
  return unlisten;
}

export function dragOnboardingWindow(): void {
  if (!isTauriRuntime()) return;
  void getCurrentWindow().startDragging();
}

export function playSpeakerTest(): void {
  if (!isTauriRuntime()) return;
  void invoke("onboarding_speaker_test");
}

let activeAudio: HTMLAudioElement | null = null;

export async function playVoicePreview(voiceId: string, cleanMode: boolean): Promise<void> {
  if (cleanMode || !isTauriRuntime()) return;
  if (activeAudio) {
    activeAudio.pause();
    activeAudio = null;
  }
  const dataUrl = await invoke<string>("onboarding_voice_preview", { voiceId });
  const audio = new Audio(dataUrl);
  audio.volume = 0.85;
  activeAudio = audio;
  await audio.play();
}
