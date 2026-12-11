import type { FaceInputs, Point2D } from "../face/faceTypes";
import {
  DROP_ACTIONS,
  toFacePhase,
  type AppState,
  type DropAction,
} from "../state/appState";
import { ISLAND_MOTION, ISLAND_SIZE, type SpringSpec } from "../theme/tokens";
import type { IslandSurfaceLayout } from "./layout";

export function selectIslandSpring(options: {
  readonly reduceMotion: boolean;
  readonly isComposing: boolean;
  readonly isHovered: boolean;
  readonly lastWasClose: boolean;
  readonly bubblesExiting: boolean;
}): SpringSpec {
  if (options.reduceMotion) return ISLAND_MOTION.reducedMotion;
  if (options.isComposing) return ISLAND_MOTION.composeOpenSpring;
  if ((options.lastWasClose || options.bubblesExiting) && !options.isHovered) {
    return ISLAND_MOTION.composeCloseSpring;
  }
  return ISLAND_MOTION.hoverSpring;
}

export function buildIslandFaceInputs(
  state: AppState,
  awake: boolean,
  motion?: {
    readonly dragging?: boolean;
    readonly travel?: Point2D | null;
    readonly cheer?: boolean;
  },
): FaceInputs {
  return {
    phase: toFacePhase(state.phase),
    micClosed: state.micClosed,
    micLevel: state.micLevel,
    outLevel: state.outLevel,
    awake,
    dragging: motion?.dragging ?? false,
    travel: motion?.travel ?? null,
    cheer: motion?.cheer ?? false,
    startAwake: state.phase !== "idle" || awake || Boolean(motion?.dragging || motion?.travel),
  };
}

export function computeHoverTooltipX(
  action: DropAction | null,
  dropWidth: number,
): number {
  if (!action) return 0;
  const idx = DROP_ACTIONS.indexOf(action);
  const iconsTotalW =
    DROP_ACTIONS.length * ISLAND_SIZE.hoverButton +
    Math.max(0, DROP_ACTIONS.length - 1) * 2;
  const rowStart = (dropWidth - (32 + 4 + 2 + iconsTotalW)) * 0.5;
  return (
    rowStart +
    38 +
    idx * ISLAND_SIZE.hoverIconStep +
    ISLAND_SIZE.hoverButton * 0.5
  );
}

export function computeHoverTooltipPosition(
  action: DropAction | null,
  layout: IslandSurfaceLayout,
  animatedSize: { readonly width: number; readonly height: number },
): { readonly left: number; readonly top: number; readonly align: "center" | "left" | "right" } {
  if (!action) return { left: 0, top: 0, align: "center" };
  const idx = Math.max(0, DROP_ACTIONS.indexOf(action));
  if (layout.isVerticalEdge) {
    const iconBlockTop = layout.earRadius + 6 + (layout.hoverGrowsUp ? 0 : 34);
    const buttonCenterY =
      iconBlockTop + idx * ISLAND_SIZE.hoverIconStep + ISLAND_SIZE.hoverButton * 0.5;
    if (layout.edge === "right") {
      return { left: -6, top: buttonCenterY, align: "right" };
    }
    return { left: animatedSize.width + 6, top: buttonCenterY, align: "left" };
  }
  return {
    left: computeHoverTooltipX(action, animatedSize.width),
    top: animatedSize.height + 16,
    align: "center",
  };
}

export function deriveLiveStatusText(state: AppState): string {
  if (state.phase === "error") return state.errorText;
  if (state.phase === "acting") return state.actionText;
  if (state.chatReplying) return state.chatAction || "Friday is replying";
  return state.caption || state.nudge;
}
