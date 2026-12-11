import { EYE_AVATARS, EYE_COLORS, FACE_MOODS } from "../face/faceTypes";
import {
  AGENT_PHASES,
  APPEARANCES,
  DEFAULT_APP_STATE,
  DROP_ACTIONS,
  DROP_CHAT_KINDS,
  GLASS_STYLES,
  type AgentPhase,
  type AppState,
  type ChatLine,
  type DropAction,
  type IslandPromptItem,
} from "./appState";
import {
  DEMO_COMPOSE_CHAT,
  DEMO_COMPOSE_REPLYING_CHAT,
  DEMO_LONG_QUESTION,
  DEMO_PROJECTS,
  DEMO_SAMPLE_FINISHED,
  DEMO_SAMPLE_QUESTION,
  DEMO_SHORT_FINISHED,
} from "./demoFixtures";
import {
  firstValue,
  flagOn,
  matchEnum,
  matchNullableEnum,
  parseFinite,
} from "./queryParsers";

export interface DemoConfig {
  readonly state: AppState;
  readonly forcedHover: boolean;
  readonly forcedHoverAction: DropAction | null;
  readonly forcedCompose: boolean;
  readonly forcedComposeForPrompt: boolean;
  readonly initialDraft: string;
  readonly forceBriefError: boolean;
  readonly fixedTimeSec: number | null;
  readonly simulateAudio: boolean;
  readonly edge?: "left" | "right" | "top";
  readonly fraction?: number;
  readonly forceOrb?: boolean;
  readonly forceCheer?: boolean;
  readonly forceSquash?: number;
  readonly forceHoop?: boolean;
}

const DEFAULT_DEMO_NUDGE = "Gate changed to B14 for your 3:20 PM flight.";
const DEFAULT_DEMO_SPEAKING_CAPTION = "On it. Your Tuesday afternoon is clear.";
const DEFAULT_DEMO_ACTION = "Opening Safari";
const DEFAULT_DEMO_ERROR = "Lost connection to voice server";
const DEFAULT_DEMO_CHAT_ACTION = "Reading Google Chrome";

export function demoSpeechLevel(t: number, seed: number): number {
  const phraseGate = Math.sin(t * 0.85 + seed) * 0.5 + 0.5;
  const pauseDamp = phraseGate < 0.14 ? (phraseGate / 0.14) * 0.25 : 1.0;
  const syllable1 = Math.sin(t * 4.9 + seed) * 0.5 + 0.5;
  const syllable2 = Math.sin(t * 7.6 + seed * 1.7) * 0.5 + 0.5;
  const cadence = Math.sin(t * 2.1 + seed * 0.6) * 0.5 + 0.5;
  const combined = (syllable1 * 0.45 + syllable2 * 0.3 + cadence * 0.25) * pauseDamp;
  const shaped = Math.pow(combined, 1.15);
  return Math.min(0.95, Math.max(0.06, 0.08 + shaped * 0.84));
}

function defaultTextForPhase(
  phase: AgentPhase,
  overrides: {
    readonly caption: string | null;
    readonly action: string | null;
    readonly error: string | null;
  },
): { readonly caption: string; readonly actionText: string; readonly errorText: string } {
  switch (phase) {
    case "idle":
      return {
        caption: overrides.caption ?? "",
        actionText: overrides.action ?? "",
        errorText: overrides.error ?? "",
      };
    case "connecting":
    case "listening":
    case "thinking":
      return { caption: overrides.caption ?? "", actionText: "", errorText: "" };
    case "speaking":
      return {
        caption: overrides.caption ?? DEFAULT_DEMO_SPEAKING_CAPTION,
        actionText: "",
        errorText: "",
      };
    case "acting":
      return {
        caption: overrides.caption ?? "",
        actionText: overrides.action ?? DEFAULT_DEMO_ACTION,
        errorText: "",
      };
    case "error":
      return {
        caption: "",
        actionText: "",
        errorText: overrides.error ?? DEFAULT_DEMO_ERROR,
      };
  }
}

export function parseDemoQuery(search: string): DemoConfig {
  const params = new URLSearchParams(search);
  const phase = matchEnum(firstValue(params, "phase"), AGENT_PHASES, "idle");
  const micClosed = flagOn(params, "micClosed", "mic-closed");
  const projectsFlag = flagOn(params, "projects");
  const replyingFlag = flagOn(params, "replying");
  const streamingFlag = flagOn(params, "streaming");
  const draftParam = firstValue(params, "draft");
  const initialDraft = draftParam ?? "";

  const agentNotice = flagOn(params, "agentNotice", "agent-notice");
  const agentQuestion = flagOn(params, "agentQuestion", "agent-question");
  const agentLongQuestion = flagOn(params, "agentLongQuestion", "agent-long-question");
  const agentFinished = flagOn(params, "agentFinished", "agent-finished");
  const agentShortFinished = flagOn(params, "agentShortFinished", "agent-short-finished");

  const composeExplicit = flagOn(params, "compose");
  const composeForPrompt =
    agentQuestion || agentLongQuestion || agentFinished || agentShortFinished;
  const composeChat =
    composeExplicit || projectsFlag || replyingFlag || streamingFlag || draftParam !== null;
  const forcedCompose = composeChat || composeForPrompt;
  const forcedHover = !forcedCompose && flagOn(params, "hover");
  const explicitAction = matchNullableEnum(
    firstValue(params, "hoverAction", "hover-action"),
    DROP_ACTIONS,
  );

  const nudgeParam = firstValue(params, "nudge");
  let nudge = "";
  if (nudgeParam !== null) {
    const trimmed = nudgeParam.trim();
    const lowered = trimmed.toLowerCase();
    if (lowered !== "0" && lowered !== "false" && lowered !== "no") {
      nudge = trimmed === "" || lowered === "1" || lowered === "true" ? DEFAULT_DEMO_NUDGE : trimmed;
    }
  }

  let prompts: readonly IslandPromptItem[] = [];
  if (agentLongQuestion) prompts = [DEMO_LONG_QUESTION];
  else if (agentQuestion || agentNotice) prompts = [DEMO_SAMPLE_QUESTION, DEMO_SAMPLE_FINISHED];
  else if (agentShortFinished) prompts = [DEMO_SHORT_FINISHED];
  else if (agentFinished) prompts = [DEMO_SAMPLE_FINISHED];

  const actionOverride = firstValue(params, "action");
  let chat: readonly ChatLine[] = [];
  let chatReplying = false;
  let chatStreaming = false;
  let chatAction = "";

  if (composeChat && !composeForPrompt) {
    if (replyingFlag) {
      chat = DEMO_COMPOSE_REPLYING_CHAT;
      chatReplying = true;
      chatAction = actionOverride ?? DEFAULT_DEMO_CHAT_ACTION;
    } else if (streamingFlag) {
      chat = [
        ...DEMO_COMPOSE_REPLYING_CHAT,
        {
          id: "demo-c-stream",
          fromUser: false,
          text: "Yes — checking your second Chrome tab right now…",
        },
      ];
      chatReplying = true;
      chatStreaming = true;
    } else {
      chat = DEMO_COMPOSE_CHAT;
    }
  }

  const text = defaultTextForPhase(phase, {
    caption: firstValue(params, "caption"),
    action: actionOverride,
    error: firstValue(params, "error"),
  });

  const fixedTimeSec = parseFinite(firstValue(params, "t"));
  const explicitMic = parseFinite(firstValue(params, "micLevel", "mic-level"));
  const explicitOut = parseFinite(firstValue(params, "outLevel", "out-level"));
  const clarityNum = parseFinite(firstValue(params, "clarity"));
  const sampleT = fixedTimeSec ?? 2.2;
  const errorPeekRaw = firstValue(params, "errorPeek", "error-peek");
  const edgeRaw = firstValue(params, "edge");
  const edge: "left" | "right" | "top" | undefined =
    edgeRaw === "left" || edgeRaw === "right" || edgeRaw === "top"
      ? edgeRaw
      : undefined;
  const fraction = parseFinite(firstValue(params, "fraction")) ?? undefined;
  const forceOrb = flagOn(params, "orb", "dragging");
  const forceCheer = flagOn(params, "cheer");
  const forceSquash = parseFinite(firstValue(params, "squash")) ?? undefined;
  const forceHoop = flagOn(params, "hoop");

  const state: AppState = {
    ...DEFAULT_APP_STATE,
    phase,
    micLevel:
      explicitMic !== null
        ? Math.min(1, Math.max(0, explicitMic))
        : phase === "listening" && !micClosed
          ? demoSpeechLevel(sampleT, 0.4)
          : 0,
    outLevel:
      explicitOut !== null
        ? Math.min(1, Math.max(0, explicitOut))
        : phase === "speaking"
          ? demoSpeechLevel(sampleT, 2.1)
          : 0,
    caption: text.caption,
    actionText: text.actionText,
    errorText: text.errorText,
    micClosed,
    nudge,
    prompts,
    chat,
    dropChatKind: matchNullableEnum(
      firstValue(params, "chatKind", "chat-kind", "kind"),
      DROP_CHAT_KINDS,
    ),
    projects: DEMO_PROJECTS,
    dropProjectPath: projectsFlag ? (DEMO_PROJECTS[0]?.path ?? null) : null,
    projectPickerOpen: projectsFlag,
    chatReplying,
    chatStreaming,
    chatAction,
    canLeavePromptUnread: flagOn(params, "canLeaveUnread", "can-leave-unread"),
    fullScreenVideo: flagOn(params, "fullScreenVideo", "full-screen-video"),
    face: {
      avatar: matchEnum(firstValue(params, "avatar"), EYE_AVATARS, DEFAULT_APP_STATE.face.avatar),
      color: matchEnum(
        firstValue(params, "eyeColor", "eye-color", "color"),
        EYE_COLORS,
        DEFAULT_APP_STATE.face.color,
      ),
      mood: matchEnum(firstValue(params, "mood"), FACE_MOODS, DEFAULT_APP_STATE.face.mood),
    },
    glass: {
      style: matchEnum(firstValue(params, "glass"), GLASS_STYLES, DEFAULT_APP_STATE.glass.style),
      clarity:
        clarityNum === null
          ? DEFAULT_APP_STATE.glass.clarity
          : Math.min(1, Math.max(0, clarityNum)),
    },
    appearance: matchEnum(
      firstValue(params, "appearance"),
      APPEARANCES,
      DEFAULT_APP_STATE.appearance,
    ),
  };

  return {
    state,
    forcedHover,
    forcedHoverAction: forcedHover ? (explicitAction ?? "chat") : null,
    forcedCompose,
    forcedComposeForPrompt: composeForPrompt,
    initialDraft,
    forceBriefError:
      phase === "error" &&
      text.errorText.trim().length > 0 &&
      errorPeekRaw !== "0" &&
      errorPeekRaw !== "false",
    fixedTimeSec,
    simulateAudio:
      fixedTimeSec === null && explicitMic === null && explicitOut === null,
    edge,
    fraction,
    forceOrb,
    forceCheer,
    forceSquash,
    forceHoop,
  };
}
