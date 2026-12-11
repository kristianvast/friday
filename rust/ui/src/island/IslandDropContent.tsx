import { DropComposerBar } from "../drop/DropComposerBar";
import type { DropComposeController } from "../drop/useDropCompose";
import { FridayFace } from "../face/FridayFace";
import type { FaceInputs } from "../face/faceTypes";
import type { TuckRender } from "../physics/islandTuck";
import type { AppState, DropAction, DropChatKind } from "../state/appState";
import { ISLAND_MOTION } from "../theme/tokens";
import { IslandCompactContent } from "./IslandCompactContent";
import { IslandHoverContent } from "./IslandHoverContent";
import type { IslandSurfaceLayout } from "./layout";
import type { IslandInteraction } from "./useIslandInteraction";

export interface IslandDropContentProps {
  readonly state: AppState;
  readonly layout: IslandSurfaceLayout;
  readonly compose: DropComposeController;
  readonly interaction: IslandInteraction;
  readonly faceInputs: FaceInputs;
  readonly reduceMotion: boolean;
  readonly tuckRender?: TuckRender | null;
  readonly onFacePress: () => void;
  readonly onHoverAction: (action: DropAction) => void;
  readonly onSendChat: (text: string) => void;
  readonly onToggleChatKind: (kind: DropChatKind) => void;
  readonly onNewChat: () => void;
  readonly onOpenChatWindow: () => void;
}

export function IslandDropContent({
  state,
  layout,
  compose,
  interaction,
  faceInputs,
  reduceMotion,
  tuckRender = null,
  onFacePress,
  onHoverAction,
  onSendChat,
  onToggleChatKind,
  onNewChat,
  onOpenChatWindow,
}: IslandDropContentProps) {
  if (layout.isOrb) {
    return (
      <div className="island-orb-face">
        <FridayFace
          inputs={faceInputs}
          width={34}
          height={34}
          avatar={state.face.avatar}
          color={state.face.color}
          mood={state.face.mood}
          reduceMotion={reduceMotion}
        />
      </div>
    );
  }

  if (compose.isComposing) {
    return (
      <div
        className="drop-compose-reveal"
        style={{
          paddingInline: layout.isVerticalEdge ? 0 : layout.earRadius,
          paddingBlock: layout.isVerticalEdge ? layout.earRadius : 0,
          opacity: compose.composeContentShown ? 1 : 0,
          filter:
            reduceMotion || compose.composeContentShown ? "blur(0px)" : "blur(6px)",
          transitionDuration: reduceMotion
            ? "140ms"
            : compose.composeContentShown
              ? `${ISLAND_MOTION.contentFadeInMs}ms`
              : `${ISLAND_MOTION.contentExitMs}ms`,
        }}
      >
        <DropComposerBar
          state={state}
          activePrompt={compose.activePrompt}
          composeDraft={compose.composeDraft}
          promptDraft={compose.promptDraft}
          faceInputs={faceInputs}
          reduceMotion={reduceMotion}
          shouldFocusInput={compose.shouldFocusInput}
          focusTick={compose.focusTick}
          onChangeDraft={compose.setComposeDraft}
          onChangePromptText={compose.changePromptText}
          onChangePromptReplyMode={compose.changePromptReplyMode}
          onSendChat={onSendChat}
          onPickFirstOrCreateProject={compose.pickFirstOrCreateProject}
          onCloseProjectPicker={compose.closeProjectPicker}
          onToggleProjectPicker={compose.toggleProjectPicker}
          onToggleChatKind={onToggleChatKind}
          onNewChat={onNewChat}
          onOpenChatWindow={() => {
            compose.closeCompose(false);
            onOpenChatWindow();
          }}
          onCloseCompose={() => compose.closeCompose(true)}
          onPromptStepBack={compose.stepPromptBack}
          onPromptStepNext={compose.stepPromptNext}
          onPromptSubmit={compose.submitActivePrompt}
          onMeasuredHeight={compose.setMeasuredComposerHeight}
        />
      </div>
    );
  }

  if (interaction.isHovered) {
    return (
      <IslandHoverContent
        state={state}
        layout={layout}
        faceInputs={faceInputs}
        hoverIconsShown={interaction.hoverIconsShown}
        hoveredAction={interaction.hoveredAction}
        reduceMotion={reduceMotion}
        onFacePress={onFacePress}
        onActionHover={interaction.handleActionHover}
        onActionPress={onHoverAction}
      />
    );
  }

  return (
    <IslandCompactContent
      state={state}
      layout={layout}
      faceInputs={faceInputs}
      isPointerOver={interaction.isPointerOver}
      reduceMotion={reduceMotion}
      tuckRender={tuckRender}
      onPress={onFacePress}
    />
  );
}
