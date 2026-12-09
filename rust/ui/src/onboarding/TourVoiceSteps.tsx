import { useState } from "react";
import { playVoicePreview } from "./bridge";
import { EYE_COLOR_HEX } from "./catalog";
import {
  BrandMark,
  IntroHeader,
  MicLevelMeter,
  SpokenBubble,
  SuccessPill,
} from "./OnboardingChrome";
import type { OnboardingAction, OnboardingState } from "./types";

interface StepProps {
  readonly state: OnboardingState;
  readonly onAction: (action: OnboardingAction) => void;
}

export function MicCheckStep({ state, onAction }: StepProps) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  return (
    <div className="onb-step-col onb-center">
      <IntroHeader
        title="First, can I hear you?"
        subtitle="Say anything out loud. If the bars dance, your mic works. I hear best on built-in or wired mics."
      />
      <SpokenBubble text="Testing, testing, 1, 2, 3" accent={accent} />
      <div className="onb-card onb-center onb-full">
        <MicLevelMeter levels={state.micLevelsHistory} accent={accent} />
        <div className="onb-mic-select">{state.selectedMicName}</div>
        {state.cleanCaptureMode ? (
          <button
            type="button"
            className="onb-btn-secondary onb-btn-compact"
            onClick={() => onAction({ type: "noteMicLevel", level: 0.72 })}
          >
            Test mic
          </button>
        ) : null}
        {state.micConfirmed ? <SuccessPill text="loud and clear ٩(◕‿◕)۶" /> : null}
      </div>
    </div>
  );
}

export function SpeakerCheckStep({ state, onAction }: StepProps) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  return (
    <div className="onb-step-col onb-center">
      <IntroHeader
        title="Can you hear me?"
        subtitle="Play the test sound. If it's quiet, turn your volume up and play it again."
      />
      <div className="onb-card onb-center onb-full">
        <div className="onb-btn-row">
          <button
            type="button"
            className="onb-btn-gel onb-btn-compact"
            style={
              state.speakerConfirmed
                ? { background: accent, color: "#000000" }
                : undefined
            }
            onClick={() => {
              void playVoicePreview(state.pickedVoiceId, state.cleanCaptureMode).catch(
                () => {},
              );
            }}
          >
            Play test sound
          </button>
          {state.speakerConfirmed ? null : (
            <button
              type="button"
              className="onb-btn-secondary onb-btn-compact"
              onClick={() =>
                onAction({ type: "setSpeakerVolume", percent: 100, confirmed: true })
              }
            >
              I heard it
            </button>
          )}
        </div>
        {state.speakerConfirmed ? (
          <SuccessPill text="much better. now you'll actually hear me ヽ(^o^)ノ" />
        ) : null}
      </div>
    </div>
  );
}

export function VoiceHelloStep({ state, onAction }: StepProps) {
  const [useTyping, setUseTyping] = useState(state.voiceHelloUseTyping);
  const [draft, setDraft] = useState("");
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  const isListening = state.voiceHelloState === "listening";
  const badge =
    state.voiceHelloState === "listening"
      ? "listening…"
      : state.voiceHelloState === "thinking"
        ? "thinking…"
        : state.voiceHelloState === "speaking"
          ? "speaking…"
          : state.voiceHelloState === "done"
            ? "nice to meet you (◠‿◠)"
            : "waiting for you…";

  const sendTyped = () => {
    const text = draft.trim() || `My name is ${state.signedInFirstName}`;
    onAction({ type: "awaitVoiceHello", typed: text });
    setDraft("");
  };

  return (
    <div className="onb-step-col onb-center">
      <IntroHeader
        title="This is how you talk to me"
        subtitle="Tap Right Ctrl once and say hi or tell me your name. Tap again to stop. Or hold it while you talk and let go to send."
      />
      <SpokenBubble text={`My name is ${state.signedInFirstName}`} accent={accent} />
      <div className="onb-card onb-center onb-full">
        <div className="onb-status-pill">{badge}</div>
        <div className="onb-btn-row">
          <span
            className="onb-talk-pill"
            style={{ background: isListening ? "#40d67a" : accent }}
          >
            {isListening ? "Listening" : "Tap or Hold Right Ctrl"}
          </span>
          <button
            type="button"
            className="onb-btn-link"
            onClick={() => setUseTyping((v) => !v)}
          >
            Not in the mood to talk? Type
          </button>
        </div>
        {useTyping ? (
          <div className="onb-inline-input">
            <input
              type="text"
              className="onb-input"
              placeholder="Or type here"
              value={draft}
              onChange={(e) => setDraft(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Enter") sendTyped();
              }}
            />
            <button
              type="button"
              className="onb-btn-gel onb-btn-compact"
              onClick={sendTyped}
            >
              Send
            </button>
          </div>
        ) : null}
        {state.voiceHelloReply ? (
          <div className="onb-reply-box" style={{ borderColor: `${accent}55` }}>
            <BrandMark
              avatar={state.pickedEyeAvatar}
              color={state.pickedEyeColor}
              size={22}
              blinking={!state.cleanCaptureMode}
            />
            <div>
              <div>{state.voiceHelloReply}</div>
              {state.voiceHelloState === "done" ? (
                <SuccessPill text="nice to meet you (◠‿◠)" />
              ) : null}
            </div>
          </div>
        ) : null}
      </div>
    </div>
  );
}
