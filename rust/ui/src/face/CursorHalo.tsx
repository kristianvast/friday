import { emit, listen } from "@tauri-apps/api/event";
import { useEffect, useState } from "react";
import { useReducedMotion } from "../island/useReducedMotion";
import { useAppState } from "../state/useAppState";
import { EYE_COLOR_HEX } from "../theme/tokens";
import { FridayFace } from "./FridayFace";

interface Sample {
  readonly x: number;
  readonly y: number;
  readonly scale: number;
  readonly click: boolean;
  readonly age: number;
}

type TimedSample = Sample & { readonly time: number };
const CENTER = 120;

export function CursorHalo() {
  const { state: { face }, isTauri } = useAppState();
  const reduceMotion = useReducedMotion();
  const tint = EYE_COLOR_HEX[face.color];
  const [frame, setFrame] = useState<{ now: number; samples: readonly TimedSample[]; pressed: number } | null>(null);

  useEffect(() => {
    if (!isTauri) return;
    let active = true;
    let raf = 0;
    let samples: TimedSample[] = [];
    let pressed = -Infinity;
    const tick = (now: number) => {
      raf = 0;
      const last = samples.at(-1);
      if (!last || now - last.time >= 1100) {
        setFrame(null);
        samples = [];
        return;
      }
      setFrame({ now, samples, pressed });
      raf = requestAnimationFrame(tick);
    };
    const unlisten = listen<Sample[]>("cursor-halo-samples", ({ payload }) => {
      if (!active) return;
      const now = performance.now();
      const added = payload.map((sample) => ({ ...sample, time: now - sample.age }));
      for (const sample of added) {
        if (sample.click) pressed = sample.time;
      }
      samples = [...samples, ...added].filter((sample) =>
        sample === added.at(-1) || now - sample.time <= 400
      );
      if (!raf) raf = requestAnimationFrame(tick);
    });
    void unlisten.then(() => {
      if (active) void emit("cursor-halo-ready");
    });
    return () => {
      active = false;
      cancelAnimationFrame(raf);
      void unlisten.then((off) => off());
    };
  }, [isTauri]);

  const last = frame?.samples.at(-1);
  if (!frame || !last) return null;
  const { now, samples, pressed } = frame;
  const idle = Math.max(0, now - last.time);
  const local = (p: Sample) => ({
    x: (p.x - last.x) / last.scale,
    y: (p.y - last.y) / last.scale,
  });
  const first = samples.find((p) => last.time - p.time < 80);
  let vx = 0;
  let vy = 0;
  if (!reduceMotion && first && last.time - first.time > 5) {
    const p = local(first);
    const factor = Math.max(0, 1 - idle / 120) * 1000 / (last.time - first.time);
    vx = -p.x * factor;
    vy = -p.y * factor;
  }
  const speed = Math.hypot(vx, vy);
  const lag = speed ? Math.min(18, speed * 0.012) / speed : 0;
  const trail = reduceMotion ? [] : samples.filter((p) => now - p.time < 280);
  const elapsed = Math.max(0, now - pressed);
  const radius = 13 * (elapsed < 220 ? 1 - 0.28 * Math.sin(elapsed / 220 * Math.PI) : 1);
  const ripple = elapsed / 450;
  const fade = Math.max(0, (idle - 800) / 300);
  return (
    <div aria-hidden="true" style={{
      position: "fixed", inset: 0, overflow: "hidden", pointerEvents: "none",
      opacity: 1 - fade * fade * (3 - 2 * fade),
    }}>
      <svg width="240" height="240" style={{ position: "absolute", inset: 0 }}>
        <defs>
          <filter id="cursor-trail-glow" filterUnits="userSpaceOnUse" x="0" y="0" width="240" height="240">
            <feGaussianBlur stdDeviation="4" />
          </filter>
          <filter id="cursor-ring-glow" filterUnits="userSpaceOnUse" x="0" y="0" width="240" height="240">
            <feDropShadow dx="0" dy="0" stdDeviation="6" floodColor={tint} floodOpacity={0.9} />
          </filter>
        </defs>
        {trail.slice(1).map((p, index) => {
          const previous = trail[index];
          if (!previous) return null;
          const a = local(previous);
          const b = local(p);
          const life = (1 - (now - p.time) / 280) * Math.max(0, 1 - Math.hypot(b.x, b.y) / 100);
          const segment = { x1: CENTER + a.x, y1: CENTER + a.y, x2: CENTER + b.x, y2: CENTER + b.y };
          return life > 0 && (
            <g key={index} stroke={tint}>
              <line {...segment} opacity={0.5 * life} strokeWidth={1 + 6 * life} filter="url(#cursor-trail-glow)" />
              <line {...segment} opacity={0.75 * life} strokeWidth={0.5 + 3 * life} />
            </g>
          );
        })}
        <circle cx={CENTER} cy={CENTER} r={radius} fill="none" stroke="black" strokeOpacity={0.3} strokeWidth={4.5} />
        <circle cx={CENTER} cy={CENTER} r={radius} fill={tint} fillOpacity={0.18} stroke={tint} strokeWidth={2.5} filter="url(#cursor-ring-glow)" />
        {ripple < 1 && <circle cx={CENTER} cy={CENTER} r={13 * (1 + 1.3 * (1 - (1 - ripple) ** 2))}
          fill="none" stroke={tint} strokeOpacity={1 - ripple} strokeWidth={2} />}
      </svg>
      <div style={{
        position: "absolute", left: CENTER + 34 - vx * lag, top: CENTER + 30 - vy * lag,
        background: "rgb(0 0 0 / 88%)", borderRadius: "999px",
        boxShadow: `inset 0 0 0 1px ${tint}80, 0 0 6px ${tint}66`,
        transform: `translate(-50%, -50%) rotate(${Math.max(-16, Math.min(16, vx / 110))}deg) scale(${1 + Math.min(0.14, speed / 10000)}, ${1 - Math.min(0.07, speed / 20000)})`,
      }}>
        <FridayFace inputs={{
          phase: "acting", micClosed: false, micLevel: 0, outLevel: 0,
          travel: speed > 60 ? { x: vx / speed, y: vy / speed } : null,
        }} width={42} height={26} color={face.color} avatar={face.avatar} mood={face.mood} reduceMotion={reduceMotion} />
      </div>
    </div>
  );
}
