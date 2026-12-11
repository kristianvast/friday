import { useEffect, useLayoutEffect, useRef, useState } from "react";
import type {
  Appearance,
  GlassPreferences,
  IslandPromptItem,
  PromptQuestion,
} from "../state/appState";
import { DropBubbleRow } from "./DropBubbleRow";
import type { DropBubbleItem } from "./dropSizing";
import { DropPendingReplyPill } from "./DropPendingReplyPill";
import { DropPromptBubbleRow } from "./DropPromptBubbleRow";
import type { PromptDraftState } from "./promptState";

export interface DropBubbleStackProps {
  readonly items: readonly DropBubbleItem[];
  readonly prompt: IslandPromptItem | null;
  readonly promptCount: number;
  readonly promptIndex: number;
  readonly promptDraft: PromptDraftState;
  readonly isReplying: boolean;
  readonly streaming?: boolean;
  readonly actionText: string;
  readonly isNudgeOnly: boolean;
  readonly stackUp?: boolean;
  readonly visible: boolean;
  readonly exiting: boolean;
  readonly columnWidth: number;
  readonly maxHeight: number;
  readonly glass: GlassPreferences;
  readonly appearance: Appearance;
  readonly reduceMotion: boolean;
  readonly canLeavePromptUnread: boolean;
  readonly onTapNudge?: () => void;
  readonly onDismissNudge?: () => void;
  readonly onSelectPromptIndex: (index: number) => void;
  readonly onSelectPromptStep: (step: number) => void;
  readonly onTogglePromptOption: (
    question: PromptQuestion,
    label: string,
    index: number,
  ) => void;
  readonly onHighlightPromptOption: (index: number) => void;
  readonly onDismissPrompt: (id: string) => void;
  readonly onDismissAllPrompts: () => void;
  readonly onLeavePromptUnread?: (id: string) => void;
  readonly onPromptFocus: () => void;
  readonly onLayoutChange: () => void;
}

export function DropBubbleStack({
  items,
  prompt,
  promptCount,
  promptIndex,
  promptDraft,
  isReplying,
  streaming = false,
  actionText,
  isNudgeOnly,
  stackUp = false,
  visible,
  exiting,
  columnWidth,
  maxHeight,
  glass,
  appearance,
  reduceMotion,
  canLeavePromptUnread,
  onTapNudge,
  onDismissNudge,
  onSelectPromptIndex,
  onSelectPromptStep,
  onTogglePromptOption,
  onHighlightPromptOption,
  onDismissPrompt,
  onDismissAllPrompts,
  onLeavePromptUnread,
  onPromptFocus,
  onLayoutChange,
}: DropBubbleStackProps) {
  const scrollRef = useRef<HTMLDivElement | null>(null);
  const innerRef = useRef<HTMLDivElement | null>(null);
  const [overflows, setOverflows] = useState(false);

  const bubbleWidth = prompt ? columnWidth : Math.round(columnWidth * 0.88);
  const lastText = items[items.length - 1]?.text ?? "";

  useLayoutEffect(() => {
    const inner = innerRef.current;
    if (!inner) return;
    const h = Math.ceil(inner.scrollHeight);
    setOverflows(h > maxHeight + 1);
    onLayoutChange();
  }, [items.length, lastText, isReplying, prompt, promptDraft.stepIndex, maxHeight, onLayoutChange]);

  useEffect(() => {
    const inner = innerRef.current;
    if (!inner) return;
    const observer = new ResizeObserver(() => {
      const h = Math.ceil(inner.scrollHeight);
      setOverflows(h > maxHeight + 1);
      onLayoutChange();
    });
    observer.observe(inner);
    return () => observer.disconnect();
  }, [maxHeight, onLayoutChange]);

  useEffect(() => {
    if (prompt !== null) return;
    const scroll = scrollRef.current;
    if (!scroll) return;
    scroll.scrollTop = scroll.scrollHeight;
  }, [prompt, items.length, lastText, isReplying]);

  useEffect(() => {
    if (!promptDraft.keyboardNavigating || !prompt) return;
    const q = prompt.questions[promptDraft.stepIndex];
    if (!q) return;
    const el = document.getElementById(
      `opt-${q.id}-${promptDraft.highlightedOption}`,
    );
    el?.scrollIntoView({ block: "nearest", behavior: reduceMotion ? "auto" : "smooth" });
  }, [promptDraft.keyboardNavigating, promptDraft.highlightedOption, promptDraft.stepIndex, prompt, reduceMotion]);

  return (
    <div
      className={
        isNudgeOnly
          ? "drop-stack-outer drop-stack-outer--nudge"
          : stackUp
            ? "drop-stack-outer drop-stack-outer--compose drop-stack-outer--up"
            : "drop-stack-outer drop-stack-outer--compose"
      }
      style={{ width: columnWidth + 36 }}
    >
      <div
        ref={scrollRef}
        data-hit-rect={overflows ? "true" : undefined}
        className={
          overflows
            ? "drop-bubble-scroll drop-bubble-scroll--overflow"
            : isNudgeOnly
              ? "drop-bubble-scroll drop-bubble-scroll--nudge-centered"
              : "drop-bubble-scroll"
        }
        style={{
          maxHeight,
          minHeight: isNudgeOnly ? maxHeight : undefined,
        }}
        onScroll={onLayoutChange}
      >
        <div ref={innerRef} className="drop-bubble-list">
          {prompt ? (
            <DropPromptBubbleRow
              item={prompt}
              totalCount={promptCount}
              currentIndex={promptIndex}
              draft={promptDraft}
              maxBubbleWidth={bubbleWidth}
              visible={visible}
              exiting={exiting}
              glass={glass}
              appearance={appearance}
              reduceMotion={reduceMotion}
              canLeaveUnread={canLeavePromptUnread}
              onSelectIndex={onSelectPromptIndex}
              onSelectStep={onSelectPromptStep}
              onToggleOption={onTogglePromptOption}
              onHighlightOption={onHighlightPromptOption}
              onDismiss={() => onDismissPrompt(prompt.id)}
              onDismissAll={onDismissAllPrompts}
              onLeaveUnread={
                onLeavePromptUnread
                  ? () => onLeavePromptUnread(prompt.id)
                  : undefined
              }
              onFocus={onPromptFocus}
              onLayoutChange={onLayoutChange}
            />
          ) : (
            <>
              {items.map((item, index) => (
                <DropBubbleRow
                  key={item.id}
                  item={item}
                  streaming={streaming && index === items.length - 1}
                  maxBubbleWidth={bubbleWidth}
                  staggerIndex={index}
                  visible={visible}
                  exiting={exiting}
                  glass={glass}
                  appearance={appearance}
                  reduceMotion={reduceMotion}
                  onTapNudge={onTapNudge}
                  onDismissNudge={onDismissNudge}
                  onLayoutChange={onLayoutChange}
                />
              ))}

              {isReplying ? (
                <DropPendingReplyPill
                  actionText={actionText}
                  maxWidth={bubbleWidth}
                  staggerIndex={items.length}
                  visible={visible}
                  exiting={exiting}
                  glass={glass}
                  appearance={appearance}
                  reduceMotion={reduceMotion}
                  onLayoutChange={onLayoutChange}
                />
              ) : null}
            </>
          )}
        </div>
      </div>
    </div>
  );
}
