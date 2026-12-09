import { type MouseEvent, useCallback, useEffect, useState } from "react";
import {
  applyLocalAction,
  currentJumpStep,
  dispatchOnboardingAction,
  dragOnboardingWindow,
  emitOnboardingReady,
  loadOnboardingState,
  subscribeOnboardingState,
  waitForOnboardingPainted,
} from "./bridge";
import { createDefaultOnboardingState } from "./catalog";
import { CompletedView } from "./CompletedView";
import { SkipWinBack, StepJumperBar } from "./OnboardingChrome";
import { NotchPermissionsView, TourInviteView } from "./PermissionsAndInvite";
import { PreSignInIntroView } from "./PreSignInIntroView";
import {
  JUMP_STEPS,
  type JumpStep,
  type OnboardingAction,
  type OnboardingState,
} from "./types";
import { WelcomeTourView } from "./WelcomeTourView";

function parseInitialParams(base: OnboardingState): OnboardingState {
  if (typeof window === "undefined") return base;
  const params = new URLSearchParams(window.location.search);
  const clean = params.get("clean") === "1";
  const jumper = params.get("jumper") === "1";
  const stepParam = params.get("step");
  let next: OnboardingState = {
    ...base,
    cleanCaptureMode: clean || base.cleanCaptureMode,
    showStepJumper: jumper && !clean,
  };
  if (stepParam && (JUMP_STEPS as readonly string[]).includes(stepParam)) {
    next = applyLocalAction(next, { type: "jump", step: stepParam as JumpStep });
  }
  return next;
}

function isStepCompleted(state: OnboardingState): boolean {
  if (state.showSkipWinBack) return false;
  if (state.stage.kind !== "tutorial") return false;
  if (state.stage.step === "finale") {
    return (
      state.finaleDrawingShown ||
      state.completedTutorialSteps.includes("finale")
    );
  }
  return state.completedTutorialSteps.includes(state.stage.step);
}

export function OnboardingWindow() {
  const [state, setState] = useState<OnboardingState>(() =>
    parseInitialParams(createDefaultOnboardingState()),
  );
  const [bridgeReady, setBridgeReady] = useState(false);
  const [renderSeq, setRenderSeq] = useState(0);

  useEffect(() => {
    let active = true;
    let receivedEvent = false;
    let unlisten: (() => void) | null = null;
    void (async () => {
      const fn = await subscribeOnboardingState((next) => {
        receivedEvent = true;
        if (active) {
          setState(next);
          setRenderSeq((n) => n + 1);
        }
      });
      if (!active) {
        fn();
        return;
      }
      unlisten = fn;
      const loaded = await loadOnboardingState();
      if (active && !receivedEvent) {
        setState(parseInitialParams(loaded));
      }
      if (active) {
        setBridgeReady(true);
      }
    })().catch((err: unknown) => {
      if (active) {
        console.error("onboarding init failed:", err);
      }
    });
    return () => {
      active = false;
      if (unlisten) unlisten();
    };
  }, []);

  const renderedStep = currentJumpStep(state);
  const renderedCompleted = isStepCompleted(state);

  useEffect(() => {
    if (!bridgeReady) return;
    let cancelled = false;
    void (async () => {
      await waitForOnboardingPainted();
      if (!cancelled) {
        await emitOnboardingReady(renderedStep, renderedCompleted);
      }
    })().catch((err: unknown) => {
      if (!cancelled) {
        console.error("emitOnboardingReady failed:", err);
      }
    });
    return () => {
      cancelled = true;
    };
  }, [bridgeReady, renderedStep, renderedCompleted, renderSeq]);

  const handleAction = useCallback((action: OnboardingAction) => {
    setState((prev) => {
      dispatchOnboardingAction(prev, action).then(setState, (err: unknown) => {
        console.error(`onboarding action ${action.type} failed:`, err);
      });
      return applyLocalAction(prev, action);
    });
  }, []);

  const isTutorial = state.stage.kind === "tutorial";

  const handleDrag = useCallback((event: MouseEvent<HTMLDivElement>) => {
    const target = event.target as Element;
    if (event.button !== 0 || target.closest("button, input, textarea, select, a")) return;
    dragOnboardingWindow();
  }, []);

  return (
    <div className="onb-root" onMouseDown={handleDrag}>
      <div className="onb-stage-host">
        {state.stage.kind === "preSignIn" ? (
          <PreSignInIntroView
            state={state}
            step={state.stage.step}
            onAction={handleAction}
          />
        ) : null}
        {state.stage.kind === "notchPermissions" ? (
          <NotchPermissionsView state={state} onAction={handleAction} />
        ) : null}
        {state.stage.kind === "tourInvite" ? (
          <TourInviteView state={state} onAction={handleAction} />
        ) : null}
        {state.stage.kind === "tutorial" ? (
          <WelcomeTourView
            state={state}
            step={state.stage.step}
            onAction={handleAction}
          />
        ) : null}
        {state.stage.kind === "completed" ? (
          <CompletedView state={state} onAction={handleAction} />
        ) : null}

        {state.showSkipWinBack && !isTutorial ? (
          <div className="onb-overlay-scrim">
            <SkipWinBack state={state} onAction={handleAction} />
          </div>
        ) : null}
      </div>

      {state.showStepJumper && !state.cleanCaptureMode ? (
        <StepJumperBar state={state} onAction={handleAction} />
      ) : null}
    </div>
  );
}
