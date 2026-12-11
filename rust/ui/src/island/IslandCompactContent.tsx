import { AgentFace } from "../face/AgentFace";
import { FridayFace } from "../face/FridayFace";
import type { FaceInputs } from "../face/faceTypes";
import type { TuckRender } from "../physics/islandTuck";
import {
  getPromptAgentKey,
  isAgentPrompt,
  type AppState,
} from "../state/appState";
import { ISLAND_PALETTE_DARK } from "../theme/tokens";
import {
  phaseAccentColor,
  promptDotColor,
  type IslandSurfaceLayout,
} from "./layout";
import { LevelMeter } from "./LevelMeter";
import { NudgeDot } from "./NudgeDot";

export interface IslandCompactContentProps {
  readonly state: AppState;
  readonly layout: IslandSurfaceLayout;
  readonly faceInputs: FaceInputs;
  readonly isPointerOver: boolean;
  readonly reduceMotion: boolean;
  readonly tuckRender?: TuckRender | null;
  readonly onPress: () => void;
}

export function IslandCompactContent({
  state,
  layout,
  faceInputs,
  isPointerOver,
  reduceMotion,
  tuckRender = null,
  onPress,
}: IslandCompactContentProps) {
  const meterColor =
    phaseAccentColor(state.phase, state.micClosed, ISLAND_PALETTE_DARK) ??
    ISLAND_PALETTE_DARK.accentSystem;
  const meterLevel =
    state.phase === "speaking" ? state.outLevel : state.micLevel;
  const meterMuted = state.phase === "listening" && state.micClosed;
  const agentNoticePrompt = state.prompts.find(isAgentPrompt) ?? null;
  const padInline = layout.isVerticalEdge
    ? state.phase !== "idle"
      ? 6
      : 0
    : layout.earRadius + (state.phase !== "idle" ? 6 : 0);
  const padBlock = layout.isVerticalEdge ? layout.earRadius : 0;

  const faceStyle = tuckRender
    ? {
        transform: `translate3d(${tuckRender.contentOffsetX}px, ${tuckRender.contentOffsetY}px, 0) scale(${tuckRender.eyeScaleX}, ${tuckRender.eyeScaleY})`,
        opacity: tuckRender.contentOpacity,
      }
    : undefined;

  return (
    <button
      type="button"
      className="island-compact-btn"
      aria-label="Friday"
      style={{
        paddingInline: padInline,
        paddingBlock: padBlock,
      }}
      onClick={onPress}
    >
      <span
        className={
          isPointerOver
            ? "island-face-slot island-face-slot--over"
            : "island-face-slot"
        }
        style={faceStyle}
      >
        {agentNoticePrompt ? (
          <AgentFace
            agentKey={getPromptAgentKey(agentNoticePrompt)}
            avoidingFridayColor={state.face.color}
            inputs={faceInputs}
            width={32}
            height={28}
            reduceMotion={reduceMotion}
          />
        ) : (
          <FridayFace
            inputs={faceInputs}
            width={32}
            height={28}
            avatar={state.face.avatar}
            color={state.face.color}
            mood={state.face.mood}
            reduceMotion={reduceMotion}
          />
        )}
        {layout.showsMeter ? (
          <span className="island-meter-overlay">
            <LevelMeter
              color={meterColor}
              level={meterLevel}
              muted={meterMuted}
              reduceMotion={reduceMotion}
              size={4.5}
            />
          </span>
        ) : null}
        {state.phase === "idle" && layout.activeNotificationPrompt ? (
          <span className="island-prompt-dot-overlay">
            <NudgeDot
              reduceMotion={reduceMotion}
              size={6.5}
              color={promptDotColor(layout.activeNotificationPrompt)}
            />
          </span>
        ) : null}
      </span>

      {layout.showsBriefError ? (
        <span className="island-brief-error">{state.errorText.trim()}</span>
      ) : null}
    </button>
  );
}
