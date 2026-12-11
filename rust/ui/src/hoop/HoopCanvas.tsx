import { useEffect, useRef, useState } from "react";
import { errorShakeOffset } from "../physics/spring";
import type { Rect } from "../physics/islandBall";
import { ISLAND_COLORS, ISLAND_PALETTE_DARK } from "../theme/tokens";

export interface HoopWireState {
  readonly visible: boolean;
  readonly edge: "left" | "right";
  readonly panel: Rect;
  readonly board: Rect;
  readonly face: number;
  readonly back: number;
  readonly front: number;
  readonly rim: number;
  readonly streak: number;
  readonly swishTick: number;
  readonly missTick: number;
  readonly reduceMotion: boolean;
}

function drawRoundedRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number,
): void {
  const rad = Math.min(r, w * 0.5, h * 0.5);
  ctx.beginPath();
  ctx.moveTo(x + rad, y);
  ctx.lineTo(x + w - rad, y);
  ctx.quadraticCurveTo(x + w, y, x + w, y + rad);
  ctx.lineTo(x + w, y + h - rad);
  ctx.quadraticCurveTo(x + w, y + h, x + w - rad, y + h);
  ctx.lineTo(x + rad, y + h);
  ctx.quadraticCurveTo(x, y + h, x, y + h - rad);
  ctx.lineTo(x, y + rad);
  ctx.quadraticCurveTo(x, y, x + rad, y);
  ctx.closePath();
}

function drawHoopScene(
  ctx: CanvasRenderingContext2D,
  state: HoopWireState,
  swishAge: number | null,
): void {
  const { panel, board, rim, front, back, face } = state;
  const isRight = state.edge === "right";
  const bbX = board.x - panel.x;
  const bbY = board.y - panel.y;
  const rimY = rim - panel.y;
  const rimLeft = Math.min(front, back) - panel.x;
  const rimRight = Math.max(front, back) - panel.x;
  const faceX = face - panel.x;
  const flash = swishAge !== null ? Math.max(0, 1 - swishAge / 0.45) : 0;

  ctx.clearRect(0, 0, panel.width, panel.height);

  const topLeft = rimLeft + 6;
  const topRight = rimRight - 6;
  const topW = topRight - topLeft;
  const centerX = (topLeft + topRight) * 0.5;
  let swayX = 0;
  let flare = 0;
  let stretchY = 0;
  if (swishAge !== null) {
    const decay = Math.exp(-swishAge * 4.8);
    swayX = Math.sin(swishAge * 20) * decay * (isRight ? 10 : -10);
    flare = Math.sin(Math.min(swishAge * 11, Math.PI)) * decay * 14;
    stretchY = Math.sin(Math.min(swishAge * 9, Math.PI)) * decay * 9;
  }
  const botW = topW * 0.58 + flare;
  const botY = rimY + 56 + stretchY;
  const botLeft = centerX - botW * 0.5 + swayX;
  const midY = rimY + (botY - rimY) * 0.55;
  const ctrlSway = swayX * 0.35;

  ctx.beginPath();
  for (let i = 0; i <= 5; i++) {
    const f = i / 5;
    const tx = topLeft + f * topW;
    const bxR = botLeft + Math.min(1, f + 0.24) * botW;
    const bxL = botLeft + Math.max(0, f - 0.24) * botW;
    if (i < 5) {
      ctx.moveTo(tx, rimY + 2);
      ctx.quadraticCurveTo((tx + bxR) * 0.5 + ctrlSway, midY, bxR, botY);
    }
    if (i > 0) {
      ctx.moveTo(tx, rimY + 2);
      ctx.quadraticCurveTo((tx + bxL) * 0.5 + ctrlSway, midY, bxL, botY);
    }
  }
  for (const r of [0.34, 0.68]) {
    const y = rimY + (botY - rimY) * r;
    const w = topW + (botW - topW) * r;
    const cx = centerX + swayX * r;
    ctx.moveTo(cx - w * 0.5, y);
    ctx.lineTo(cx + w * 0.5, y);
  }
  for (let i = 0; i < 5; i++) {
    const x0 = botLeft + (i / 5) * botW;
    const x1 = botLeft + ((i + 1) / 5) * botW;
    ctx.moveTo(x0, botY - 4);
    ctx.quadraticCurveTo((x0 + x1) * 0.5, botY + 3, x1, botY - 4);
  }
  ctx.strokeStyle = "rgba(255, 255, 255, 0.62)";
  ctx.lineWidth = 1.25;
  ctx.lineCap = "round";
  ctx.lineJoin = "round";
  ctx.stroke();

  drawRoundedRect(ctx, bbX, bbY, board.width, board.height, 5);
  ctx.fillStyle = ISLAND_COLORS.surface;
  ctx.fill();
  ctx.strokeStyle =
    flash > 0.01
      ? `rgba(64, 214, 122, ${(0.4 + 0.6 * flash).toFixed(3)})`
      : ISLAND_COLORS.rimNeutral;
  ctx.lineWidth = 1;
  ctx.stroke();

  const targetH = 28;
  const targetY = bbY + board.height - 28 - targetH - 4;
  const targetX = isRight ? bbX + 2 : bbX + board.width - 4.5;
  drawRoundedRect(ctx, targetX, targetY, 2.5, targetH, 1.25);
  ctx.fillStyle =
    flash > 0.01 ? ISLAND_PALETTE_DARK.accentSuccess : "rgba(255, 138, 41, 0.85)";
  ctx.fill();

  const mountX = isRight ? rimRight : rimLeft;
  ctx.beginPath();
  ctx.moveTo(mountX, rimY);
  ctx.lineTo(faceX, rimY);
  ctx.moveTo(mountX + (isRight ? -8 : 8), rimY);
  ctx.lineTo(faceX, rimY + 12);
  ctx.strokeStyle = "rgba(255, 138, 41, 0.75)";
  ctx.lineWidth = 2.2;
  ctx.lineCap = "round";
  ctx.stroke();

  drawRoundedRect(ctx, rimLeft - 2, rimY - 3, rimRight - rimLeft + 4, 6, 3);
  ctx.fillStyle = ISLAND_PALETTE_DARK.accentNudge;
  ctx.fill();

  drawRoundedRect(ctx, rimLeft, rimY - 2.2, rimRight - rimLeft, 1.4, 0.7);
  ctx.fillStyle = "rgba(255, 255, 255, 0.38)";
  ctx.fill();
}

export function HoopCanvas({ state }: { readonly state: HoopWireState }) {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const scoredAtRef = useRef<number>(-Infinity);
  const [badgeScale, setBadgeScale] = useState(1);
  const [showPlusOne, setShowPlusOne] = useState(false);
  const [missShakeX, setMissShakeX] = useState(0);

  useEffect(() => {
    if (state.swishTick <= 0) return;
    scoredAtRef.current = performance.now() / 1000;
    if (state.reduceMotion) return;
    setBadgeScale(1.24);
    setShowPlusOne(true);
    const t1 = window.setTimeout(() => setBadgeScale(1), 160);
    const t2 = window.setTimeout(() => setShowPlusOne(false), 650);
    return () => {
      window.clearTimeout(t1);
      window.clearTimeout(t2);
    };
  }, [state.swishTick, state.reduceMotion]);

  useEffect(() => {
    if (state.missTick <= 0 || state.reduceMotion) return;
    let raf = 0;
    const start = performance.now();
    const tick = (now: number) => {
      const p = Math.min(1, (now - start) / 340);
      setMissShakeX(p >= 1 ? 0 : errorShakeOffset(p, 4.5, 2.5));
      if (p < 1) raf = window.requestAnimationFrame(tick);
    };
    raf = window.requestAnimationFrame(tick);
    return () => {
      window.cancelAnimationFrame(raf);
      setMissShakeX(0);
    };
  }, [state.missTick, state.reduceMotion]);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    let raf = 0;
    const paint = (nowMs: number) => {
      const dpr = Math.min(window.devicePixelRatio || 1, 3);
      const w = Math.max(1, Math.round(state.panel.width * dpr));
      const h = Math.max(1, Math.round(state.panel.height * dpr));
      if (canvas.width !== w || canvas.height !== h) {
        canvas.width = w;
        canvas.height = h;
      }
      const ctx = canvas.getContext("2d");
      if (!ctx) return;
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      const age = nowMs / 1000 - scoredAtRef.current;
      const active = !state.reduceMotion && age >= 0 && age < 0.85;
      drawHoopScene(ctx, state, active ? age : null);
      if (active) {
        raf = window.requestAnimationFrame(paint);
      }
    };
    paint(performance.now());
    return () => window.cancelAnimationFrame(raf);
  }, [state]);

  const isRight = state.edge === "right";
  const rimCenterX =
    (Math.min(state.front, state.back) + Math.max(state.front, state.back)) * 0.5 -
    state.panel.x;
  const bbTopY = state.board.y - state.panel.y;
  const badgeX = Math.min(Math.max(rimCenterX, 34), state.panel.width - 34);
  const badgeY = Math.max(22, bbTopY - 22);
  const slideX = state.visible ? 0 : isRight ? state.panel.width + 8 : -(state.panel.width + 8);
  const active = state.streak > 0;

  return (
    <div
      className="hoop-stage"
      style={{
        width: state.panel.width,
        height: state.panel.height,
        transform: `translate3d(${slideX}px, 0, 0)`,
        opacity: state.visible ? 1 : 0,
        transition: state.reduceMotion
          ? "opacity 160ms ease-out"
          : state.visible
            ? "transform 420ms cubic-bezier(0.22, 1.32, 0.36, 1), opacity 220ms ease-out"
            : "transform 320ms cubic-bezier(0.32, 0, 0.67, 0), opacity 260ms ease-out",
      }}
    >
      <canvas
        ref={canvasRef}
        className="hoop-canvas"
        style={{ width: state.panel.width, height: state.panel.height }}
      />
      <div
        className="hoop-streak-badge"
        style={{
          left: badgeX,
          top: badgeY,
          borderColor: active
            ? "rgba(255, 138, 41, 0.65)"
            : ISLAND_COLORS.rimNeutral,
          transform: `translate(-50%, -50%) translate3d(${missShakeX}px, 0, 0) scale(${badgeScale})`,
        }}
      >
        <svg
          width={11}
          height={11}
          viewBox="0 0 16 16"
          fill="none"
          aria-hidden="true"
          style={{ color: active ? ISLAND_PALETTE_DARK.accentNudge : ISLAND_COLORS.textMuted }}
        >
          {active ? (
            <path
              d="M8.7 1.4C9.2 4 11.7 5.2 11.7 8.4C11.7 11.1 9.9 13.4 7.8 14.3C8.5 12.8 7.9 11.5 6.9 10.7C6.6 12.2 5.4 13.1 4.4 13.3C3.5 12.1 3.1 10.6 3.5 8.8C3.9 6.6 6.2 4.6 6.7 2.4C7.3 2.9 7.8 3.6 7.9 4.4C8.5 3.6 8.8 2.5 8.7 1.4Z"
              fill="currentColor"
            />
          ) : (
            <g stroke="currentColor" strokeWidth="1.4">
              <circle cx="8" cy="8" r="6" />
              <path d="M2.2 8H13.8M8 2.2V13.8" />
            </g>
          )}
        </svg>
        <span className="hoop-streak-count">{state.streak}</span>
      </div>
      {showPlusOne ? (
        <div
          className="hoop-plus-one"
          style={{ left: rimCenterX, top: Math.max(10, bbTopY - 54) }}
        >
          +1
        </div>
      ) : null}
    </div>
  );
}
