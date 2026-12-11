import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type PointerEvent as ReactPointerEvent,
} from "react";
import type { HoopWireState } from "../hoop/HoopCanvas";
import { DragTracker } from "../physics/dragTracker";
import {
  Ball,
  BALL_RADIUS,
  clamp,
  containing,
  DRAG_PANEL_SIZE,
  edgePath,
  latch,
  makeHoop,
  nearestEdgeOnFrame,
  normalizePlacement,
  THROW_MIN_SPEED,
  type Display,
  type Edge,
  type HoopGeometry,
  type Placement,
  type Point,
  type Rect,
} from "../physics/islandBall";
import {
  computeTuckRender,
  IslandTuckPhysics,
  tuckGazeVector,
  type TuckRender,
} from "../physics/islandTuck";
import type { AppState } from "../state/appState";
import { isTauriRuntime } from "../state/outbound";
import { computeDockedFrame, computeOrbScale, type IslandSurfaceLayout } from "./layout";

interface IslandEnvResponse {
  readonly placement: Placement;
  readonly displays: readonly Display[];
  readonly reduceMotion: boolean;
  readonly overlayMode: "window" | "monitor";
}

export interface IslandMotionDemoOptions {
  readonly edge?: Edge;
  readonly fraction?: number;
  readonly forceOrb?: boolean;
  readonly forceCheer?: boolean;
  readonly forceSquash?: number;
  readonly forceHoop?: boolean;
}

export interface IslandMotionController {
  readonly placement: Placement;
  readonly activeDisplay: Display;
  readonly displays: readonly Display[];
  readonly overlayMode: "window" | "monitor";
  readonly reduceMotion: boolean;
  readonly isDragging: boolean;
  readonly isFlying: boolean;
  readonly isOrb: boolean;
  readonly isGliding: boolean;
  readonly orbCenter: Point;
  readonly orbScale: { readonly scaleX: number; readonly scaleY: number };
  readonly travelGaze: Point | null;
  readonly throwCheer: boolean;
  readonly isTuckAnimating: boolean;
  readonly tuckHidden: boolean;
  readonly tuckRender: TuckRender | null;
  readonly tuckGaze: Point | null;
  readonly inlineHoop: HoopWireState | null;
  readonly windowOrigin: Point;
  readonly handleDropPointerDown: (e: ReactPointerEvent<HTMLElement>) => void;
  readonly consumeSuppressedClick: () => boolean;
  readonly syncDockedFrame: (layout: IslandSurfaceLayout) => void;
}

const DRAG_THRESHOLD_PX = 5;

function fallbackDisplay(): Display {
  const w = typeof window !== "undefined" && window.innerWidth > 0 ? window.innerWidth : 1440;
  const h = typeof window !== "undefined" && window.innerHeight > 0 ? window.innerHeight : 900;
  return {
    id: "primary",
    frame: { x: 0, y: 0, width: w, height: h },
    work: { x: 0, y: 0, width: w, height: Math.max(200, h - 48) },
    scale: 1,
    primary: true,
  };
}

function toHoopWire(
  hoop: HoopGeometry,
  visible: boolean,
  streak: number,
  swishTick: number,
  missTick: number,
  reduceMotion: boolean,
): HoopWireState {
  return {
    visible,
    edge: hoop.edge,
    panel: hoop.panel,
    board: hoop.board,
    face: hoop.face,
    back: hoop.back,
    front: hoop.front,
    rim: hoop.rim,
    streak,
    swishTick,
    missTick,
    reduceMotion,
  };
}

export function useIslandMotion(options: {
  readonly state: AppState;
  readonly cssReduceMotion: boolean;
  readonly isComposing: boolean;
  readonly isHovered: boolean;
  readonly isPointerOver: boolean;
  readonly onCancelOverlays: () => void;
  readonly demo?: IslandMotionDemoOptions;
}): IslandMotionController {
  const tauri = useMemo(() => isTauriRuntime(), []);
  const [displays, setDisplays] = useState<readonly Display[]>(() => [fallbackDisplay()]);
  const [overlayMode, setOverlayMode] = useState<"window" | "monitor">("monitor");
  const [osReduceMotion, setOsReduceMotion] = useState(false);
  const [placement, setPlacement] = useState<Placement>(() => ({
    edge: options.demo?.edge ?? "top",
    fraction: clamp(options.demo?.fraction ?? 0.5, 0.08, 0.92),
    screenID: "primary",
  }));

  const reduceMotion = options.cssReduceMotion || osReduceMotion;

  const [isDragging, setIsDragging] = useState(Boolean(options.demo?.forceOrb));
  const [isFlying, setIsFlying] = useState(false);
  const [isGliding, setIsGliding] = useState(false);
  const [orbCenter, setOrbCenter] = useState<Point>(() => {
    const d = fallbackDisplay();
    return { x: d.frame.width * 0.5, y: d.frame.height * 0.42 };
  });
  const [flightVelocity, setFlightVelocity] = useState<Point>({ x: 0, y: 0 });
  const [bounceSquash, setBounceSquash] = useState(options.demo?.forceSquash ?? 0);
  const [bounceNormal, setBounceNormal] = useState<Point>({ x: 0, y: -1 });
  const [travelGaze, setTravelGaze] = useState<Point | null>(null);
  const [throwCheer, setThrowCheer] = useState(Boolean(options.demo?.forceCheer));
  const [fullscreenScreens, setFullscreenScreens] = useState<readonly string[]>([]);
  const [tuckValue, setTuckValue] = useState(0);
  const [tuckHiding, setTuckHiding] = useState(false);
  const [isTuckAnimating, setIsTuckAnimating] = useState(false);
  const [tuckHidden, setTuckHidden] = useState(false);
  const [inlineHoop, setInlineHoop] = useState<HoopWireState | null>(() => {
    if (!options.demo?.forceHoop) return null;
    const d = fallbackDisplay();
    return toHoopWire(makeHoop(d, "right"), true, 2, 1, 0, false);
  });

  const trackerRef = useRef(new DragTracker());
  const pendingDragRef = useRef<{
    readonly pointerId: number;
    readonly captureTarget: HTMLElement | null;
    readonly start: Point;
    readonly active: boolean;
  } | null>(null);
  const suppressClickRef = useRef(false);
  const flightRafRef = useRef(0);
  const glideRafRef = useRef(0);
  const tuckRafRef = useRef(0);
  const tuckPhysRef = useRef(new IslandTuckPhysics());
  const cheerTimerRef = useRef<number | null>(null);
  const hoopDismissTimerRef = useRef<number | null>(null);
  const hoopStateRef = useRef<{
    geometry: HoopGeometry | null;
    visible: boolean;
    streak: number;
    swishTick: number;
    missTick: number;
  }>({ geometry: null, visible: false, streak: 0, swishTick: 0, missTick: 0 });
  const lastDockedRectRef = useRef<Rect>({ x: 0, y: 0, width: 720, height: 680 });
  const lastSentFrameKeyRef = useRef("");
  const lastLayoutRef = useRef<IslandSurfaceLayout | null>(null);
  const envLoadedRef = useRef(false);

  const displaysRef = useRef(displays);
  displaysRef.current = displays;
  const placementRef = useRef(placement);
  placementRef.current = placement;
  const overlayModeRef = useRef(overlayMode);
  overlayModeRef.current = overlayMode;
  const reduceMotionRef = useRef(reduceMotion);
  reduceMotionRef.current = reduceMotion;
  const isDraggingRef = useRef(isDragging);
  isDraggingRef.current = isDragging;
  const isFlyingRef = useRef(isFlying);
  isFlyingRef.current = isFlying;
  const isGlidingRef = useRef(isGliding);
  isGlidingRef.current = isGliding;
  const isComposingRef = useRef(options.isComposing);
  isComposingRef.current = options.isComposing;
  const isHoveredRef = useRef(options.isHovered);
  isHoveredRef.current = options.isHovered;
  const stateRef = useRef(options.state);
  stateRef.current = options.state;
  const cancelOverlaysRef = useRef(options.onCancelOverlays);
  cancelOverlaysRef.current = options.onCancelOverlays;

  const activeDisplay = useMemo(
    () =>
      displays.find((d) => d.id === placement.screenID) ??
      displays.find((d) => d.primary) ??
      displays[0] ??
      fallbackDisplay(),
    [displays, placement.screenID],
  );
  const activeDisplayRef = useRef(activeDisplay);
  activeDisplayRef.current = activeDisplay;

  const sendNativeFrame = useCallback(
    (frame: {
      readonly screenID: string;
      readonly edge: Edge | null;
      readonly x: number;
      readonly y: number;
      readonly width: number;
      readonly height: number;
      readonly mode: "docked" | "drag" | "flight" | "tuck";
    }) => {
      if (!tauri) return;
      const key = `${frame.screenID}|${frame.edge ?? "none"}|${Math.round(frame.x)}|${Math.round(frame.y)}|${Math.round(frame.width)}|${Math.round(frame.height)}|${frame.mode}`;
      if (lastSentFrameKeyRef.current === key) return;
      lastSentFrameKeyRef.current = key;
      void invoke("island_set_frame", { frame }).catch(() => {});
    },
    [tauri],
  );

  const persistPlacement = useCallback(
    (next: Placement) => {
      setPlacement(next);
      placementRef.current = next;
      if (tauri) {
        void invoke("island_save_placement", { placement: next }).catch(() => {});
      }
    },
    [tauri],
  );

  const setPointerGrab = useCallback(
    (grabbed: boolean) => {
      if (tauri) {
        void invoke("island_pointer_grab", { grabbed }).catch(() => {});
      }
    },
    [tauri],
  );

  const flashCheer = useCallback((durationSec: number) => {
    if (cheerTimerRef.current !== null) window.clearTimeout(cheerTimerRef.current);
    setThrowCheer(true);
    cheerTimerRef.current = window.setTimeout(() => {
      cheerTimerRef.current = null;
      setThrowCheer(false);
    }, durationSec * 1000);
  }, []);

  const clearHoopTimer = useCallback(() => {
    if (hoopDismissTimerRef.current !== null) {
      window.clearTimeout(hoopDismissTimerRef.current);
      hoopDismissTimerRef.current = null;
    }
  }, []);

  const hideHoop = useCallback(
    (animated: boolean) => {
      clearHoopTimer();
      const hs = hoopStateRef.current;
      if (!hs.geometry) return;
      hs.visible = false;
      hs.streak = 0;
      const wire = toHoopWire(
        hs.geometry,
        false,
        0,
        hs.swishTick,
        hs.missTick,
        reduceMotionRef.current,
      );
      if (tauri) {
        void invoke("island_hoop_command", {
          command: { action: "hide", animated, state: wire },
        }).catch(() => {});
      } else {
        setInlineHoop(wire);
        if (animated && !reduceMotionRef.current) {
          window.setTimeout(() => {
            if (!hoopStateRef.current.visible) setInlineHoop(null);
          }, 360);
        } else {
          setInlineHoop(null);
        }
      }
    },
    [clearHoopTimer, tauri],
  );

  const showHoop = useCallback(
    (screen: Display, side: "left" | "right") => {
      clearHoopTimer();
      const geom = makeHoop(screen, side);
      const hs = hoopStateRef.current;
      const sameScreen = hs.geometry?.screenID === screen.id;
      hs.geometry = geom;
      hs.visible = true;
      if (!sameScreen) hs.streak = 0;
      const wire = toHoopWire(
        geom,
        true,
        hs.streak,
        hs.swishTick,
        hs.missTick,
        reduceMotionRef.current,
      );
      if (tauri) {
        void invoke("island_hoop_command", {
          command: { action: "show", screenID: screen.id, state: wire },
        }).catch(() => {});
      } else {
        setInlineHoop(wire);
      }
    },
    [clearHoopTimer, tauri],
  );

  const scheduleHoopDismiss = useCallback(
    (delaySec: number) => {
      if (!hoopStateRef.current.visible) return;
      clearHoopTimer();
      hoopDismissTimerRef.current = window.setTimeout(() => {
        hoopDismissTimerRef.current = null;
        hideHoop(true);
      }, delaySec * 1000);
    },
    [clearHoopTimer, hideHoop],
  );

  const emitHoopUpdate = useCallback(() => {
    const hs = hoopStateRef.current;
    if (!hs.geometry) return;
    const wire = toHoopWire(
      hs.geometry,
      hs.visible,
      hs.streak,
      hs.swishTick,
      hs.missTick,
      reduceMotionRef.current,
    );
    if (tauri) {
      void invoke("island_hoop_command", {
        command: { action: "update", state: wire },
      }).catch(() => {});
    } else {
      setInlineHoop(wire);
    }
  }, [tauri]);

  const stopFlight = useCallback(() => {
    if (flightRafRef.current) {
      window.cancelAnimationFrame(flightRafRef.current);
      flightRafRef.current = 0;
    }
  }, []);

  const stopGlide = useCallback(() => {
    if (glideRafRef.current) {
      window.cancelAnimationFrame(glideRafRef.current);
      glideRafRef.current = 0;
    }
  }, []);

  const updateOrbFrame = useCallback(
    (center: Point, mode: "drag" | "flight") => {
      const screen = containing(center, displaysRef.current);
      if (overlayModeRef.current === "window") {
        sendNativeFrame({
          screenID: screen.id,
          edge: null,
          x: Math.round(center.x - DRAG_PANEL_SIZE * 0.5),
          y: Math.round(center.y - DRAG_PANEL_SIZE * 0.5),
          width: DRAG_PANEL_SIZE,
          height: DRAG_PANEL_SIZE,
          mode,
        });
      } else {
        sendNativeFrame({
          screenID: screen.id,
          edge: null,
          x: screen.frame.x,
          y: screen.frame.y,
          width: screen.frame.width,
          height: screen.frame.height,
          mode,
        });
      }
    },
    [sendNativeFrame],
  );

  const landOrb = useCallback(
    (nextPlacement: Placement) => {
      stopFlight();
      setIsFlying(false);
      setIsDragging(false);
      setTravelGaze(null);
      setFlightVelocity({ x: 0, y: 0 });
      setBounceSquash(0);
      persistPlacement(nextPlacement);
      lastSentFrameKeyRef.current = "";
    },
    [persistPlacement, stopFlight],
  );

  const startFlight = useCallback(
    (origin: Point, velocity: Point) => {
      stopFlight();
      stopGlide();
      clearHoopTimer();
      cancelOverlaysRef.current();
      setIsDragging(false);
      setIsFlying(true);
      setBounceSquash(0);
      setFlightVelocity(velocity);
      setOrbCenter(origin);
      updateOrbFrame(origin, "flight");

      const ball = new Ball(origin, velocity);
      let lastMs = performance.now();
      let squash = 0;

      const tick = (nowMs: number) => {
        if (!isFlyingRef.current) return;
        const dt = Math.min(Math.max((nowMs - lastMs) / 1000, 1 / 240), 1 / 30);
        lastMs = nowMs;
        if (squash > 0) {
          squash = Math.max(0, squash - dt * 5.2);
          setBounceSquash(squash);
        }

        const activeHoop = hoopStateRef.current.visible ? hoopStateRef.current.geometry : null;
        const res = ball.step(dt, displaysRef.current, activeHoop);

        setFlightVelocity({ x: ball.velocity.x, y: ball.velocity.y });
        const spd = Math.hypot(ball.velocity.x, ball.velocity.y);
        if (spd > 12) {
          const reach = Math.min(1, spd / 900);
          setTravelGaze({
            x: (ball.velocity.x / spd) * reach,
            y: (ball.velocity.y / spd) * reach,
          });
        }

        if (res.impact) {
          setBounceNormal(res.impact.normal);
          squash = Math.min(1, Math.max(squash, 0.35 + res.impact.intensity * 0.65));
          setBounceSquash(squash);
        }
        if (res.score) {
          const hs = hoopStateRef.current;
          if (hs.visible) {
            clearHoopTimer();
            hs.streak += 1;
            hs.swishTick += 1;
            emitHoopUpdate();
          }
          flashCheer(0.75);
        }
        if (res.land) {
          const hs = hoopStateRef.current;
          if (hs.visible) {
            if (!ball.scored && hs.streak > 0) {
              hs.streak = 0;
              hs.missTick += 1;
              emitHoopUpdate();
            }
            if (hs.geometry?.screenID !== res.land.screenID) {
              hideHoop(true);
            } else {
              scheduleHoopDismiss(3.0);
            }
          }
          landOrb(res.land);
          return;
        }

        const nextPos = { x: ball.position.x, y: ball.position.y };
        setOrbCenter(nextPos);
        updateOrbFrame(nextPos, "flight");
        flightRafRef.current = window.requestAnimationFrame(tick);
      };
      flightRafRef.current = window.requestAnimationFrame(tick);
    },
    [
      clearHoopTimer,
      emitHoopUpdate,
      flashCheer,
      hideHoop,
      landOrb,
      scheduleHoopDismiss,
      stopFlight,
      stopGlide,
      updateOrbFrame,
    ],
  );

  const beginDragAt = useCallback(
    (point: Point) => {
      stopFlight();
      stopGlide();
      clearHoopTimer();
      cancelOverlaysRef.current();
      setIsFlying(false);
      setIsGliding(false);
      setTravelGaze(null);
      setFlightVelocity({ x: 0, y: 0 });
      setBounceSquash(0);
      setIsDragging(true);
      setOrbCenter(point);
      trackerRef.current.reset(point, performance.now() / 1000);
      updateOrbFrame(point, "drag");
    },
    [clearHoopTimer, stopFlight, stopGlide, updateOrbFrame],
  );

  const updateDragTo = useCallback(
    (point: Point) => {
      setOrbCenter(point);
      updateOrbFrame(point, "drag");
      const shook = trackerRef.current.record(point, performance.now() / 1000);
      if (shook && !reduceMotionRef.current) {
        const center = trackerRef.current.centroid(point);
        const screen = containing(center, displaysRef.current);
        const side: "left" | "right" =
          center.x < screen.frame.x + screen.frame.width * 0.5 ? "right" : "left";
        if (
          !hoopStateRef.current.visible ||
          hoopStateRef.current.geometry?.screenID !== screen.id
        ) {
          showHoop(screen, side);
          flashCheer(0.45);
        }
      }
    },
    [flashCheer, showHoop, updateOrbFrame],
  );

  const endDragAt = useCallback(
    (point: Point) => {
      setPointerGrab(false);
      const velocity = trackerRef.current.release(performance.now() / 1000);
      const speed = Math.hypot(velocity.x, velocity.y);
      if (!reduceMotionRef.current && speed >= THROW_MIN_SPEED) {
        startFlight(point, velocity);
        return;
      }
      const screen = containing(point, displaysRef.current);
      const latched = latch(point, screen);
      if (hoopStateRef.current.visible) {
        if (hoopStateRef.current.geometry?.screenID !== latched.screenID) {
          hideHoop(true);
        } else {
          scheduleHoopDismiss(2.2);
        }
      }
      landOrb(latched);
    },
    [hideHoop, landOrb, scheduleHoopDismiss, setPointerGrab, startFlight],
  );

  const toGlobalPoint = useCallback(
    (clientX: number, clientY: number): Point => {
      if (!tauri) return { x: clientX, y: clientY };
      if (isDraggingRef.current || isFlyingRef.current) {
        if (overlayModeRef.current === "monitor") {
          const d = activeDisplayRef.current;
          return { x: d.frame.x + clientX, y: d.frame.y + clientY };
        }
        return {
          x: orbCenter.x - DRAG_PANEL_SIZE * 0.5 + clientX,
          y: orbCenter.y - DRAG_PANEL_SIZE * 0.5 + clientY,
        };
      }
      return {
        x: lastDockedRectRef.current.x + clientX,
        y: lastDockedRectRef.current.y + clientY,
      };
    },
    [orbCenter.x, orbCenter.y, tauri],
  );

  const handleDropPointerDown = useCallback(
    (e: ReactPointerEvent<HTMLElement>) => {
      if (e.button !== 0) return;
      const target = e.target as HTMLElement | null;
      if (target?.closest('[data-no-drag="true"]')) return;
      if (isComposingRef.current && !isFlyingRef.current) return;

      const globalPt = toGlobalPoint(e.clientX, e.clientY);

      if (isFlyingRef.current) {
        e.currentTarget.setPointerCapture?.(e.pointerId);
        setPointerGrab(true);
        suppressClickRef.current = true;
        pendingDragRef.current = {
          pointerId: e.pointerId,
          captureTarget: e.currentTarget,
          start: globalPt,
          active: true,
        };
        beginDragAt(globalPt);
        return;
      }

      if (overlayModeRef.current === "window") {
        setPointerGrab(true);
      }
      pendingDragRef.current = {
        pointerId: e.pointerId,
        captureTarget: e.currentTarget,
        start: globalPt,
        active: false,
      };
    },
    [beginDragAt, setPointerGrab, toGlobalPoint],
  );

  const processDragMove = useCallback(
    (point: Point) => {
      const pending = pendingDragRef.current;
      if (!pending) return;
      if (!pending.active) {
        if (
          Math.hypot(point.x - pending.start.x, point.y - pending.start.y) >=
          DRAG_THRESHOLD_PX
        ) {
          pendingDragRef.current = { ...pending, active: true };
          pending.captureTarget?.setPointerCapture?.(pending.pointerId);
          setPointerGrab(true);
          suppressClickRef.current = true;
          beginDragAt(point);
        }
        return;
      }
      updateDragTo(point);
    },
    [beginDragAt, setPointerGrab, updateDragTo],
  );

  const processDragEnd = useCallback(
    (point: Point) => {
      const pending = pendingDragRef.current;
      if (!pending) return;
      pendingDragRef.current = null;
      if (pending.active) {
        endDragAt(point);
      } else {
        setPointerGrab(false);
      }
    },
    [endDragAt, setPointerGrab],
  );

  useEffect(() => {
    const onMove = (e: PointerEvent) => {
      if (!pendingDragRef.current) return;
      if (tauri && overlayModeRef.current === "window") return;
      processDragMove(toGlobalPoint(e.clientX, e.clientY));
    };
    const onUp = (e: PointerEvent) => {
      if (!pendingDragRef.current) return;
      if (tauri && overlayModeRef.current === "window") return;
      processDragEnd(toGlobalPoint(e.clientX, e.clientY));
    };
    window.addEventListener("pointermove", onMove);
    window.addEventListener("pointerup", onUp);
    window.addEventListener("pointercancel", onUp);
    return () => {
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", onUp);
      window.removeEventListener("pointercancel", onUp);
    };
  }, [processDragEnd, processDragMove, tauri, toGlobalPoint]);

  useEffect(() => {
    if (!tauri) {
      const onResize = () => setDisplays([fallbackDisplay()]);
      window.addEventListener("resize", onResize);
      return () => window.removeEventListener("resize", onResize);
    }

    let active = true;
    const unlisteners: Array<() => void> = [];

    void invoke<IslandEnvResponse>("island_get_env")
      .then((env) => {
        if (!active || !env) return;
        envLoadedRef.current = true;
        if (env.displays.length > 0) setDisplays(env.displays);
        setOverlayMode(env.overlayMode);
        setOsReduceMotion(env.reduceMotion);
        setPlacement(normalizePlacement(env.placement, env.placement.screenID));
      })
      .catch(() => {});

    void listen<{ readonly x: number; readonly y: number; readonly down: boolean }>(
      "island-drag-pointer",
      (event) => {
        if (!active || !pendingDragRef.current) return;
        const pt = { x: event.payload.x, y: event.payload.y };
        if (event.payload.down) processDragMove(pt);
        else processDragEnd(pt);
      },
    ).then((fn) => (active ? unlisteners.push(fn) : fn()));

    void listen<{ readonly screenIDs: readonly string[] }>("island-fullscreen", (event) => {
      if (active && Array.isArray(event.payload?.screenIDs)) {
        setFullscreenScreens(event.payload.screenIDs);
      }
    }).then((fn) => (active ? unlisteners.push(fn) : fn()));

    void listen<{ readonly x: number; readonly y: number; readonly screenID: string }>(
      "island-pointer-screen",
      (event) => {
        if (!active) return;
        if (
          isDraggingRef.current ||
          isFlyingRef.current ||
          isGlidingRef.current ||
          isHoveredRef.current ||
          isComposingRef.current ||
          hoopStateRef.current.visible
        ) {
          return;
        }
        const targetId = event.payload.screenID;
        const cur = placementRef.current;
        if (!targetId || targetId === cur.screenID) return;
        const all = displaysRef.current;
        const fromIdx = all.findIndex((d) => d.id === cur.screenID);
        const toIdx = all.findIndex((d) => d.id === targetId);
        const fromScreen = all[fromIdx];
        const toScreen = all[toIdx];
        if (!fromScreen || !toScreen) return;
        const nextPlacement: Placement = { ...cur, screenID: toScreen.id };
        if (reduceMotionRef.current || !lastLayoutRef.current) {
          persistPlacement(nextPlacement);
          return;
        }

        const startRect = computeDockedFrame(lastLayoutRef.current, cur, fromScreen);
        const endRect = computeDockedFrame(lastLayoutRef.current, nextPlacement, toScreen);
        const startPt = {
          x: startRect.x + lastLayoutRef.current.dropOriginX + lastLayoutRef.current.dropWidth * 0.5,
          y: startRect.y + lastLayoutRef.current.dropOriginY + lastLayoutRef.current.dropHeight * 0.5,
        };
        const endPt = {
          x: endRect.x + lastLayoutRef.current.dropOriginX + lastLayoutRef.current.dropWidth * 0.5,
          y: endRect.y + lastLayoutRef.current.dropOriginY + lastLayoutRef.current.dropHeight * 0.5,
        };
        const pts = edgePath(
          startPt,
          endPt,
          cur.edge,
          all.map((d) => d.frame),
          fromIdx,
          toIdx,
          BALL_RADIUS,
        );
        const lengths: number[] = [];
        let total = 0;
        for (let i = 0; i < pts.length - 1; i++) {
          const a = pts[i];
          const b = pts[i + 1];
          const len = a && b ? Math.hypot(b.x - a.x, b.y - a.y) : 0;
          lengths.push(len);
          total += len;
        }
        if (total <= 1) {
          persistPlacement(nextPlacement);
          return;
        }

        stopGlide();
        setIsGliding(true);
        const durationMs = clamp(total / 2200, 0.6, 1.2) * 1000;
        const began = performance.now();
        const stepGlide = (nowMs: number) => {
          const p = Math.min(1, (nowMs - began) / durationMs);
          let leftDist = ((1 - Math.cos(Math.PI * p)) * 0.5) * total;
          let i = 0;
          while (i < lengths.length - 1 && leftDist > (lengths[i] ?? 0)) {
            leftDist -= lengths[i] ?? 0;
            i++;
          }
          const a = pts[i] ?? startPt;
          const b = pts[i + 1] ?? endPt;
          const segLen = lengths[i] ?? 1;
          const t = segLen > 0 ? Math.min(1, leftDist / segLen) : 1;
          const curPt = { x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t };
          setTravelGaze({
            x: (b.x - a.x) / Math.max(1, segLen),
            y: (b.y - a.y) / Math.max(1, segLen),
          });
          const screen = containing(curPt, displaysRef.current);
          const edge = nearestEdgeOnFrame(
            curPt,
            screen.frame,
            Math.abs(b.x - a.x) >= Math.abs(b.y - a.y),
          );
          setPlacement({ edge, fraction: cur.fraction, screenID: screen.id });
          const layout = lastLayoutRef.current;
          if (layout) {
            const w = layout.panelWidth;
            const h = layout.panelHeight;
            const fx =
              edge === "left"
                ? screen.frame.x
                : edge === "right"
                  ? screen.frame.x + screen.frame.width - w
                  : clamp(curPt.x - w * 0.5, screen.frame.x, screen.frame.x + screen.frame.width - w);
            const fy =
              edge === "top"
                ? screen.frame.y
                : clamp(curPt.y - h * 0.5, screen.frame.y, screen.frame.y + screen.frame.height - h);
            sendNativeFrame({
              screenID: screen.id,
              edge,
              x: Math.round(fx),
              y: Math.round(fy),
              width: w,
              height: h,
              mode: "docked",
            });
          }
          if (p >= 1) {
            setIsGliding(false);
            setTravelGaze(null);
            persistPlacement(nextPlacement);
            return;
          }
          glideRafRef.current = window.requestAnimationFrame(stepGlide);
        };
        glideRafRef.current = window.requestAnimationFrame(stepGlide);
      },
    ).then((fn) => (active ? unlisteners.push(fn) : fn()));

    return () => {
      active = false;
      for (const fn of unlisteners) fn();
    };
  }, [persistPlacement, processDragEnd, processDragMove, sendNativeFrame, stopGlide, tauri]);

  const wantsTuck =
    (options.state.fullScreenVideo || fullscreenScreens.includes(placement.screenID)) &&
    options.state.phase === "idle" &&
    options.state.nudge.trim().length === 0 &&
    !options.isPointerOver &&
    !options.isHovered &&
    !options.isComposing &&
    !isDragging &&
    !isFlying &&
    !isGliding;

  useEffect(() => {
    if (wantsTuck === tuckHidden && !isTuckAnimating) return;
    if (reduceMotion) {
      if (tuckRafRef.current) {
        window.cancelAnimationFrame(tuckRafRef.current);
        tuckRafRef.current = 0;
      }
      tuckPhysRef.current.snap(wantsTuck);
      setIsTuckAnimating(false);
      setTuckHiding(wantsTuck);
      setTuckValue(wantsTuck ? 1 : 0);
      setTuckHidden(wantsTuck);
      return;
    }

    tuckPhysRef.current.setTarget(wantsTuck);
    setTuckHidden(wantsTuck);
    setIsTuckAnimating(true);
    setTuckHiding(wantsTuck);
    if (tuckRafRef.current) return;

    let lastMs = performance.now();
    const stepTuck = (nowMs: number) => {
      const dt = (nowMs - lastMs) / 1000;
      lastMs = nowMs;
      const done = tuckPhysRef.current.step(dt);
      setTuckValue(tuckPhysRef.current.value);
      setTuckHiding(tuckPhysRef.current.hiding);
      if (done) {
        tuckRafRef.current = 0;
        setIsTuckAnimating(false);
        return;
      }
      tuckRafRef.current = window.requestAnimationFrame(stepTuck);
    };
    tuckRafRef.current = window.requestAnimationFrame(stepTuck);
  }, [wantsTuck, reduceMotion, tuckHidden, isTuckAnimating]);

  useEffect(() => {
    return () => {
      stopFlight();
      stopGlide();
      clearHoopTimer();
      if (tuckRafRef.current) window.cancelAnimationFrame(tuckRafRef.current);
      if (cheerTimerRef.current !== null) window.clearTimeout(cheerTimerRef.current);
    };
  }, [clearHoopTimer, stopFlight, stopGlide]);

  const syncDockedFrame = useCallback(
    (layout: IslandSurfaceLayout) => {
      lastLayoutRef.current = layout;
      if (isDraggingRef.current || isFlyingRef.current || isGlidingRef.current) return;
      const frame = computeDockedFrame(layout, placementRef.current, activeDisplayRef.current);
      lastDockedRectRef.current = frame;
      if (!tauri || !envLoadedRef.current) return;
      sendNativeFrame({
        screenID: placementRef.current.screenID,
        edge: placementRef.current.edge,
        x: frame.x,
        y: frame.y,
        width: frame.width,
        height: frame.height,
        mode: isTuckAnimating ? "tuck" : "docked",
      });
    },
    [isTuckAnimating, sendNativeFrame, tauri],
  );

  const consumeSuppressedClick = useCallback(() => {
    if (!suppressClickRef.current) return false;
    suppressClickRef.current = false;
    return true;
  }, []);

  const isOrb = isDragging || isFlying;
  const orbScale = useMemo(
    () =>
      computeOrbScale({
        isOrb,
        isFlying,
        bounceSquash,
        bounceNormal,
        velocity: flightVelocity,
        reduceMotion,
      }),
    [isOrb, isFlying, bounceSquash, bounceNormal, flightVelocity, reduceMotion],
  );

  const tuckRender = useMemo(() => {
    if (!isTuckAnimating || !lastLayoutRef.current || isOrb) return null;
    return computeTuckRender(
      tuckValue,
      placement.edge,
      lastLayoutRef.current.dropWidth,
      lastLayoutRef.current.dropHeight,
    );
  }, [isTuckAnimating, isOrb, placement.edge, tuckValue]);

  const tuckGaze = useMemo(
    () => (isTuckAnimating ? tuckGazeVector(placement.edge, tuckHiding, tuckValue) : null),
    [isTuckAnimating, placement.edge, tuckHiding, tuckValue],
  );

  const windowOrigin: Point = useMemo(() => {
    if (!tauri) return { x: 0, y: 0 };
    if (isOrb) {
      if (overlayMode === "monitor") {
        const d = containing(orbCenter, displays);
        return { x: d.frame.x, y: d.frame.y };
      }
      return {
        x: Math.round(orbCenter.x - DRAG_PANEL_SIZE * 0.5),
        y: Math.round(orbCenter.y - DRAG_PANEL_SIZE * 0.5),
      };
    }
    return { x: lastDockedRectRef.current.x, y: lastDockedRectRef.current.y };
  }, [displays, isOrb, orbCenter, overlayMode, tauri]);

  return {
    placement,
    activeDisplay,
    displays,
    overlayMode,
    reduceMotion,
    isDragging,
    isFlying,
    isOrb,
    isGliding,
    orbCenter,
    orbScale,
    travelGaze,
    throwCheer,
    isTuckAnimating,
    tuckHidden,
    tuckRender,
    tuckGaze,
    inlineHoop,
    windowOrigin,
    handleDropPointerDown,
    consumeSuppressedClick,
    syncDockedFrame,
  };
}
