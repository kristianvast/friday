import { useState } from "react";
import {
  EYE_COLOR_HEX,
  EYE_COLOR_LABEL,
  SKIP_PILLS,
  VOICE_OPTIONS,
} from "./catalog";
import { BrandMark, KeyCap, SpokenBubble } from "./OnboardingChrome";
import type { OnboardingAction, OnboardingState } from "./types";

interface Props {
  readonly state: OnboardingState;
  readonly onAction: (action: OnboardingAction) => void;
}

export function CompletedView({ state, onAction }: Props) {
  const [selectedPill, setSelectedPill] = useState<string | null>(null);
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  const voiceName =
    VOICE_OPTIONS.find((v) => v.id === state.pickedVoiceId)?.name ??
    state.pickedVoiceId;
  const skillCount = state.selectedSkillIds.length;

  return (
    <div className="onb-panel onb-panel-done onb-center">
      <BrandMark
        avatar={state.pickedEyeAvatar}
        color={state.pickedEyeColor}
        size={40}
        blinking={!state.cleanCaptureMode}
      />
      <h2 className="onb-title">You&apos;re all set!</h2>
      <p className="onb-subtitle">
        {state.skippedTour
          ? "skipped? very brave. god speed my friend. here if you need me, just hold right ctrl"
          : "that's it! i'm all yours now. hold right ctrl and im here. learn something new, get feedback on a design, spawn a research agent, whatever!"}
      </p>
      <KeyCap symbol="Ctrl" name="Right Ctrl" pressed={false} accent={accent} />

      {state.skippedTour ? (
        <div className="onb-full">
          <div className="onb-skill-grid">
            {SKIP_PILLS.map((pill) => (
              <button
                key={pill}
                type="button"
                className={`onb-skill-card ${selectedPill === pill ? "is-selected" : ""}`}
                style={selectedPill === pill ? { borderColor: accent } : undefined}
                onClick={() => setSelectedPill(pill)}
              >
                {pill}
              </button>
            ))}
          </div>
          {selectedPill ? <SpokenBubble text={selectedPill} accent={accent} /> : null}
        </div>
      ) : null}

      <div className="onb-done-pills">
        <div className="onb-summary-pill">
          <span className="onb-dot" style={{ background: accent }} />
          <div>
            <div className="onb-pill-label">Color</div>
            <div className="onb-pill-val">{EYE_COLOR_LABEL[state.pickedEyeColor]}</div>
          </div>
        </div>
        <div className="onb-summary-pill">
          <span style={{ color: accent }}>〰</span>
          <div>
            <div className="onb-pill-label">Voice</div>
            <div className="onb-pill-val">{voiceName}</div>
          </div>
        </div>
        <div className="onb-summary-pill">
          <span style={{ color: accent }}>▦</span>
          <div>
            <div className="onb-pill-label">Skills</div>
            <div className="onb-pill-val">
              {skillCount === 1 ? "1 skill" : `${skillCount} skills`}
            </div>
          </div>
        </div>
      </div>

      <button
        type="button"
        className="onb-btn-secondary"
        onClick={() => onAction({ type: "replay" })}
      >
        ↺ Replay the welcome tour
      </button>
    </div>
  );
}
