import { computeColumnWidth, computeMaxStackHeight } from "../drop/dropSizing";
import {
  BALL_RADIUS,
  bottom,
  clamp,
  DRAG_PANEL_SIZE,
  right,
  type Display,
  type Edge,
  type Placement,
  type Point,
  type Rect,
} from "../physics/islandBall";
import {
  getActiveNotificationPrompt,
  type AgentPhase,
  type AppState,
  type IslandPromptItem,
} from "../state/appState";
import {
  ISLAND_PALETTE_DARK,
  ISLAND_RADIUS,
  ISLAND_SIZE,
  type IslandPalette,
} from "../theme/tokens";

export { buildDockedDropPaths, type DropSvgPaths } from "./dropPaths";

export type IslandCanvasMode = "compact" | "hover" | "compose" | "nudge" | "dragging";

export interface IslandLayoutInputs {
  readonly isHovered: boolean;
  readonly isPointerOver: boolean;
  readonly isComposing?: boolean;
  readonly isOrb?: boolean;
  readonly edge?: Edge;
  readonly fraction?: number;
  readonly activeComposePrompt?: IslandPromptItem | null;
  readonly measuredComposerHeight?: number;
  readonly showsBriefError: boolean;
  readonly windowWidth: number;
  readonly windowHeight?: number;
  readonly screenWorkHeight?: number;
}

export interface IslandSurfaceLayout {
  readonly canvasMode: IslandCanvasMode;
  readonly edge: Edge;
  readonly isOrb: boolean;
  readonly isVerticalEdge: boolean;
  readonly hoverGrowsUp: boolean;
  readonly stackUp: boolean;
  readonly dropWidth: number;
  readonly dropHeight: number;
  readonly earRadius: number;
  readonly outerCornerRadius: number;
  readonly panelWidth: number;
  readonly panelHeight: number;
  readonly dropOriginX: number;
  readonly dropOriginY: number;
  readonly bubbleColumnWidth: number;
  readonly bubbleMaxHeight: number;
  readonly showsExtraHoverInfo: boolean;
  readonly showsBriefError: boolean;
  readonly showsMeter: boolean;
  readonly accentColor: string | null;
  readonly activeNotificationPrompt: IslandPromptItem | null;
  readonly tucked: boolean;
}

export function assertNever(value: never): never {
  throw new Error(`Unhandled variant: ${String(value)}`);
}

export function phaseAccentColor(
  phase: AgentPhase,
  micClosed: boolean,
  palette: IslandPalette = ISLAND_PALETTE_DARK,
): string | null {
  switch (phase) {
    case "idle":
      return null;
    case "connecting":
      return palette.accentConnect;
    case "listening":
      return micClosed ? palette.accentMuted : palette.accentSystem;
    case "thinking":
      return palette.accentThinking;
    case "speaking":
      return palette.accentVoice;
    case "acting":
      return palette.accentSystem;
    case "error":
      return palette.accentError;
    default:
      return assertNever(phase);
  }
}

export function promptDotColor(
  item: IslandPromptItem,
  palette: IslandPalette = ISLAND_PALETTE_DARK,
): string {
  switch (item.kind) {
    case "agentQuestion":
      return palette.accentNudge;
    case "agentFinished":
    case "fridayQuestion":
      return palette.accentSuccess;
    default:
      return assertNever(item.kind);
  }
}

export function phaseShowsMeter(phase: AgentPhase): boolean {
  switch (phase) {
    case "idle":
    case "error":
      return false;
    case "connecting":
    case "listening":
    case "thinking":
    case "speaking":
    case "acting":
      return true;
    default:
      return assertNever(phase);
  }
}

export function computeBubbleColumnWidth(
  nudge: string,
  windowWidth: number,
): number {
  return computeColumnWidth({
    chat: [],
    nudge,
    prompt: null,
    windowWidth,
  });
}

export function resolveIslandLayout(
  state: AppState,
  inputs: IslandLayoutInputs,
  palette: IslandPalette = ISLAND_PALETTE_DARK,
): IslandSurfaceLayout {
  const edge: Edge = inputs.edge ?? "top";
  const fraction = clamp(inputs.fraction ?? 0.5, 0.08, 0.92);
  const isOrb = Boolean(inputs.isOrb);
  const isVerticalEdge = (edge === "left" || edge === "right") && !isOrb;
  const hoverGrowsUp = isVerticalEdge && fraction >= 0.22;
  const stackUp = isVerticalEdge && fraction >= 0.25;

  const trimmedNudge = state.nudge.trim();
  const trimmedError = state.errorText.trim();
  const trimmedAction = state.actionText.trim();
  const trimmedCaption = state.caption.trim();

  const hasNudge = trimmedNudge.length > 0;
  const hasErrorText = state.phase === "error" && trimmedError.length > 0;
  const hasActionText = state.phase === "acting" && trimmedAction.length > 0;
  const hasCaptionText =
    (state.phase === "listening" || state.phase === "speaking") &&
    trimmedCaption.length > 0;

  const showsExtraHoverInfo =
    hasErrorText || hasNudge || hasActionText || hasCaptionText;

  const activeNotificationPrompt = getActiveNotificationPrompt(state);
  const hasFridayPrompts =
    state.prompts.some((p) => p.kind === "fridayQuestion") ||
    state.localAgentPrompts.some((p) => p.kind === "fridayQuestion");

  const isComposing = !isOrb && Boolean(inputs.isComposing);
  const activeComposePrompt = isComposing
    ? (inputs.activeComposePrompt ?? null)
    : null;

  const restMode: IslandCanvasMode =
    !hasFridayPrompts && hasNudge ? "nudge" : "compact";
  const canvasMode: IslandCanvasMode = isOrb
    ? "dragging"
    : isComposing
      ? "compose"
      : inputs.isHovered
        ? "hover"
        : restMode;

  const bubbleColumnWidth = computeColumnWidth({
    chat: isComposing ? state.chat : [],
    nudge: state.nudge,
    prompt: activeComposePrompt,
    windowWidth: inputs.windowWidth,
  });

  if (isOrb) {
    const d = BALL_RADIUS * 2;
    const inset = (DRAG_PANEL_SIZE - d) * 0.5;
    return {
      canvasMode: "dragging",
      edge,
      isOrb: true,
      isVerticalEdge: false,
      hoverGrowsUp: false,
      stackUp,
      dropWidth: d,
      dropHeight: d,
      earRadius: 0,
      outerCornerRadius: BALL_RADIUS,
      panelWidth: DRAG_PANEL_SIZE,
      panelHeight: DRAG_PANEL_SIZE,
      dropOriginX: inset,
      dropOriginY: inset,
      bubbleColumnWidth,
      bubbleMaxHeight: 0,
      showsExtraHoverInfo: false,
      showsBriefError: false,
      showsMeter: phaseShowsMeter(state.phase),
      accentColor: phaseAccentColor(state.phase, state.micClosed, palette),
      activeNotificationPrompt,
      tucked: false,
    };
  }

  const composerH = Math.max(
    ISLAND_SIZE.composerMinHeight,
    Math.min(
      168,
      Math.round((inputs.measuredComposerHeight ?? ISLAND_SIZE.composerMinHeight) * 2) / 2,
    ),
  );

  const showingBriefError =
    !isComposing &&
    !inputs.isHovered &&
    state.phase === "error" &&
    inputs.showsBriefError &&
    hasErrorText;

  let earRadius: number;
  let outerCornerRadius: number;
  let dropWidth: number;
  let dropHeight: number;

  if (isComposing) {
    earRadius = 11;
    outerCornerRadius = ISLAND_RADIUS.composer;
    dropWidth = isVerticalEdge ? bubbleColumnWidth : bubbleColumnWidth + earRadius * 2;
    dropHeight = isVerticalEdge ? composerH + earRadius * 2 : composerH;
  } else if (inputs.isHovered) {
    earRadius = 10;
    outerCornerRadius = 18;
    if (isVerticalEdge) {
      dropWidth = 36;
      dropHeight = 106 + earRadius * 2;
    } else {
      dropWidth = 108 + earRadius * 2;
      dropHeight = 36 + (showsExtraHoverInfo ? 20 : 0);
    }
  } else {
    earRadius = 10;
    outerCornerRadius = 18;
    if (isVerticalEdge) {
      dropWidth = showingBriefError ? 220 : 36;
      dropHeight = (showingBriefError ? 40 : 46) + earRadius * 2;
    } else {
      dropWidth = (showingBriefError ? 224 : 46) + earRadius * 2;
      dropHeight = 36;
    }
  }

  const maxAvailHeight = inputs.screenWorkHeight ?? inputs.windowHeight ?? 680;
  const hasBubbles =
    isComposing
      ? state.projectPickerOpen ||
        activeComposePrompt !== null ||
        state.chat.length > 0 ||
        state.chatReplying ||
        hasNudge
      : canvasMode === "nudge";
  const bubbleMaxHeight = isComposing
    ? computeMaxStackHeight(dropHeight, Math.min(680, maxAvailHeight))
    : canvasMode === "nudge"
      ? 120
      : 0;

  let panelWidth: number;
  let panelHeight: number;
  let dropOriginX: number;
  let dropOriginY: number;

  if (isComposing) {
    const stackReserve = hasBubbles ? Math.min(bubbleMaxHeight, 440) + 34 : 20;
    if (isVerticalEdge) {
      panelWidth = bubbleColumnWidth + 38;
      panelHeight = Math.min(maxAvailHeight - 8, dropHeight + stackReserve + 28);
      dropOriginX = edge === "right" ? panelWidth - dropWidth : 0;
      dropOriginY = stackUp ? panelHeight - dropHeight - 6 : 6;
    } else {
      panelWidth = Math.max(bubbleColumnWidth + 44, dropWidth + 24);
      panelHeight = Math.min(maxAvailHeight - 8, dropHeight + stackReserve + 18);
      dropOriginX = (panelWidth - dropWidth) * 0.5;
      dropOriginY = 0;
    }
  } else if (canvasMode === "nudge") {
    panelWidth = Math.max(bubbleColumnWidth + 44, dropWidth + 24);
    panelHeight = dropHeight + 136;
    dropOriginX = isVerticalEdge
      ? edge === "right"
        ? panelWidth - dropWidth
        : 0
      : (panelWidth - dropWidth) * 0.5;
    dropOriginY = 0;
  } else if (inputs.isHovered) {
    if (isVerticalEdge) {
      panelWidth = 36 + 118;
      panelHeight = 126 + 24;
      dropOriginX = edge === "right" ? panelWidth - dropWidth : 0;
      dropOriginY = hoverGrowsUp ? panelHeight - dropHeight - 12 : 12;
    } else {
      panelWidth = Math.max(180, 128 + 32);
      panelHeight = Math.max(120, (showsExtraHoverInfo ? 56 : 36) + 38);
      dropOriginX = (panelWidth - dropWidth) * 0.5;
      dropOriginY = 0;
    }
  } else if (isVerticalEdge) {
    panelWidth = Math.max(dropWidth + 18, 54);
    panelHeight = Math.max(dropHeight + 12, 78);
    dropOriginX = edge === "right" ? panelWidth - dropWidth : 0;
    dropOriginY = (panelHeight - dropHeight) * 0.5;
  } else {
    panelWidth = Math.max(dropWidth + 24, 180);
    panelHeight = Math.max(dropHeight + 24, 120);
    dropOriginX = (panelWidth - dropWidth) * 0.5;
    dropOriginY = 0;
  }

  let accentColor = phaseAccentColor(state.phase, state.micClosed, palette);
  if (accentColor === null && state.phase === "idle") {
    if (activeComposePrompt) {
      accentColor = promptDotColor(activeComposePrompt, palette);
    } else if (activeNotificationPrompt) {
      accentColor = promptDotColor(activeNotificationPrompt, palette);
    } else if (hasNudge) {
      accentColor = palette.accentNudge;
    }
  }

  const tucked =
    state.fullScreenVideo &&
    state.phase === "idle" &&
    restMode === "compact" &&
    !inputs.isPointerOver &&
    !inputs.isHovered &&
    !isComposing;

  return {
    canvasMode,
    edge,
    isOrb: false,
    isVerticalEdge,
    hoverGrowsUp,
    stackUp,
    dropWidth,
    dropHeight,
    earRadius,
    outerCornerRadius,
    panelWidth: Math.ceil(panelWidth),
    panelHeight: Math.ceil(panelHeight),
    dropOriginX,
    dropOriginY,
    bubbleColumnWidth,
    bubbleMaxHeight,
    showsExtraHoverInfo,
    showsBriefError: showingBriefError,
    showsMeter: phaseShowsMeter(state.phase),
    accentColor,
    activeNotificationPrompt,
    tucked,
  };
}

export function computeDockedFrame(
  layout: IslandSurfaceLayout,
  placement: Placement,
  screen: Display,
): Rect {
  const w = layout.panelWidth;
  const h = layout.panelHeight;
  const vis = screen.work;
  const frac = clamp(placement.fraction, 0.08, 0.92);

  if (placement.edge === "left" || placement.edge === "right") {
    const x = placement.edge === "left" ? screen.frame.x : right(screen.frame) - w;
    const anchorY = vis.y + frac * vis.height;
    const dropCenterY = layout.dropOriginY + layout.dropHeight * 0.5;
    const rawY = anchorY - dropCenterY;
    const maxY = Math.max(vis.y + 4, bottom(vis) - h - 4);
    const y = clamp(rawY, vis.y + 4, maxY);
    return { x: Math.round(x), y: Math.round(y), width: w, height: h };
  }

  const centerX = vis.x + frac * vis.width;
  const maxX = Math.max(vis.x + 4, right(vis) - w - 4);
  const x = clamp(centerX - w * 0.5, vis.x + 4, maxX);
  return { x: Math.round(x), y: Math.round(screen.frame.y), width: w, height: h };
}

export function computeOrbScale(options: {
  readonly isOrb: boolean;
  readonly isFlying: boolean;
  readonly bounceSquash: number;
  readonly bounceNormal: Point;
  readonly velocity: Point;
  readonly reduceMotion: boolean;
}): { readonly scaleX: number; readonly scaleY: number } {
  if (!options.isOrb || options.reduceMotion) {
    return { scaleX: 1, scaleY: 1 };
  }
  let sx = 1;
  let sy = 1;
  if (options.bounceSquash > 0.01) {
    const q = options.bounceSquash;
    const nx = Math.abs(options.bounceNormal.x);
    const ny = Math.abs(options.bounceNormal.y);
    sx += (ny * 0.14 - nx * 0.18) * q;
    sy += (nx * 0.14 - ny * 0.18) * q;
  } else if (options.isFlying) {
    const spd = Math.hypot(options.velocity.x, options.velocity.y);
    if (spd > 420) {
      const amt = Math.min(0.08, (spd - 420) / 3600);
      const ux = Math.abs(options.velocity.x) / spd;
      const uy = Math.abs(options.velocity.y) / spd;
      sx += (ux - uy) * amt;
      sy += (uy - ux) * amt;
    }
  }
  return { scaleX: sx, scaleY: sy };
}
