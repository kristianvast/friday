import { createDefaultOnboardingState } from "./catalog";
import {
  PRE_SIGN_IN_STEPS,
  TUTORIAL_STEPS,
  type JumpStep,
  type OnboardingAction,
  type OnboardingState,
  type TutorialStep,
} from "./types";

export function currentJumpStep(state: OnboardingState): JumpStep {
  if (state.showSkipWinBack) return "skipWinBack";
  switch (state.stage.kind) {
    case "preSignIn":
      return state.stage.step;
    case "notchPermissions":
      return "notchPermissions";
    case "tourInvite":
      return "tourInvite";
    case "tutorial":
      return state.stage.step;
    case "completed":
      return "completed";
  }
}

export function expectedGestureForStep(step: TutorialStep): string | null {
  switch (step) {
    case "drawDemo":
    case "drawHologram":
      return "draw";
    case "drawToAsk":
      return "circle";
    case "fridayDrive":
      return "drive";
    case "emailDraft":
      return "tap";
    case "dictation":
      return "dictate";
    case "editText":
      return "twice";
    default:
      return null;
  }
}

function addUnique<T>(list: readonly T[], item: T): readonly T[] {
  return list.includes(item) ? list : [...list, item];
}

function jumpLocal(state: OnboardingState, step: JumpStep): OnboardingState {
  const base: OnboardingState = {
    ...state,
    showSkipWinBack: false,
    showPermissionGuide: false,
    outOfTurnNotice: null,
  };
  if (step === "notchPermissions") {
    return {
      ...base,
      isSignedIn: true,
      notchCardPhase: "permissionActive",
      grantedPermissions: ["microphone"],
      activePermissionStep: "screenRecording",
      showPermissionGuide: true,
      stage: { kind: "notchPermissions" },
    };
  }
  if (step === "tourInvite") return { ...base, stage: { kind: "tourInvite" } };
  if (step === "completed") return { ...base, stage: { kind: "completed" } };
  if (step === "skipWinBack") {
    return { ...base, stage: { kind: "tutorial", step: "voiceHello" }, showSkipWinBack: true };
  }
  if ((PRE_SIGN_IN_STEPS as readonly string[]).includes(step)) {
    const pre = step as (typeof PRE_SIGN_IN_STEPS)[number];
    return {
      ...base,
      hatchCompleted: pre === "hatched" ? true : base.hatchCompleted,
      stage: { kind: "preSignIn", step: pre },
    };
  }
  const tut = step as TutorialStep;
  return {
    ...base,
    furthestTutorialStepIndex: Math.max(base.furthestTutorialStepIndex, TUTORIAL_STEPS.indexOf(tut)),
    stage: { kind: "tutorial", step: tut },
  };
}

function advancePermissionLocal(state: OnboardingState, simulateGrant: boolean): OnboardingState {
  if (state.notchCardPhase === "permissionIntro") {
    return {
      ...state,
      notchCardPhase: "permissionActive",
      activePermissionStep: "microphone",
      showPermissionGuide: true,
    };
  }
  if (state.notchCardPhase !== "permissionActive") {
    return { ...state, showPermissionGuide: false, stage: { kind: "tourInvite" } };
  }
  const granted = simulateGrant
    ? addUnique(state.grantedPermissions, state.activePermissionStep)
    : state.grantedPermissions;
  if (state.activePermissionStep === "microphone") {
    return { ...state, grantedPermissions: granted, activePermissionStep: "screenRecording", showPermissionGuide: true };
  }
  if (state.activePermissionStep === "screenRecording") {
    return { ...state, grantedPermissions: granted, activePermissionStep: "accessibility", showPermissionGuide: true };
  }
  return { ...state, grantedPermissions: granted, showPermissionGuide: false, notchCardPhase: "ready", stage: { kind: "tourInvite" } };
}

export function applyLocalAction(state: OnboardingState, action: OnboardingAction): OnboardingState {
  switch (action.type) {
    case "advancePreSignIn": {
      if (state.stage.kind !== "preSignIn") return state;
      const optedOut =
        state.stage.step === "subagents" ? false : state.fridayChatOptedOut;
      const next = PRE_SIGN_IN_STEPS[PRE_SIGN_IN_STEPS.indexOf(state.stage.step) + 1];
      if (!next) {
        return {
          ...state,
          fridayChatOptedOut: optedOut,
          isSignedIn: true,
          waitingForModel: null,
          stage: { kind: "notchPermissions" },
          notchCardPhase: "permissionIntro",
        };
      }
      return {
        ...state,
        fridayChatOptedOut: optedOut,
        hatchCompleted: next === "hatched" ? true : state.hatchCompleted,
        stage: { kind: "preSignIn", step: next },
      };
    }
    case "optOutSubagents": {
      if (state.stage.kind !== "preSignIn") return state;
      const next = PRE_SIGN_IN_STEPS[PRE_SIGN_IN_STEPS.indexOf(state.stage.step) + 1];
      if (!next) return { ...state, fridayChatOptedOut: true };
      return {
        ...state,
        fridayChatOptedOut: true,
        stage: { kind: "preSignIn", step: next },
      };
    }
    case "backPreSignIn": {
      if (state.stage.kind !== "preSignIn") return state;
      const prev = PRE_SIGN_IN_STEPS[PRE_SIGN_IN_STEPS.indexOf(state.stage.step) - 1];
      return prev ? { ...state, stage: { kind: "preSignIn", step: prev } } : state;
    }
    case "jump":
      return jumpLocal(state, action.step);
    case "setDock":
      return applyLocalAction({ ...state, addedToDock: action.inDock }, { type: "advancePreSignIn" });
    case "pickDiscovery":
      return { ...state, pickedDiscoveryChannel: action.channel, otherDiscoveryDetail: action.detail };
    case "pickAppLanguage":
      return { ...state, pickedAppLanguageCode: action.code };
    case "pickVoiceLanguage":
      return { ...state, pickedVoiceLanguageCode: action.code };
    case "pickAppearance":
      return { ...state, pickedEyeAvatar: action.avatar ?? state.pickedEyeAvatar, pickedEyeColor: action.color ?? state.pickedEyeColor };
    case "pickVoice":
      return { ...state, pickedVoiceId: action.voiceId };
    case "toggleSkill": {
      if (state.unavailableSkillIds.includes(action.skillId)) return state;
      const next = state.selectedSkillIds.includes(action.skillId)
        ? state.selectedSkillIds.filter((id) => id !== action.skillId)
        : [...state.selectedSkillIds, action.skillId];
      return { ...state, selectedSkillIds: next };
    }
    case "chooseModelPath":
      return { ...state, waitingForModel: action.path, signInError: null };
    case "advancePermission":
      return advancePermissionLocal(state, action.simulateGrant);
    case "startTour":
      return { ...state, skippedTour: false, showSkipWinBack: false, stage: { kind: "tutorial", step: "micCheck" } };
    case "advanceTutorial": {
      if (state.stage.kind !== "tutorial") return state;
      const steps = TUTORIAL_STEPS.filter((s) => s !== "fridayDrive" || state.canDrive);
      const next = steps[steps.indexOf(state.stage.step) + 1];
      if (!next) return { ...state, stage: { kind: "completed" } };
      return { ...state, furthestTutorialStepIndex: Math.max(state.furthestTutorialStepIndex, TUTORIAL_STEPS.indexOf(next)), stage: { kind: "tutorial", step: next } };
    }
    case "backTutorial": {
      if (state.stage.kind !== "tutorial") return state;
      const steps = TUTORIAL_STEPS.filter((s) => s !== "fridayDrive" || state.canDrive);
      const prev = steps[steps.indexOf(state.stage.step) - 1];
      return prev ? { ...state, stage: { kind: "tutorial", step: prev } } : state;
    }
    case "enterTutorial":
      return { ...state, furthestTutorialStepIndex: Math.max(state.furthestTutorialStepIndex, TUTORIAL_STEPS.indexOf(action.step)), stage: { kind: "tutorial", step: action.step } };
    case "openSkipWinBack":
      return { ...state, showSkipWinBack: true };
    case "dismissSkipWinBack":
      return { ...state, showSkipWinBack: false };
    case "confirmSkipTour":
      return { ...state, showSkipWinBack: false, skippedTour: true, stage: { kind: "completed" } };
    case "skipOnboarding":
    case "close":
      return { ...state, stage: { kind: "completed" } };
    case "replay":
      return createDefaultOnboardingState();
    case "submitInterview": {
      const trimmed = action.answer.trim();
      if (!trimmed || state.interviewDone) return state;
      return { ...state, interviewTranscript: [...state.interviewTranscript, { id: `line-${state.interviewTranscript.length + 1}`, fromFriday: false, text: trimmed }] };
    }
    case "finishInterview":
      return { ...state, interviewDone: true, completedTutorialSteps: addUnique(state.completedTutorialSteps, "fridayInterview") };
    case "skipInterview":
      return { ...state, interviewDone: true, completedTutorialSteps: addUnique(state.completedTutorialSteps, "fridayInterview"), stage: { kind: "tutorial", step: "drawDemo" } };
    case "triggerTextMode":
      return state.stage.kind === "tutorial" && state.stage.step === "textMode"
        ? { ...state, completedTutorialSteps: addUnique(state.completedTutorialSteps, "textMode") }
        : state;
    case "noteGesture": {
      if (state.stage.kind !== "tutorial") return state;
      if (expectedGestureForStep(state.stage.step) === action.gestureId) {
        return { ...state, outOfTurnNotice: null, completedTutorialSteps: addUnique(state.completedTutorialSteps, state.stage.step) };
      }
      return { ...state, outOfTurnNotice: "sorry, let me finish the tour first. you can send this right after!" };
    }
    case "noteMicLevel":
      return { ...state, micLevel: action.level, micLevelsHistory: [...state.micLevelsHistory.slice(-17), action.level] };
    case "setSpeakerVolume": {
      const pct = Math.min(100, Math.max(0, action.percent));
      const ok = action.confirmed && pct > 0;
      return { ...state, speakerVolumePercent: pct, speakerConfirmed: ok, completedTutorialSteps: ok ? addUnique(state.completedTutorialSteps, "speakerCheck") : state.completedTutorialSteps };
    }
    case "awaitVoiceHello":
      return {
        ...state,
        voiceHelloState: "done",
        voiceHelloReply: state.canTalk
          ? `Nice to meet you, ${state.signedInFirstName}!`
          : "I can't answer yet. Sign in or turn on local models first.",
        completedTutorialSteps: addUnique(state.completedTutorialSteps, "voiceHello"),
      };
    case "completeFinale":
      return { ...state, finaleDrawingShown: true, completedTutorialSteps: addUnique(state.completedTutorialSteps, "finale") };
    case "dismissOutOfTurn":
      return { ...state, outOfTurnNotice: null };
  }
}
