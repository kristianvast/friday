import type { EyeAvatar, EyeColor } from "../face/faceTypes";

export const PRE_SIGN_IN_STEPS = [
  "whatIsFriday",
  "whereFridayLives",
  "fridayGetsLost",
  "whereHeardAbout",
  "pickLanguage",
  "pickVoiceLanguage",
  "openFriday",
  "hatched",
  "skillSelection",
  "subagents",
  "readyToStart",
] as const;

export type PreSignInStep = (typeof PRE_SIGN_IN_STEPS)[number];

export const TUTORIAL_STEPS = [
  "micCheck",
  "speakerCheck",
  "voiceHello",
  "fridayInterview",
  "drawDemo",
  "drawHologram",
  "drawToAsk",
  "fridayDrive",
  "textMode",
  "emailDraft",
  "dictation",
  "editText",
  "finale",
] as const;

export type TutorialStep = (typeof TUTORIAL_STEPS)[number];

export const PERMISSION_STEPS = [
  "microphone",
  "screenRecording",
  "accessibility",
] as const;

export type PermissionStepKind = (typeof PERMISSION_STEPS)[number];

export type ModelPath = "signIn" | "local" | "ownKey";

export type NotchCardPhase =
  | "signedOut"
  | "permissionIntro"
  | "permissionActive"
  | "ready";

export type OnboardingStage =
  | { readonly kind: "preSignIn"; readonly step: PreSignInStep }
  | { readonly kind: "notchPermissions" }
  | { readonly kind: "tourInvite" }
  | { readonly kind: "tutorial"; readonly step: TutorialStep }
  | { readonly kind: "completed" };

export const JUMP_STEPS = [
  "whatIsFriday",
  "whereFridayLives",
  "fridayGetsLost",
  "whereHeardAbout",
  "pickLanguage",
  "pickVoiceLanguage",
  "openFriday",
  "hatched",
  "skillSelection",
  "subagents",
  "readyToStart",
  "notchPermissions",
  "tourInvite",
  "micCheck",
  "speakerCheck",
  "voiceHello",
  "fridayInterview",
  "drawDemo",
  "drawHologram",
  "drawToAsk",
  "fridayDrive",
  "textMode",
  "emailDraft",
  "dictation",
  "editText",
  "finale",
  "skipWinBack",
  "completed",
] as const;

export type JumpStep = (typeof JUMP_STEPS)[number];

export interface InterviewLine {
  readonly id: string;
  readonly fromFriday: boolean;
  readonly text: string;
}

export interface OnboardingState {
  readonly stage: OnboardingStage;
  readonly addedToDock: boolean;
  readonly pickedDiscoveryChannel: string | null;
  readonly otherDiscoveryDetail: string;
  readonly pickedAppLanguageCode: string;
  readonly pickedVoiceLanguageCode: string;
  readonly pickedEyeAvatar: EyeAvatar;
  readonly pickedEyeColor: EyeColor;
  readonly hatchCompleted: boolean;
  readonly pickedVoiceId: string;
  readonly selectedSkillIds: readonly string[];
  readonly unavailableSkillIds: readonly string[];
  readonly fridayChatInstalled: boolean;
  readonly fridayChatOptedOut: boolean;
  readonly omoInstalled: boolean;
  readonly subagentsInstalling: boolean;
  readonly subagentsStatus: string;
  readonly isSignedIn: boolean;
  readonly signedInFirstName: string;
  readonly signInError: string | null;
  readonly waitingForModel: ModelPath | null;
  readonly notchCardPhase: NotchCardPhase;
  readonly activePermissionStep: PermissionStepKind;
  readonly grantedPermissions: readonly PermissionStepKind[];
  readonly showPermissionGuide: boolean;
  readonly guideDragCompleted: boolean;
  readonly tourMusicMuted: boolean;
  readonly completedTutorialSteps: readonly TutorialStep[];
  readonly furthestTutorialStepIndex: number;
  readonly showSkipWinBack: boolean;
  readonly skippedTour: boolean;
  readonly outOfTurnNotice: string | null;
  readonly micLevel: number;
  readonly micLevelsHistory: readonly number[];
  readonly micConfirmed: boolean;
  readonly selectedMicName: string;
  readonly availableMicNames: readonly string[];
  readonly speakerVolumePercent: number;
  readonly speakerConfirmed: boolean;
  readonly voiceHelloState: string;
  readonly voiceHelloUseTyping: boolean;
  readonly voiceHelloReply: string;
  readonly interviewTranscript: readonly InterviewLine[];
  readonly interviewUseTyping: boolean;
  readonly interviewDone: boolean;
  readonly emailDraftText: string;
  readonly dictationText: string;
  readonly editText: string;
  readonly finaleDrawingShown: boolean;
  readonly cleanCaptureMode: boolean;
  readonly showStepJumper: boolean;
  readonly canTalk: boolean;
  readonly canDrive: boolean;
}

export type OnboardingAction =
  | { readonly type: "advancePreSignIn" }
  | { readonly type: "backPreSignIn" }
  | { readonly type: "jump"; readonly step: JumpStep }
  | { readonly type: "setDock"; readonly inDock: boolean }
  | {
      readonly type: "pickDiscovery";
      readonly channel: string | null;
      readonly detail: string;
    }
  | { readonly type: "pickAppLanguage"; readonly code: string }
  | { readonly type: "pickVoiceLanguage"; readonly code: string }
  | {
      readonly type: "pickAppearance";
      readonly avatar: EyeAvatar | null;
      readonly color: EyeColor | null;
    }
  | { readonly type: "pickVoice"; readonly voiceId: string }
  | { readonly type: "toggleSkill"; readonly skillId: string }
  | { readonly type: "optOutSubagents" }
  | { readonly type: "chooseModelPath"; readonly path: ModelPath }
  | { readonly type: "advancePermission"; readonly simulateGrant: boolean }
  | { readonly type: "startTour" }
  | { readonly type: "advanceTutorial" }
  | { readonly type: "backTutorial" }
  | { readonly type: "enterTutorial"; readonly step: TutorialStep }
  | { readonly type: "openSkipWinBack" }
  | { readonly type: "dismissSkipWinBack" }
  | { readonly type: "confirmSkipTour" }
  | { readonly type: "skipOnboarding" }
  | { readonly type: "replay" }
  | { readonly type: "submitInterview"; readonly answer: string }
  | { readonly type: "finishInterview" }
  | { readonly type: "skipInterview" }
  | { readonly type: "triggerTextMode" }
  | { readonly type: "noteGesture"; readonly gestureId: string }
  | { readonly type: "noteMicLevel"; readonly level: number }
  | {
      readonly type: "setSpeakerVolume";
      readonly percent: number;
      readonly confirmed: boolean;
    }
  | { readonly type: "awaitVoiceHello"; readonly typed: string | null }
  | { readonly type: "completeFinale" }
  | { readonly type: "dismissOutOfTurn" }
  | { readonly type: "close" };
