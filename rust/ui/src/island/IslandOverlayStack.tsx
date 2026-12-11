import { DropBubbleStack } from "../drop/DropBubbleStack";
import { DropProjectPicker } from "../drop/DropProjectPicker";
import type { DropBubbleItem } from "../drop/dropSizing";
import type { DropComposeController } from "../drop/useDropCompose";
import type { AppState } from "../state/appState";
import type { IslandSurfaceLayout } from "./layout";

export interface IslandOverlayStackProps {
  readonly state: AppState;
  readonly layout: IslandSurfaceLayout;
  readonly compose: DropComposeController;
  readonly isNudgeOnly: boolean;
  readonly bubbleItems: readonly DropBubbleItem[];
  readonly reduceMotion: boolean;
  readonly onPickProject: (path: string) => void;
  readonly onCreateProject: (name: string) => void;
  readonly onDismissNudge: () => void;
  readonly onLayoutChange: () => void;
}

export function IslandOverlayStack({
  state,
  layout,
  compose,
  isNudgeOnly,
  bubbleItems,
  reduceMotion,
  onPickProject,
  onCreateProject,
  onDismissNudge,
  onLayoutChange,
}: IslandOverlayStackProps) {
  const alignClass = layout.isVerticalEdge
    ? layout.edge === "right"
      ? "drop-stack-align--right"
      : "drop-stack-align--left"
    : "";

  if (state.projectPickerOpen && compose.isComposing) {
    return (
      <div className={alignClass}>
        <DropProjectPicker
          projects={state.projects}
          selectedPath={state.dropProjectPath}
          query={compose.composeDraft}
          columnWidth={layout.bubbleColumnWidth}
          maxHeight={layout.bubbleMaxHeight}
          glass={state.glass}
          appearance={state.appearance}
          onPick={(path) => {
            compose.setComposeDraft("");
            onPickProject(path);
          }}
          onCreate={(name) => {
            compose.setComposeDraft("");
            onCreateProject(name);
          }}
          onLayoutChange={onLayoutChange}
        />
      </div>
    );
  }

  const stackRows: readonly DropBubbleItem[] = isNudgeOnly
    ? [
        {
          id: "proactive-nudge",
          fromUser: false,
          text: state.nudge.trim(),
          isNudge: true,
        },
      ]
    : bubbleItems;

  return (
    <div className={alignClass}>
      <DropBubbleStack
        items={stackRows}
        prompt={isNudgeOnly ? null : compose.activePrompt}
        promptCount={compose.promptCount}
        promptIndex={compose.activePromptIndex}
        promptDraft={compose.promptDraft}
        isReplying={
          !isNudgeOnly &&
          compose.activePrompt === null &&
          state.chatReplying &&
          !state.chatStreaming
        }
        streaming={!isNudgeOnly && state.chatStreaming}
        actionText={state.chatAction}
        isNudgeOnly={isNudgeOnly}
        stackUp={layout.stackUp}
        visible={isNudgeOnly ? true : compose.bubblesVisible}
        exiting={isNudgeOnly ? false : compose.bubblesExiting}
        columnWidth={layout.bubbleColumnWidth}
        maxHeight={layout.bubbleMaxHeight}
        glass={state.glass}
        appearance={state.appearance}
        reduceMotion={reduceMotion}
        canLeavePromptUnread={state.canLeavePromptUnread}
        onTapNudge={() => {
          if (!compose.isComposing) {
            compose.openCompose({ focus: true, forPrompt: false });
          }
        }}
        onDismissNudge={onDismissNudge}
        onSelectPromptIndex={compose.selectPromptIndex}
        onSelectPromptStep={compose.selectPromptStep}
        onTogglePromptOption={compose.togglePromptOptionAt}
        onHighlightPromptOption={compose.highlightPromptOption}
        onDismissPrompt={compose.dismissPromptById}
        onDismissAllPrompts={compose.dismissAllPrompts}
        onLeavePromptUnread={
          state.canLeavePromptUnread ? compose.leavePromptUnreadById : undefined
        }
        onPromptFocus={compose.focusPromptInput}
        onLayoutChange={onLayoutChange}
      />
    </div>
  );
}
