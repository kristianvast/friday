import { listen } from "@tauri-apps/api/event";
import { useCallback, useEffect, useRef, useState } from "react";
import { errorShakeOffset } from "../physics/spring";
import type { AppState, DropAction } from "../state/appState";
import { isTauriRuntime } from "../state/outbound";
import { ISLAND_MOTION } from "../theme/tokens";

export interface InteractionConfig {
  readonly state: AppState;
  readonly forcedHover: boolean;
  readonly forcedHoverAction: DropAction | null;
  readonly forceBriefError: boolean;
  readonly isComposing: boolean;
  readonly reduceMotion: boolean;
}

export interface IslandInteraction {
  readonly isPointerOver: boolean;
  readonly isHovered: boolean;
  readonly hoverIconsShown: boolean;
  readonly hoveredAction: DropAction | null;
  readonly visibleTooltipAction: DropAction | null;
  readonly showsBriefError: boolean;
  readonly lastWasClose: boolean;
  readonly shakeX: number;
  readonly handlePointerEnter: () => void;
  readonly handlePointerLeave: () => void;
  readonly handleActionHover: (action: DropAction | null) => void;
  readonly clearActionFocus: () => void;
  readonly closeHoverImmediate: () => void;
}

export function useIslandInteraction({
  state,
  forcedHover,
  forcedHoverAction,
  forceBriefError,
  isComposing,
  reduceMotion,
}: InteractionConfig): IslandInteraction {
  const [isPointerOver, setIsPointerOver] = useState(forcedHover);
  const [isHovered, setIsHovered] = useState(forcedHover);
  const [hoverIconsShown, setHoverIconsShown] = useState(forcedHover);
  const [hoveredAction, setHoveredAction] = useState<DropAction | null>(
    forcedHoverAction,
  );
  const [visibleTooltipAction, setVisibleTooltipAction] =
    useState<DropAction | null>(forcedHoverAction);
  const [showsBriefError, setShowsBriefError] = useState(forceBriefError);
  const [lastWasClose, setLastWasClose] = useState(false);
  const [shakeX, setShakeX] = useState(0);

  const hoverOpenTimer = useRef<number | null>(null);
  const hoverCloseTimer = useRef<number | null>(null);
  const tooltipTimer = useRef<number | null>(null);

  const clearHoverTimers = useCallback(() => {
    if (hoverOpenTimer.current !== null) {
      window.clearTimeout(hoverOpenTimer.current);
      hoverOpenTimer.current = null;
    }
    if (hoverCloseTimer.current !== null) {
      window.clearTimeout(hoverCloseTimer.current);
      hoverCloseTimer.current = null;
    }
  }, []);

  const closeHoverImmediate = useCallback(() => {
    clearHoverTimers();
    if (tooltipTimer.current !== null) {
      window.clearTimeout(tooltipTimer.current);
      tooltipTimer.current = null;
    }
    setHoveredAction(null);
    setVisibleTooltipAction(null);
    setHoverIconsShown(false);
    setIsHovered(false);
  }, [clearHoverTimers]);

  useEffect(() => {
    if (isComposing) {
      closeHoverImmediate();
    }
  }, [isComposing, closeHoverImmediate]);

  useEffect(() => {
    if (forceBriefError) {
      setShowsBriefError(true);
      return;
    }
    if (state.phase === "error" && state.errorText.trim().length > 0) {
      setShowsBriefError(true);
      const id = window.setTimeout(() => {
        setShowsBriefError(false);
      }, ISLAND_MOTION.errorPeekDurationMs);
      return () => window.clearTimeout(id);
    }
    setShowsBriefError(false);
    return undefined;
  }, [state.phase, state.errorText, forceBriefError]);

  useEffect(() => {
    if (state.phase !== "error" || reduceMotion) {
      setShakeX(0);
      return;
    }
    let rafId = 0;
    const startMs = performance.now();
    const tick = (nowMs: number) => {
      const p = Math.min(1, (nowMs - startMs) / ISLAND_MOTION.errorShakeDurationMs);
      setShakeX(
        p >= 1
          ? 0
          : errorShakeOffset(
              p,
              ISLAND_MOTION.errorShakeAmplitudePx,
              ISLAND_MOTION.errorShakeCycles,
            ),
      );
      if (p < 1) rafId = window.requestAnimationFrame(tick);
    };
    rafId = window.requestAnimationFrame(tick);
    return () => {
      window.cancelAnimationFrame(rafId);
      setShakeX(0);
    };
  }, [state.phase, state.errorText, reduceMotion]);

  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape" && isHovered && !forcedHover && !isComposing) {
        clearHoverTimers();
        setLastWasClose(true);
        setHoveredAction(null);
        setVisibleTooltipAction(null);
        setHoverIconsShown(false);
        setIsHovered(false);
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [isHovered, forcedHover, isComposing, clearHoverTimers]);

  useEffect(() => {
    return () => {
      clearHoverTimers();
      if (tooltipTimer.current !== null) window.clearTimeout(tooltipTimer.current);
    };
  }, [clearHoverTimers]);

  const handlePointerEnter = () => {
    setIsPointerOver(true);
    if (forcedHover || isComposing) return;
    if (hoverCloseTimer.current !== null) {
      window.clearTimeout(hoverCloseTimer.current);
      hoverCloseTimer.current = null;
    }
    if (!isHovered && hoverOpenTimer.current === null) {
      hoverOpenTimer.current = window.setTimeout(() => {
        hoverOpenTimer.current = null;
        setLastWasClose(false);
        setIsHovered(true);
        window.requestAnimationFrame(() => setHoverIconsShown(true));
      }, ISLAND_MOTION.hoverOpenDelayMs);
    }
  };

  const handlePointerLeave = () => {
    setIsPointerOver(false);
    if (forcedHover || isComposing) return;
    if (hoverOpenTimer.current !== null) {
      window.clearTimeout(hoverOpenTimer.current);
      hoverOpenTimer.current = null;
    }
    if (isHovered && hoverCloseTimer.current === null) {
      hoverCloseTimer.current = window.setTimeout(() => {
        hoverCloseTimer.current = null;
        setLastWasClose(true);
        setHoveredAction(null);
        setVisibleTooltipAction(null);
        setHoverIconsShown(false);
        setIsHovered(false);
      }, ISLAND_MOTION.hoverCloseDelayMs);
    }
  };

  const handleActionHover = (action: DropAction | null) => {
    if (forcedHover) return;
    if (tooltipTimer.current !== null) {
      window.clearTimeout(tooltipTimer.current);
      tooltipTimer.current = null;
    }
    setHoveredAction(action);
    if (!action) {
      setVisibleTooltipAction(null);
      return;
    }
    if (visibleTooltipAction !== null) {
      setVisibleTooltipAction(action);
    } else {
      tooltipTimer.current = window.setTimeout(() => {
        tooltipTimer.current = null;
        setVisibleTooltipAction(action);
      }, ISLAND_MOTION.tooltipDelayMs);
    }
  };

  const clearActionFocus = () => {
    setHoveredAction(null);
    setVisibleTooltipAction(null);
  };

  const pointerHandlers = useRef({ enter: handlePointerEnter, leave: handlePointerLeave });
  pointerHandlers.current = { enter: handlePointerEnter, leave: handlePointerLeave };
  useEffect(() => {
    if (!isTauriRuntime()) return;
    const unlisten = listen<boolean>("island-pointer", (event) => {
      if (event.payload) pointerHandlers.current.enter();
      else pointerHandlers.current.leave();
    });
    return () => {
      void unlisten.then((fn) => fn());
    };
  }, []);

  return {
    isPointerOver,
    isHovered,
    hoverIconsShown,
    hoveredAction,
    visibleTooltipAction,
    showsBriefError,
    lastWasClose,
    shakeX,
    handlePointerEnter,
    handlePointerLeave,
    handleActionHover,
    clearActionFocus,
    closeHoverImmediate,
  };
}
