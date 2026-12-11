import { useCallback, useEffect, useLayoutEffect, useMemo, useRef } from "react";
import { buildDropBubbleItems } from "../drop/dropSizing";
import { useDropCompose } from "../drop/useDropCompose";
import { HoopCanvas } from "../hoop/HoopCanvas";
import { DRAG_PANEL_SIZE } from "../physics/islandBall";
import type { DropAction, DropChatKind } from "../state/appState";
import { emitOutbound } from "../state/outbound";
import { useAppState } from "../state/useAppState";
import { ISLAND_PALETTE_DARK } from "../theme/tokens";
import { DropTooltipBadge, labelForAction } from "./DropIcon";
import { DropShape } from "./DropShape";
import { IslandDropContent } from "./IslandDropContent";
import { IslandOverlayStack } from "./IslandOverlayStack";
import {
  buildIslandFaceInputs,
  computeHoverTooltipPosition,
  deriveLiveStatusText,
  selectIslandSpring,
} from "./islandViewModel";
import {
  buildDockedDropPaths,
  computeDockedFrame,
  resolveIslandLayout,
} from "./layout";
import { useHitRects } from "./useHitRects";
import { useIslandInteraction } from "./useIslandInteraction";
import { useIslandMotion } from "./useIslandMotion";
import { useReducedMotion } from "./useReducedMotion";
import { useSpringSize } from "./useSpringSize";

const DEFAULT_WINDOW_WIDTH = 720;
const DEFAULT_WINDOW_HEIGHT = 680;

export function Island() {
  const app = useAppState();
  const { state } = app;
  const cssReduceMotion = useReducedMotion();

  const compose = useDropCompose({
    state,
    forcedCompose: app.forcedCompose,
    forcedComposeForPrompt: app.forcedComposeForPrompt,
    initialDraft: app.initialDraft,
    reduceMotion: cssReduceMotion,
    inboundCommand: app.inboundCommand,
    clearInboundCommand: app.clearInboundCommand,
    onResetComposerOpen: app.resetComposerStateOnOpen,
    onNewChat: app.newChat,
    onSetProjectPickerOpen: app.setProjectPickerOpen,
    onPickProject: app.pickProject,
    onCreateProject: app.createProject,
    onRefreshProjects: app.refreshProjects,
    onSubmitPrompt: app.submitPrompt,
    onDismissPrompt: app.dismissPrompt,
    onMarkPromptInteracted: app.markPromptInteracted,
    onLeavePromptUnread: app.leavePromptUnread,
  });

  const interaction = useIslandInteraction({
    state,
    forcedHover: app.forcedHover,
    forcedHoverAction: app.forcedHoverAction,
    forceBriefError: app.forceBriefError,
    isComposing: compose.isComposing,
    reduceMotion: cssReduceMotion,
  });

  const cancelOverlays = useCallback(() => {
    interaction.closeHoverImmediate();
    if (compose.isComposing) compose.closeCompose(false);
  }, [compose, interaction]);

  const demoMotion = useMemo(
    () =>
      app.isTauri
        ? undefined
        : {
            edge: app.demoEdge,
            fraction: app.demoFraction,
            forceOrb: app.demoOrb,
            forceCheer: app.demoCheer,
            forceSquash: app.demoSquash,
            forceHoop: app.demoHoop,
          },
    [
      app.demoCheer,
      app.demoEdge,
      app.demoFraction,
      app.demoHoop,
      app.demoOrb,
      app.demoSquash,
      app.isTauri,
    ],
  );

  const motion = useIslandMotion({
    state,
    cssReduceMotion,
    isComposing: compose.isComposing,
    isHovered: interaction.isHovered,
    isPointerOver: interaction.isPointerOver,
    onCancelOverlays: cancelOverlays,
    demo: demoMotion,
  });

  const reduceMotion = motion.reduceMotion;
  const stageRef = useRef<HTMLElement | null>(null);
  const screenWidth = motion.activeDisplay.work.width || DEFAULT_WINDOW_WIDTH;
  const screenHeight = motion.activeDisplay.work.height || DEFAULT_WINDOW_HEIGHT;

  const layout = useMemo(
    () =>
      resolveIslandLayout(
        state,
        {
          isHovered: interaction.isHovered && !motion.isOrb && !motion.isGliding,
          isPointerOver: interaction.isPointerOver,
          isComposing: compose.isComposing && !motion.isOrb && !motion.isGliding,
          isOrb: motion.isOrb,
          edge: motion.placement.edge,
          fraction: motion.placement.fraction,
          activeComposePrompt: compose.activePrompt,
          measuredComposerHeight: compose.measuredComposerHeight,
          showsBriefError: interaction.showsBriefError,
          windowWidth: Math.min(screenWidth, 720),
          windowHeight: Math.min(screenHeight, 680),
          screenWorkHeight: screenHeight,
        },
        ISLAND_PALETTE_DARK,
      ),
    [
      state,
      interaction.isHovered,
      interaction.isPointerOver,
      compose.isComposing,
      motion.isOrb,
      motion.isGliding,
      motion.placement.edge,
      motion.placement.fraction,
      compose.activePrompt,
      compose.measuredComposerHeight,
      interaction.showsBriefError,
      screenWidth,
      screenHeight,
    ],
  );

  useLayoutEffect(() => {
    motion.syncDockedFrame(layout);
  }, [
    layout,
    motion.placement.edge,
    motion.placement.fraction,
    motion.placement.screenID,
    motion.isOrb,
    motion.isGliding,
    motion.isTuckAnimating,
    motion.syncDockedFrame,
  ]);

  const springSpec = selectIslandSpring({
    reduceMotion,
    isComposing: compose.isComposing,
    isHovered: interaction.isHovered,
    lastWasClose: interaction.lastWasClose,
    bubblesExiting: compose.bubblesExiting,
  });

  const bubbleItems = useMemo(
    () => buildDropBubbleItems(state.chat, state.nudge),
    [state.chat, state.nudge],
  );
  const isNudgeOnly = !compose.isComposing && !compose.bubblesExiting;
  const showsBubbleStack =
    !motion.isOrb && !motion.isGliding
      ? compose.isComposing || compose.bubblesExiting
        ? state.projectPickerOpen ||
          compose.activePrompt !== null ||
          bubbleItems.length > 0 ||
          state.chatReplying
        : layout.canvasMode === "nudge" &&
          state.nudge.trim().length > 0 &&
          !interaction.isHovered
      : false;

  const suspendHits = motion.isDragging && motion.overlayMode === "monitor";
  const hiddenByTuck = motion.tuckHidden && !motion.isTuckAnimating;
  const reportHitRects = useHitRects(stageRef, hiddenByTuck, suspendHits);
  const animatedSize = useSpringSize(
    layout.dropWidth,
    layout.dropHeight,
    springSpec,
    reduceMotion || motion.isOrb || motion.isGliding || motion.isTuckAnimating,
    reportHitRects,
  );

  useEffect(() => {
    reportHitRects();
  }, [
    layout.canvasMode,
    layout.edge,
    layout.dropWidth,
    layout.dropHeight,
    hiddenByTuck,
    showsBubbleStack,
    state.projectPickerOpen,
    compose.bubblesVisible,
    compose.bubblesExiting,
    interaction.shakeX,
    motion.isOrb,
    motion.isFlying,
    motion.orbCenter.x,
    motion.orbCenter.y,
    reportHitRects,
  ]);

  const handleFacePress = () => {
    if (motion.consumeSuppressedClick()) return;
    if (layout.activeNotificationPrompt && !compose.isComposing) {
      compose.openCompose({
        focus: true,
        forPrompt: true,
        promptId: layout.activeNotificationPrompt.id,
      });
    }
    emitOutbound({ event: "island-pressed", payload: {} });
  };

  const handleHoverAction = (action: DropAction) => {
    interaction.clearActionFocus();
    if (action === "chat") {
      if (state.nudge.trim().length > 0) app.dismissNudge();
      interaction.closeHoverImmediate();
      compose.openCompose({ focus: true, forPrompt: false });
    }
    emitOutbound({ event: "island-action", payload: { action } });
  };

  const handleToggleChatKind = (kind: DropChatKind) => {
    app.setDropChatKind(state.dropChatKind === kind ? null : kind);
  };

  const awake =
    interaction.isPointerOver ||
    interaction.isHovered ||
    compose.isComposing ||
    motion.isOrb ||
    motion.isGliding;
  const faceInputs = useMemo(
    () =>
      buildIslandFaceInputs(state, awake, {
        dragging: motion.isDragging,
        travel: motion.tuckGaze ?? motion.travelGaze,
        cheer: motion.throwCheer,
      }),
    [state, awake, motion.isDragging, motion.tuckGaze, motion.travelGaze, motion.throwCheer],
  );

  const drawWidth = motion.tuckRender ? motion.tuckRender.dropWidth : animatedSize.width;
  const drawHeight = motion.tuckRender ? motion.tuckRender.dropHeight : animatedSize.height;

  const tooltipPos = computeHoverTooltipPosition(
    interaction.visibleTooltipAction,
    layout,
    { width: drawWidth, height: drawHeight },
  );
  const { fillPath } = buildDockedDropPaths(
    drawWidth,
    drawHeight,
    layout.earRadius,
    layout.outerCornerRadius,
    layout.edge,
  );

  const dropTransformParts: string[] = [];
  if (motion.tuckRender) {
    dropTransformParts.push(
      `translate3d(${motion.tuckRender.offsetX}px, ${motion.tuckRender.offsetY}px, 0)`,
      `scale(${motion.tuckRender.scaleX}, ${motion.tuckRender.scaleY})`,
    );
  } else if (motion.isOrb) {
    dropTransformParts.push(
      `scale(${motion.orbScale.scaleX}, ${motion.orbScale.scaleY})`,
    );
  }
  const dropTransform = dropTransformParts.length > 0 ? dropTransformParts.join(" ") : undefined;
  const dropOrigin = motion.tuckRender ? motion.tuckRender.transformOrigin : "center center";

  const dropElement = (
    <div
      data-hit-rect="true"
      className={motion.isOrb ? "island-drop island-drop--orb" : "island-drop"}
      style={{
        width: drawWidth,
        height: drawHeight,
        transform: dropTransform,
        transformOrigin: dropOrigin,
        filter: motion.isOrb
          ? "drop-shadow(0 3px 7px rgba(0, 0, 0, 0.45))"
          : compose.isComposing
            ? "drop-shadow(0 4px 12px rgba(0, 0, 0, 0.42))"
            : undefined,
      }}
      onPointerDown={motion.handleDropPointerDown}
      onPointerEnter={motion.isOrb ? undefined : interaction.handlePointerEnter}
      onPointerLeave={motion.isOrb ? undefined : interaction.handlePointerLeave}
    >
      <DropShape
        width={drawWidth}
        height={drawHeight}
        earRadius={layout.earRadius}
        outerCornerRadius={layout.outerCornerRadius}
        edge={layout.edge}
        isOrb={motion.isOrb}
        throwCheer={motion.throwCheer}
        accentColor={layout.accentColor}
        isError={state.phase === "error"}
        isComposing={compose.isComposing}
      />
      <div
        className="island-drop-content"
        style={{ clipPath: motion.isOrb ? "circle(50% at 50% 50%)" : `path("${fillPath}")` }}
      >
        <IslandDropContent
          state={state}
          layout={layout}
          compose={compose}
          interaction={interaction}
          faceInputs={faceInputs}
          reduceMotion={reduceMotion}
          tuckRender={motion.tuckRender}
          onFacePress={handleFacePress}
          onHoverAction={handleHoverAction}
          onSendChat={app.sendFromDrop}
          onToggleChatKind={handleToggleChatKind}
          onNewChat={app.newChat}
          onOpenChatWindow={app.openChatWindow}
        />
      </div>
      {!motion.isOrb &&
      !compose.isComposing &&
      interaction.isHovered &&
      interaction.visibleTooltipAction ? (
        <div
          className={`island-tooltip-anchor island-tooltip-anchor--${tooltipPos.align}`}
          style={{ left: tooltipPos.left, top: tooltipPos.top }}
        >
          <DropTooltipBadge text={labelForAction(interaction.visibleTooltipAction)} />
        </div>
      ) : null}
    </div>
  );

  const overlayElement = showsBubbleStack ? (
    <IslandOverlayStack
      state={state}
      layout={layout}
      compose={compose}
      isNudgeOnly={isNudgeOnly}
      bubbleItems={bubbleItems}
      reduceMotion={reduceMotion}
      onPickProject={app.pickProject}
      onCreateProject={app.createProject}
      onDismissNudge={app.dismissNudge}
      onLayoutChange={reportHitRects}
    />
  ) : null;

  const dockedRect = !app.isTauri
    ? computeDockedFrame(layout, motion.placement, motion.activeDisplay)
    : null;

  const anchorVerticalClass = layout.isVerticalEdge
    ? compose.isComposing
      ? layout.stackUp
        ? "island-stage--anchor-bottom"
        : "island-stage--anchor-top"
      : interaction.isHovered
        ? layout.hoverGrowsUp
          ? "island-stage--anchor-bottom"
          : "island-stage--anchor-top"
        : "island-stage--anchor-center"
    : "island-stage--anchor-top";

  const stageClasses = [
    "island-stage",
    `island-stage--${layout.edge}`,
    anchorVerticalClass,
    hiddenByTuck ? "island-stage--tucked" : "",
    motion.isOrb ? "island-stage--orb" : "",
  ]
    .filter(Boolean)
    .join(" ");

  const isFreeCanvasOrb = motion.isOrb && (!app.isTauri || motion.overlayMode === "monitor");

  return (
    <main ref={stageRef} className={stageClasses} aria-label="Friday">
      {compose.isComposing && !app.forcedCompose ? (
        <div
          className="drop-compose-backdrop"
          onClick={() => compose.closeCompose(true)}
          aria-hidden="true"
        />
      ) : null}

      {motion.inlineHoop ? (
        <div
          className="island-inline-hoop"
          style={{
            left: motion.inlineHoop.panel.x,
            top: motion.inlineHoop.panel.y,
            width: motion.inlineHoop.panel.width,
            height: motion.inlineHoop.panel.height,
          }}
        >
          <HoopCanvas state={motion.inlineHoop} />
        </div>
      ) : null}

      {isFreeCanvasOrb ? (
        <div
          className="island-orb-panel"
          style={{
            width: DRAG_PANEL_SIZE,
            height: DRAG_PANEL_SIZE,
            transform: `translate3d(${Math.round(motion.orbCenter.x - motion.windowOrigin.x - DRAG_PANEL_SIZE * 0.5)}px, ${Math.round(motion.orbCenter.y - motion.windowOrigin.y - DRAG_PANEL_SIZE * 0.5)}px, 0)`,
          }}
        >
          {dropElement}
        </div>
      ) : dockedRect && !motion.isOrb ? (
        <div
          className={`island-demo-docked island-stage--${layout.edge} ${anchorVerticalClass}`}
          style={{
            left: dockedRect.x,
            top: dockedRect.y,
            width: dockedRect.width,
            height: dockedRect.height,
          }}
        >
          <div
            className={`island-motion-frame island-motion-frame--${layout.edge}`}
            style={{
              transform:
                interaction.shakeX !== 0
                  ? `translate3d(${interaction.shakeX}px, 0, 0)`
                  : undefined,
            }}
          >
            {layout.stackUp && compose.isComposing ? overlayElement : null}
            {dropElement}
            {!(layout.stackUp && compose.isComposing) ? overlayElement : null}
          </div>
        </div>
      ) : (
        <div
          className={`island-motion-frame island-motion-frame--${layout.edge}`}
          style={{
            transform:
              interaction.shakeX !== 0
                ? `translate3d(${interaction.shakeX}px, 0, 0)`
                : undefined,
          }}
        >
          {layout.stackUp && compose.isComposing ? overlayElement : null}
          {dropElement}
          {!(layout.stackUp && compose.isComposing) ? overlayElement : null}
        </div>
      )}

      <span className="sr-only" role="status" aria-live="polite">
        {deriveLiveStatusText(state)}
      </span>
    </main>
  );
}
