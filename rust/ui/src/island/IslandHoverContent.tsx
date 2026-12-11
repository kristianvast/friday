import { FridayFace } from "../face/FridayFace";
import type { FaceInputs } from "../face/faceTypes";
import { DROP_ACTIONS, type AppState, type DropAction } from "../state/appState";
import { ISLAND_MOTION } from "../theme/tokens";
import { DropIcon, iconForAction, labelForAction } from "./DropIcon";
import { HoverExtraStrip } from "./HoverExtraStrip";
import type { IslandSurfaceLayout } from "./layout";

export interface IslandHoverContentProps {
  readonly state: AppState;
  readonly layout: IslandSurfaceLayout;
  readonly faceInputs: FaceInputs;
  readonly hoverIconsShown: boolean;
  readonly hoveredAction: DropAction | null;
  readonly reduceMotion: boolean;
  readonly onFacePress: () => void;
  readonly onActionHover: (action: DropAction | null) => void;
  readonly onActionPress: (action: DropAction) => void;
}

export function IslandHoverContent({
  state,
  layout,
  faceInputs,
  hoverIconsShown,
  hoveredAction,
  reduceMotion,
  onFacePress,
  onActionHover,
  onActionPress,
}: IslandHoverContentProps) {
  const hasNudge = state.nudge.trim().length > 0;

  const renderActionButton = (action: DropAction) => {
    const focused = hoveredAction === action;
    const showBadge = action === "chat" && hasNudge;
    const title = labelForAction(action);
    return (
      <button
        key={action}
        type="button"
        data-no-drag="true"
        aria-label={title}
        title={title}
        className={
          focused
            ? "island-hover-action island-hover-action--focused"
            : "island-hover-action"
        }
        style={{
          opacity: hoverIconsShown ? 1 : 0,
          transitionDelay:
            !reduceMotion && hoverIconsShown
              ? `${ISLAND_MOTION.hoverIconFadeInDelayMs}ms`
              : "0ms",
          transitionDuration: reduceMotion
            ? "140ms"
            : `${hoverIconsShown ? ISLAND_MOTION.hoverIconFadeInMs : ISLAND_MOTION.hoverIconFadeOutMs}ms`,
        }}
        onPointerEnter={() => onActionHover(action)}
        onPointerLeave={() => {
          if (hoveredAction === action) onActionHover(null);
        }}
        onClick={(e) => {
          e.stopPropagation();
          onActionPress(action);
        }}
      >
        <DropIcon kind={iconForAction(action)} />
        {showBadge ? (
          <span className="island-action-badge" aria-hidden="true" />
        ) : null}
      </button>
    );
  };

  if (layout.isVerticalEdge) {
    const faceButton = (
      <button
        type="button"
        className="island-face-btn island-face-btn--vertical"
        aria-label="Friday"
        onClick={onFacePress}
      >
        <FridayFace
          inputs={faceInputs}
          width={30}
          height={30}
          avatar={state.face.avatar}
          color={state.face.color}
          mood={state.face.mood}
          reduceMotion={reduceMotion}
        />
      </button>
    );

    return (
      <div
        className={
          layout.hoverGrowsUp
            ? "island-hover-col island-hover-col--up"
            : "island-hover-col"
        }
        style={{ paddingBlock: layout.earRadius + 6 }}
      >
        {!layout.hoverGrowsUp ? (
          <div className="island-hover-col-face-top">{faceButton}</div>
        ) : null}
        <div className="island-hover-col-actions">
          {DROP_ACTIONS.map(renderActionButton)}
        </div>
        {layout.hoverGrowsUp ? (
          <div className="island-hover-col-face-bottom">{faceButton}</div>
        ) : null}
      </div>
    );
  }

  return (
    <div className="island-hover-layout">
      <div
        className="island-hover-row"
        style={{ paddingInline: layout.earRadius + 8 }}
      >
        <button
          type="button"
          className="island-face-btn island-face-btn--hover"
          aria-label="Friday"
          onClick={onFacePress}
        >
          <FridayFace
            inputs={faceInputs}
            width={32}
            height={28}
            avatar={state.face.avatar}
            color={state.face.color}
            mood={state.face.mood}
            reduceMotion={reduceMotion}
          />
        </button>

        {DROP_ACTIONS.map(renderActionButton)}
      </div>

      {layout.showsExtraHoverInfo ? (
        <div
          className="island-hover-extra-wrap"
          style={{ paddingInline: layout.earRadius + 10 }}
        >
          <HoverExtraStrip
            state={state}
            reduceMotion={reduceMotion}
            onNudgeClick={onFacePress}
          />
        </div>
      ) : null}
    </div>
  );
}
