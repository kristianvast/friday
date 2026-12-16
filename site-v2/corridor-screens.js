import * as THREE from "./vendor/three.module.min.js";
import {
  SCREEN_H,
  SCREEN_W,
  drawAppBody,
  drawCursorAndTouch,
  drawNotchEyes,
  drawStaticBackdrop,
} from "./corridor-ui.js";

const PROFILES = [
  { clip: "R_SteerTrackpad", phase: 0.06, app: "Mail", bgA: "#16263d", bgB: "#2d4c73", light: true },
  { clip: "L_SteerScreen", phase: 0.28, app: "Safari", bgA: "#0d1b22", bgB: "#163038", light: false },
  { clip: "R_SketchLasso", phase: 0.34, app: "Calendar", bgA: "#231c38", bgB: "#3e3163", light: true },
  { clip: "L_SteerTrackpad", phase: 0.08, app: "Messages", bgA: "#0e1624", bgB: "#1b2b42", light: false },
  { clip: "R_SteerScreen", phase: 0.62, app: "Zed", bgA: "#0e1520", bgB: "#1a283b", light: false },
  { clip: "L_SketchLasso", phase: 0.56, app: "Notes", bgA: "#14121d", bgB: "#242034", light: false },
  { clip: "R_SteerTrackpad", phase: 0.46, app: "Mail", bgA: "#1a2b44", bgB: "#31537c", light: true },
  { clip: "L_SteerScreen", phase: 0.76, app: "Safari", bgA: "#102129", bgB: "#1c3b44", light: false },
];

function sampleMeta(samples, tNorm) {
  if (!samples || !samples.length) {
    return { kind: "hover", su: 0.5, sv: 0.5, sd: 0.2, pu: 0.5, pv: 0.5, pd: 0.2 };
  }
  const n = samples.length;
  const f = (((tNorm % 1) + 1) % 1) * n;
  const i0 = Math.floor(f) % n;
  const i1 = (i0 + 1) % n;
  const a = f - Math.floor(f);
  const s0 = samples[i0];
  const s1 = samples[i1];
  const mix = (k) => s0[k] + (s1[k] - s0[k]) * a;
  return {
    kind: a < 0.5 ? s0.kind : s1.kind,
    su: mix("su"),
    sv: mix("sv"),
    sd: mix("sd"),
    pu: mix("pu"),
    pv: mix("pv"),
    pd: mix("pd"),
  };
}

export function createCorridorScreens(disposables) {
  const screens = PROFILES.map((profile, idx) => {
    const backdrop = document.createElement("canvas");
    backdrop.width = SCREEN_W;
    backdrop.height = SCREEN_H;
    drawStaticBackdrop(backdrop.getContext("2d"), profile, idx);

    const canvas = document.createElement("canvas");
    canvas.width = SCREEN_W;
    canvas.height = SCREEN_H;
    const ctx = canvas.getContext("2d");
    const texture = new THREE.CanvasTexture(canvas);
    texture.colorSpace = THREE.SRGBColorSpace;
    texture.flipY = false;
    texture.anisotropy = 2;
    const material = new THREE.MeshBasicMaterial({ map: texture, toneMapped: false });
    disposables.push(texture, material);
    return { profile, idx, backdrop, ctx, texture, material };
  });

  let staggerCursor = 0;
  let lastReducedPaint = -1;

  function paintOne(s, timeSeconds, dur, metaClips) {
    const { ctx, profile } = s;
    const tNorm = (timeSeconds / dur + profile.phase) % 1;
    const sample = sampleMeta(metaClips ? metaClips[profile.clip] : null, tNorm);

    ctx.drawImage(s.backdrop, 0, 0);
    drawAppBody(ctx, profile, s.idx, tNorm, sample, true);
    const cur = drawCursorAndTouch(ctx, sample);
    drawNotchEyes(ctx, (cur.px / SCREEN_W) * 2 - 1, (cur.py / SCREEN_H) * 2 - 1, cur.touching);
    s.texture.needsUpdate = true;
  }

  function update(timeSeconds, loopSeconds, metaClips, forcePaint = false) {
    const dur = loopSeconds || 6.0;
    if (forcePaint) {
      if (lastReducedPaint === timeSeconds && metaClips) return;
      lastReducedPaint = timeSeconds;
      for (let i = 0; i < screens.length; i++) paintOne(screens[i], timeSeconds, dur, metaClips);
      return;
    }

    const perFrame = 2;
    for (let k = 0; k < perFrame; k++) {
      paintOne(screens[staggerCursor], timeSeconds, dur, metaClips);
      staggerCursor = (staggerCursor + 1) % screens.length;
    }
  }

  update(1.4, 6.0, null, true);
  return { screens, profiles: PROFILES, update };
}
