import {
  EYE_COLOR_HEX,
  EYE_COLOR_LABEL,
  LANGUAGES,
  SKILL_CATALOG,
  VOICE_OPTIONS,
} from "./catalog";
import { BrandMark, IntroHeader } from "./OnboardingChrome";
import type { OnboardingAction, OnboardingState } from "./types";

interface StepProps {
  readonly state: OnboardingState;
  readonly onAction: (action: OnboardingAction) => void;
}

const CATEGORIES = [
  "Productivity",
  "Developer",
  "Creative",
  "Communication",
  "Media",
] as const;

export function SkillSelectionStep({ state, onAction }: StepProps) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  const activeCount = state.selectedSkillIds.filter(
    (id) => !state.unavailableSkillIds.includes(id),
  ).length;
  const catalog = SKILL_CATALOG.filter(
    (s) => !(s.macOnly && state.unavailableSkillIds.includes(s.id)),
  );

  return (
    <div className="onb-step-col">
      <IntroHeader
        title="What should Friday be good at?"
        subtitle="We've pre-selected good first choices. Add more if you need custom Friday skills."
      />
      <div className="onb-count-pill">
        <span className="onb-dot" style={{ background: accent }} />
        <span>
          {activeCount} of {catalog.length} selected
        </span>
      </div>
      <div className="onb-scroll">
        {CATEGORIES.map((category) => {
          const items = catalog.filter((s) => s.category === category);
          const count = items.filter(
            (s) =>
              state.selectedSkillIds.includes(s.id) &&
              !state.unavailableSkillIds.includes(s.id),
          ).length;
          return (
            <div key={category} className="onb-skill-group">
              <div className="onb-row-between onb-cat-head">
                <span>{category.toUpperCase()}</span>
                <span>
                  {count}/{items.length}
                </span>
              </div>
              <div className="onb-skill-grid">
                {items.map((skill) => {
                  const unavailable = state.unavailableSkillIds.includes(skill.id);
                  const selected =
                    !unavailable && state.selectedSkillIds.includes(skill.id);
                  return (
                    <button
                      key={skill.id}
                      type="button"
                      disabled={unavailable}
                      className={`onb-skill-card ${selected ? "is-selected" : ""} ${unavailable ? "is-disabled" : ""}`}
                      style={
                        selected
                          ? { background: `${accent}26`, borderColor: accent }
                          : undefined
                      }
                      onClick={() =>
                        onAction({ type: "toggleSkill", skillId: skill.id })
                      }
                    >
                      <div className="onb-row-between">
                        <strong className="onb-skill-name">{skill.displayName}</strong>
                        <span style={{ color: selected ? accent : undefined }}>
                          {unavailable ? "soon" : selected ? "✓" : "○"}
                        </span>
                      </div>
                      <span className="onb-skill-sub">{skill.subtitle}</span>
                    </button>
                  );
                })}
              </div>
            </div>
          );
        })}
      </div>
      <div className="onb-btn-row">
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

export function SubagentsStep({ state, onAction }: StepProps) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  const bothInstalled = state.fridayChatInstalled && state.omoInstalled;

  const badge = (installed: boolean) => {
    if (installed) {
      return (
        <span style={{ color: accent, fontSize: 11, fontWeight: 600 }}>
          ✓ Installed
        </span>
      );
    }
    if (state.subagentsInstalling) {
      return (
        <span style={{ color: "rgba(255,255,255,0.7)", fontSize: 11 }}>
          Installing…
        </span>
      );
    }
    return (
      <span style={{ color: accent, fontSize: 11, fontWeight: 600 }}>
        Included
      </span>
    );
  };

  return (
    <div className="onb-step-col onb-center">
      <div className="onb-spacer" />
      <BrandMark
        avatar={state.pickedEyeAvatar}
        color={state.pickedEyeColor}
        size={46}
        asCursor
        blinking={!state.cleanCaptureMode}
      />
      <IntroHeader
        title="Friday Chat & sub-agents"
        subtitle={
          bothInstalled
            ? "Installed and ready for Friday to hand off coding jobs."
            : "Included by default so Friday can hand off jobs and monitor sub-agents. Installs in the background."
        }
      />
      <div
        className="onb-btn-stack"
        style={{ marginTop: 14, width: "100%", gap: 8 }}
      >
        <div className="onb-card onb-row-between" style={{ padding: "10px 12px" }}>
          <div style={{ textAlign: "left" }}>
            <div className="onb-card-title" style={{ fontSize: 12.5 }}>
              Friday Chat
            </div>
            <p className="onb-card-body" style={{ fontSize: 11 }}>
              Coding agent app for Casual &amp; Complex jobs
            </p>
          </div>
          {badge(state.fridayChatInstalled)}
        </div>
        <div className="onb-card onb-row-between" style={{ padding: "10px 12px" }}>
          <div style={{ textAlign: "left" }}>
            <div className="onb-card-title" style={{ fontSize: 12.5 }}>
              omo sub-agents
            </div>
            <p className="onb-card-body" style={{ fontSize: 11 }}>
              Runs tasks while Friday monitors them
            </p>
          </div>
          {badge(state.omoInstalled)}
        </div>
      </div>
      {state.subagentsStatus ? (
        <p className="onb-card-body" style={{ marginTop: 10, fontSize: 11.5 }}>
          {state.subagentsStatus}
        </p>
      ) : null}
      <div className="onb-spacer" />
      <div className="onb-btn-stack">
        <button
          type="button"
          className="onb-btn-gel onb-btn-wide"
          onClick={() => onAction({ type: "advancePreSignIn" })}
        >
          Continue
        </button>
        {!bothInstalled && !state.subagentsInstalling ? (
          <button
            type="button"
            className="onb-btn-secondary onb-btn-wide"
            onClick={() => onAction({ type: "optOutSubagents" })}
          >
            Don&apos;t install
          </button>
        ) : null}
      </div>
    </div>
  );
}

export function ReadyToStartStep({ state, onAction }: StepProps) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  const voiceName =
    VOICE_OPTIONS.find((v) => v.id === state.pickedVoiceId)?.name ?? "Aoede";
  const langName =
    LANGUAGES.find((l) => l.code === state.pickedAppLanguageCode)?.native ??
    "English";

  return (
    <div className="onb-step-col onb-center">
      <BrandMark
        avatar={state.pickedEyeAvatar}
        color={state.pickedEyeColor}
        size={48}
        asCursor
        blinking={!state.cleanCaptureMode}
      />
      <IntroHeader
        title="Ready to start"
        subtitle="I need a model to think with. Pick one."
      />
      <div className="onb-summary-grid">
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
          <span style={{ color: accent }}>🌐</span>
          <div>
            <div className="onb-pill-label">Language</div>
            <div className="onb-pill-val">{langName}</div>
          </div>
        </div>
        <div className="onb-summary-pill">
          <span style={{ color: accent }}>✦</span>
          <div>
            <div className="onb-pill-label">Skills</div>
            <div className="onb-pill-val">{state.selectedSkillIds.length} active</div>
          </div>
        </div>
      </div>
      {state.signInError ? <div className="onb-error-box">{state.signInError}</div> : null}
      <div className="onb-spacer" />
      <div className="onb-btn-stack">
        <button
          type="button"
          className="onb-btn-gel onb-btn-wide"
          onClick={() => onAction({ type: "chooseModelPath", path: "signIn" })}
        >
          Sign in with Google
        </button>
        <button
          type="button"
          className="onb-btn-secondary onb-btn-wide"
          onClick={() => onAction({ type: "chooseModelPath", path: "local" })}
        >
          Install local models
        </button>
        <button
          type="button"
          className="onb-btn-secondary onb-btn-wide"
          onClick={() => onAction({ type: "chooseModelPath", path: "ownKey" })}
        >
          Use my own API key
        </button>
        {state.waitingForModel ? (
          <div className="onb-muted-xs">
            {state.waitingForModel === "signIn"
              ? "Finish signing in in your browser."
              : "Finish in the dashboard. I continue when I can think."}
          </div>
        ) : null}
      </div>
    </div>
  );
}
