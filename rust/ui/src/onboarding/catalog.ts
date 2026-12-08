import type { EyeAvatar, EyeColor } from "../face/faceTypes";
import { SKILL_CATALOG } from "./catalogData";
import type {
  JumpStep,
  OnboardingState,
  PermissionStepKind,
  TutorialStep,
} from "./types";

export {
  DISCOVERY_CHANNELS,
  LANGUAGES,
  SKILL_CATALOG,
  SKIP_PILLS,
  VOICE_OPTIONS,
} from "./catalogData";
export type { LanguageOption, SkillOption, VoiceOption } from "./catalogData";

export const EYE_COLOR_HEX: Readonly<Record<EyeColor, string>> = {
  white: "#f8fafc",
  mint: "#38d9a9",
  sky: "#38bdf7",
  lavender: "#a78bfa",
  pink: "#f472b6",
  amber: "#fbbf24",
};

export const EYE_COLOR_LABEL: Readonly<Record<EyeColor, string>> = {
  white: "White",
  mint: "Mint",
  sky: "Sky",
  lavender: "Lavender",
  pink: "Pink",
  amber: "Amber",
};

export const AVATAR_LABEL: Readonly<Record<EyeAvatar, string>> = {
  classic: "Classic",
  glow: "Glow",
  sparkle: "Sparkle",
  pixel: "Pixel",
  beads: "Beads",
};

export const JUMP_STEP_LABELS: Readonly<Record<JumpStep, string>> = {
  whatIsFriday: "A1 Welcome",
  whereFridayLives: "A2 Top Bar",
  fridayGetsLost: "A3 Taskbar",
  whereHeardAbout: "A4 Source",
  pickLanguage: "A5 App Lang",
  pickVoiceLanguage: "A6 Voice Lang",
  openFriday: "A7 Color",
  hatched: "A8 Hatch+Voice",
  skillSelection: "A9 Skills",
  subagents: "A10 Friday Chat",
  readyToStart: "A11 Sign In",
  notchPermissions: "B Permissions",
  tourInvite: "D Tour Invite",
  micCheck: "E1 Mic",
  speakerCheck: "E2 Speaker",
  voiceHello: "E3 Hello",
  fridayInterview: "E4 Interview",
  drawDemo: "E5 Draw",
  drawHologram: "E5b Hologram",
  drawToAsk: "E6 Circle",
  fridayDrive: "E7 Drive",
  textMode: "E8 Text Mode",
  emailDraft: "E9 Email",
  dictation: "E10 Dictate",
  editText: "E11 Edit",
  finale: "E12 Finale",
  skipWinBack: "F Win-Back",
  completed: "Done",
};

export const PERMISSION_COPY: Readonly<
  Record<
    PermissionStepKind,
    {
      readonly title: string;
      readonly shortName: string;
      readonly explanation: string;
      readonly privacyLine: string;
      readonly actionTitle: string;
    }
  >
> = {
  microphone: {
    title: "Let me hear you",
    shortName: "Mic",
    explanation:
      "The microphone powers push-to-talk, HUD follow-up voice, and handoff capture. Nothing stays hot in the background unless you explicitly start it.",
    privacyLine: "Only while you're holding Right Ctrl.",
    actionTitle: "Allow Microphone",
  },
  screenRecording: {
    title: "Let me see your screen",
    shortName: "Screen",
    explanation:
      "I look at your screen when you ask, so I can point at things and draw on it.",
    privacyLine: "I only see your screen when you press the hotkey.",
    actionTitle: "Grant Screen Capture",
  },
  accessibility: {
    title: "I need input permissions.",
    shortName: "Accessibility",
    explanation:
      "Friday uses accessibility APIs to follow the focused app, attach to text inputs, and keep the companion connected to your workflow.",
    privacyLine: "Needed for focus tracking and handoff, not background watching.",
    actionTitle: "Grant Accessibility",
  },
};

export const TUTORIAL_LABELS: Readonly<Record<TutorialStep, string>> = {
  micCheck: "Mic",
  speakerCheck: "Speaker",
  voiceHello: "Voice",
  fridayInterview: "Interview",
  drawDemo: "Draw",
  drawHologram: "Hologram",
  drawToAsk: "Circle",
  fridayDrive: "Drive",
  textMode: "Text",
  emailDraft: "Email",
  dictation: "Dictate",
  editText: "Edit",
  finale: "Finale",
};

export function createDefaultOnboardingState(): OnboardingState {
  return {
    stage: { kind: "preSignIn", step: "whatIsFriday" },
    addedToDock: false,
    pickedDiscoveryChannel: null,
    otherDiscoveryDetail: "",
    pickedAppLanguageCode: "en",
    pickedVoiceLanguageCode: "auto",
    pickedEyeAvatar: "classic",
    pickedEyeColor: "mint",
    hatchCompleted: false,
    pickedVoiceId: "Aoede",
    selectedSkillIds: SKILL_CATALOG.filter((s) => s.preselected).map((s) => s.id),
    unavailableSkillIds: [],
    fridayChatInstalled: false,
    fridayChatOptedOut: false,
    omoInstalled: false,
    subagentsInstalling: false,
    subagentsStatus: "",
    isSignedIn: false,
    signedInFirstName: "friend",
    signInError: null,
    waitingForModel: null,
    notchCardPhase: "permissionIntro",
    activePermissionStep: "microphone",
    grantedPermissions: [],
    showPermissionGuide: false,
    guideDragCompleted: false,
    tourMusicMuted: false,
    completedTutorialSteps: [],
    furthestTutorialStepIndex: 0,
    showSkipWinBack: false,
    skippedTour: false,
    outOfTurnNotice: null,
    micLevel: 0,
    micLevelsHistory: Array.from({ length: 18 }, () => 0.08),
    micConfirmed: false,
    selectedMicName: "System Default",
    availableMicNames: ["System Default"],
    speakerVolumePercent: 0,
    speakerConfirmed: false,
    voiceHelloState: "waiting",
    voiceHelloUseTyping: false,
    voiceHelloReply: "",
    interviewTranscript: [],
    interviewUseTyping: true,
    interviewDone: false,
    emailDraftText: "",
    dictationText: "",
    editText: "hey can u send me the goat pics",
    finaleDrawingShown: false,
    cleanCaptureMode: false,
    showStepJumper: false,
    canTalk: false,
    canDrive: false,
  };
}
