import { DISCOVERY_CHANNELS, EYE_COLOR_HEX } from "./catalog";
import { BrandMark, IntroHeader } from "./OnboardingChrome";
import type { OnboardingAction, OnboardingState } from "./types";

interface StepProps {
  readonly state: OnboardingState;
  readonly onAction: (action: OnboardingAction) => void;
}

export function WhatIsFridayStep({ state, onAction }: StepProps) {
  return (
    <div className="onb-step-col onb-center">
      <div className="onb-spacer" />
      <div className="onb-hero-mark">
        <BrandMark
          avatar={state.pickedEyeAvatar}
          color="mint"
          size={62}
          blinking={!state.cleanCaptureMode}
        />
      </div>
      <div className="onb-header">
        <h2 className="onb-title">Welcome to Friday.</h2>
        <p className="onb-subtitle">A tiny AI buddy that lives on your desktop.</p>
        <p className="onb-caption">Sees your screen, talks back, runs your apps.</p>
      </div>
      <div className="onb-spacer" />
      <button
        type="button"
        className="onb-btn-gel"
        onClick={() => onAction({ type: "advancePreSignIn" })}
      >
        Continue
      </button>
      <button
        type="button"
        className="onb-btn-link"
        onClick={() => onAction({ type: "skipOnboarding" })}
      >
        Skip onboarding
      </button>
    </div>
  );
}

export function WhereFridayLivesStep({ state, onAction }: StepProps) {
  return (
    <div className="onb-step-col onb-center">
      <div className="onb-hero-mark">
        <BrandMark
          avatar={state.pickedEyeAvatar}
          color={state.pickedEyeColor}
          size={62}
          blinking={!state.cleanCaptureMode}
        />
      </div>
      <IntroHeader
        title="I live at the top of your screen now."
        subtitle="Hover my pill up top anytime to find me."
      />
      <div className="onb-spacer" />
      <button
        type="button"
        className="onb-btn-gel"
        onClick={() => onAction({ type: "advancePreSignIn" })}
      >
        Give me a home
      </button>
    </div>
  );
}

export function FridayGetsLostStep({ state, onAction }: StepProps) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  return (
    <div className="onb-step-col onb-center">
      <IntroHeader
        title="Sometimes Friday gets lost"
        subtitle="If your system tray is crowded, keep a Friday shortcut on your desktop. Opening it while Friday runs opens Friday Chat."
      />
      <div className="onb-spacer" />
      <div className="onb-card onb-full">
        <div className="onb-row-between onb-muted-xs">
          <span>Crowded tray</span>
          <span>Easy to miss</span>
        </div>
        <div className="onb-tray-mock">
          <span>Desktop</span>
          <span className="onb-tray-dashed" style={{ borderColor: accent }}>
            ••
          </span>
          <span className="onb-tray-icons">☁ 🔊 ⚡ 📶 🔋</span>
        </div>
      </div>
      <div className="onb-spacer" />
      <div className="onb-btn-stack">
        <button
          type="button"
          className="onb-btn-gel onb-btn-wide"
          onClick={() => onAction({ type: "setDock", inDock: true })}
        >
          Add to desktop
        </button>
        <button
          type="button"
          className="onb-btn-secondary onb-btn-wide"
          onClick={() => onAction({ type: "setDock", inDock: false })}
        >
          All good, tray only
        </button>
      </div>
    </div>
  );
}

export function WhereHeardAboutStep({ state, onAction }: StepProps) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  return (
    <div className="onb-step-col">
      <IntroHeader
        title="Where'd you hear about us? (optional)"
        subtitle="We're a tiny team, and knowing where you heard about us helps a ton."
      />
      <div className="onb-scroll">
        <div className="onb-chip-wrap">
          {DISCOVERY_CHANNELS.map((ch) => {
            const selected = state.pickedDiscoveryChannel === ch.id;
            return (
              <button
                key={ch.id}
                type="button"
                className={`onb-chip ${selected ? "is-selected" : ""}`}
                style={
                  selected
                    ? { background: `${accent}33`, borderColor: accent }
                    : undefined
                }
                onClick={() =>
                  onAction({
                    type: "pickDiscovery",
                    channel: selected ? null : ch.id,
                    detail: selected ? "" : state.otherDiscoveryDetail,
                  })
                }
              >
                {ch.title}
              </button>
            );
          })}
        </div>
        {state.pickedDiscoveryChannel === "other" ? (
          <input
            type="text"
            className="onb-input"
            placeholder="Where did you find us?"
            value={state.otherDiscoveryDetail}
            onChange={(e) =>
              onAction({
                type: "pickDiscovery",
                channel: "other",
                detail: e.target.value,
              })
            }
          />
        ) : null}
      </div>
      <div className="onb-btn-row">
        <button
          type="button"
          className="onb-btn-secondary"
          onClick={() => {
            onAction({ type: "pickDiscovery", channel: null, detail: "" });
            onAction({ type: "advancePreSignIn" });
          }}
        >
          Skip
        </button>
        <button
          type="button"
          className="onb-btn-gel"
          onClick={() => onAction({ type: "advancePreSignIn" })}
        >
          Continue
        </button>
      </div>
    </div>
  );
}
