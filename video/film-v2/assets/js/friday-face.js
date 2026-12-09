(() => {
  const COLORS = {
    white: "#ffffff",
    mint: "#73f2c7",
    sky: "#73bfff",
    lavender: "#bd9eff",
    pink: "#ff8cb8",
    amber: "#ffc252",
  };
  const AVATARS = ["classic", "glow", "sparkle", "pixel", "beads"];
  const MOODS = {
    happy: { boost: 0.06, cheek: 0.22 },
    playful: { boost: 0.16, cheek: 0.12 },
    calm: { boost: 0, cheek: 0 },
    sassy: { boost: -0.14, cheek: 0 },
  };

  const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
  const lerp = (a, b, f) => a + (b - a) * f;
  const smoothstep = (e0, e1, x) => {
    const t = clamp((x - e0) / (e1 - e0), 0, 1);
    return t * t * (3 - 2 * t);
  };

  function poseAt(t, spec = {}) {
    const moodName = spec.mood || "happy";
    const mood = MOODS[moodName] || MOODS.happy;
    const phase = spec.phase || "awake";
    const look = typeof spec.look === "function" ? spec.look(t) : (spec.look || { x: 0, y: 0 });
    const voice = typeof spec.voice === "function" ? spec.voice(t) : (spec.voice || 0);

    const pose = {
      offset: { x: 0, y: 0 },
      stretch: 1,
      snore: 0,
    };

    let open = 1;
    let lookL = { x: look.x, y: look.y };
    let lookR = { x: look.x, y: look.y };
    let shapeL = "open";
    let shapeR = "open";
    let pupil = 1;

    if (phase === "asleep" || phase === "idle") {
      open = 0;
      pose.offset.y = Math.sin(t * 1.6) * 0.65;
      pose.snore = spec.snore ?? 0;
    } else if (phase === "wake") {
      const wakeAt = spec.wakeAt ?? 0;
      const dt = t - wakeAt;
      if (dt < 0) {
        open = 0;
        pose.offset.y = Math.sin(t * 1.6) * 0.65;
        pose.snore = spec.snore ?? 0;
      } else {
        const rise = smoothstep(0, 0.22, dt);
        const swell = dt < 0.55 ? Math.sin((dt / 0.55) * Math.PI) : 0;
        open = rise * (1 + mood.boost) * (1 + 0.34 * swell);
        pupil = 1 - 0.26 * swell;
        pose.offset.y = -swell * 1.6;
        pose.snore = Math.max(0, (spec.snore ?? 0) * (1 - smoothstep(0, 0.14, dt)));
      }
    } else if (phase === "listening") {
      const mic = voice > 0
        ? voice
        : Math.max(0, 0.42 + 0.36 * Math.sin(t * 7.3) + 0.22 * Math.sin(t * 13.1));
      open = 1 + mood.boost + mic * 0.28;
      pose.offset.y = -mic * 0.5;
    } else if (phase === "thinking") {
      lookL = lookR = {
        x: 0.64 + Math.cos(t * 2.1) * 0.18,
        y: -0.62 + Math.sin(t * 2.1) * 0.16,
      };
      open = 0.86 + mood.boost;
    } else if (phase === "acting") {
      open = 0.86 + mood.boost;
      pupil = 0.86;
    } else if (phase === "speaking") {
      const out = voice > 0
        ? voice
        : Math.max(0, 0.48 + 0.42 * Math.sin(t * 9.1) + 0.18 * Math.sin(t * 17.7));
      open = 1 + mood.boost - out * 0.3;
      pose.offset.y = -out * 1.8;
      pose.stretch = 1 + out * 0.11;
    } else if (phase === "love" || phase === "heart") {
      shapeL = shapeR = "heart";
      pose.stretch = 1 + 0.07 * Math.sin(t * 6.5);
    } else if (phase === "happy") {
      shapeL = shapeR = "happy";
      pose.offset.y = -0.6 * Math.abs(Math.sin(t * 4.5));
    } else if (phase === "wink") {
      open = 1 + mood.boost;
      shapeR = "happy";
    } else if (phase === "error") {
      shapeL = shapeR = "cross";
    } else {
      open = 1 + mood.boost;
    }

    let openL = open;
    let openR = open;

    if (spec.wakeAt !== undefined && phase !== "wake" && phase !== "asleep" && phase !== "idle") {
      const w = t - spec.wakeAt;
      if (w >= 0 && w < 0.52) {
        const swell = Math.sin((w / 0.52) * Math.PI);
        openL *= 1 + 0.28 * swell;
        openR *= 1 + 0.28 * swell;
        pupil *= 1 - 0.22 * swell;
        pose.offset.y -= swell * 1.3;
      }
    }

    if (Array.isArray(spec.blinks) && shapeL === "open" && openL > 0.2) {
      for (let i = 0; i < spec.blinks.length; i++) {
        const e = t - spec.blinks[i];
        if (e >= 0 && e < 0.16) {
          const factor = 1 - Math.sin((e / 0.16) * Math.PI);
          openL *= factor;
          openR *= factor;
          break;
        }
      }
    }

    if (spec.openScale !== undefined) {
      openL *= spec.openScale;
      openR *= spec.openScale;
    }
    if (spec.offsetY) pose.offset.y += spec.offsetY;

    pose.left = { open: openL, look: lookL, shape: shapeL, pupil };
    pose.right = { open: openR, look: lookR, shape: shapeR, pupil };
    return pose;
  }

  function lid(ctx, c, w, full, o, moodName, step) {
    const mood = MOODS[moodName] || MOODS.happy;
    if (!(o < 1 || mood.cheek > 0)) return;
    const cut = full * Math.max(1 - o, mood.cheek);
    ctx.beginPath();
    if (moodName === "sassy") {
      let top = c.y - full / 2 + cut;
      if (step) top = Math.round(top / step) * step;
      ctx.rect(c.x - w, top, w * 2, full);
    } else if (moodName === "calm") {
      const top = c.y - full / 2 + cut;
      ctx.moveTo(c.x - w, c.y + full);
      ctx.lineTo(c.x - w, top + cut * 0.6);
      ctx.quadraticCurveTo(c.x, top - cut * 0.9, c.x + w, top + cut * 0.6);
      ctx.lineTo(c.x + w, c.y + full);
      ctx.closePath();
    } else {
      const bottom = c.y + full / 2 - cut;
      ctx.moveTo(c.x - w, c.y - full);
      ctx.lineTo(c.x + w, c.y - full);
      ctx.lineTo(c.x + w, bottom + cut * 0.7);
      ctx.quadraticCurveTo(c.x, bottom - cut * 1.1, c.x - w, bottom + cut * 0.7);
      ctx.closePath();
    }
    ctx.clip();
  }

  const ellipse = (ctx, x, y, w, h) => {
    ctx.beginPath();
    ctx.ellipse(x + w / 2, y + h / 2, w / 2, h / 2, 0, 0, Math.PI * 2);
  };

  const pupilAt = (c, look, w, full, r) => ({
    x: c.x + look.x * Math.max(0, w / 2 - r - w * 0.05),
    y: c.y + look.y * Math.max(0, full / 2 - r - w * 0.05),
  });

  function drawEye(ctx, eye, c, w, h, o) {
    const { avatar, mood, tint, ink } = o;
    ctx.lineWidth = Math.max(2, w * 0.24);
    ctx.lineCap = avatar === "pixel" ? "square" : "round";
    ctx.lineJoin = "round";
    ctx.strokeStyle = tint;
    if (eye.shape === "happy") {
      ctx.beginPath();
      ctx.moveTo(c.x - w * 0.5, c.y + h * 0.12);
      ctx.quadraticCurveTo(c.x, c.y - h * 0.42, c.x + w * 0.5, c.y + h * 0.12);
      ctx.stroke();
      return;
    }
    if (eye.shape === "cross") {
      const r = w * 0.42;
      ctx.beginPath();
      ctx.moveTo(c.x - r, c.y - r);
      ctx.lineTo(c.x + r, c.y + r);
      ctx.moveTo(c.x + r, c.y - r);
      ctx.lineTo(c.x - r, c.y + r);
      ctx.stroke();
      return;
    }
    if (eye.shape === "heart") {
      const s = w * 1.24;
      ctx.beginPath();
      ctx.moveTo(c.x, c.y + s * 0.45);
      ctx.bezierCurveTo(c.x - s * 0.15, c.y + s * 0.3, c.x - s * 0.5, c.y + s * 0.15, c.x - s * 0.5, c.y - s * 0.1);
      ctx.bezierCurveTo(c.x - s * 0.5, c.y - s * 0.45, c.x - s * 0.05, c.y - s * 0.45, c.x, c.y - s * 0.25);
      ctx.bezierCurveTo(c.x + s * 0.05, c.y - s * 0.45, c.x + s * 0.5, c.y - s * 0.45, c.x + s * 0.5, c.y - s * 0.1);
      ctx.bezierCurveTo(c.x + s * 0.5, c.y + s * 0.15, c.x + s * 0.15, c.y + s * 0.3, c.x, c.y + s * 0.45);
      ctx.fillStyle = "#ff5c80";
      ctx.fill();
      return;
    }
    const open = clamp(eye.open, 0, 1.4);
    if (open < 0.16) {
      ctx.beginPath();
      ctx.moveTo(c.x - w * 0.5, c.y);
      ctx.quadraticCurveTo(c.x, c.y + h * 0.22, c.x + w * 0.5, c.y);
      ctx.stroke();
      return;
    }
    ctx.save();
    ctx.fillStyle = tint;
    if (avatar === "glow") {
      const gw = w * 0.92;
      const full = Math.max(gw * 0.45, h * open);
      const at = { x: c.x + eye.look.x * w * 0.12, y: c.y + eye.look.y * w * 0.1 };
      ctx.shadowColor = tint;
      ctx.shadowBlur = w * 0.72;
      ctx.beginPath();
      ctx.roundRect(at.x - gw / 2, at.y - full / 2, gw, full, gw / 2);
      ctx.fill();
    } else if (avatar === "pixel") {
      const u = Math.max(2, Math.round(w / 4));
      const full = Math.round(u * 5 * Math.max(1, open));
      const x = Math.round(c.x - u * 2);
      const y = Math.round(c.y - full / 2);
      lid(ctx, c, u * 4, full, open, mood, u);
      ctx.fillRect(x, y, u * 4, full);
      ctx.beginPath();
      ctx.rect(x, y, u * 4, full);
      ctx.clip();
      const px = x + u + Math.round(eye.look.x * u);
      const py = y + full / 2 - u + Math.round(eye.look.y * u * 1.5);
      const size = eye.pupil < 0.8 ? u : u * 2;
      ctx.fillStyle = ink;
      ctx.fillRect(px + (u * 2 - size) / 2, py + (u * 2 - size) / 2, size, size);
    } else if (avatar === "beads") {
      const d = w * 0.82;
      const at = { x: c.x + eye.look.x * w * 0.14, y: c.y + eye.look.y * w * 0.12 };
      const full = d * Math.max(1, open);
      lid(ctx, at, d, full, open, mood);
      ellipse(ctx, at.x - d / 2, at.y - full / 2, d, full);
      ctx.fill();
      const shine = d * 0.22;
      ctx.fillStyle = "rgba(255,255,255,.65)";
      ellipse(ctx, at.x - d * 0.28, at.y - full * 0.3, shine, shine);
      ctx.fill();
    } else {
      const k = avatar === "sparkle" ? 1.2 : 1;
      const ew = w * k;
      const full = (avatar === "sparkle" ? w * 1.2 : h) * Math.max(1, open);
      lid(ctx, c, ew, full, open, mood);
      ellipse(ctx, c.x - ew / 2, c.y - full / 2, ew, full);
      ctx.fill();
      ctx.clip();
      const r = w * 0.3 * eye.pupil;
      const p = pupilAt(c, eye.look, ew, full, r);
      ctx.fillStyle = ink;
      ellipse(ctx, p.x - r, p.y - r, r * 2, r * 2);
      ctx.fill();
      if (avatar === "sparkle") {
        const shine = w * 0.14;
        ctx.fillStyle = "#fff";
        ellipse(ctx, p.x - r * 0.95, p.y - r * 1.05, shine * 2, shine * 2);
        ctx.fill();
        ctx.fillStyle = "rgba(255,255,255,.88)";
        ellipse(ctx, p.x + r * 0.35, p.y + r * 0.3, shine, shine);
        ctx.fill();
      }
    }
    ctx.restore();
  }

  function draw(ctx, pose, t, W, H, o = {}) {
    const darkInk = o.light && o.color === "white";
    const tint = darkInk ? "rgba(21,19,31,.92)" : COLORS[o.color] || o.color || COLORS.white;
    const ink = darkInk ? "#ffffff" : "#0b0a14";
    const w = Math.min(W * 0.28, H * 0.34);
    const h = w * 1.38;
    const gap = w * 0.42;
    const k = w / 9;
    const driftX = (pose.left.look.x + pose.right.look.x) / 2;
    const driftY = (pose.left.look.y + pose.right.look.y) / 2;
    const drift = o.avatar === "glow" || o.avatar === "beads" ? 0.42 : 0.22;
    const cx = W / 2 + pose.offset.x * k + driftX * w * drift;
    const cy = H / 2 + pose.offset.y * k + driftY * w * drift * 0.75;
    const opts = { avatar: o.avatar || "classic", mood: o.mood || "happy", tint, ink };
    [pose.left, pose.right].forEach((eye, i) => {
      drawEye(ctx, eye, { x: cx + (i ? 1 : -1) * (gap + w) / 2, y: cy }, w, h * pose.stretch, opts);
    });
    if (pose.snore > 0) {
      ctx.save();
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      ctx.fillStyle = tint;
      for (let n = 0; n < 2; n++) {
        const p = (t * 0.48 + n * 0.5) % 1;
        ctx.globalAlpha = Math.sin(p * Math.PI) * 0.85 * pose.snore;
        ctx.font = `800 ${Math.round(w * (0.58 + 0.38 * p))}px "SF Pro Rounded", "Nunito", sans-serif`;
        ctx.fillText("z", cx + gap / 2 + w * (0.72 + 0.52 * p), cy - h * (0.42 + 0.48 * p));
      }
      ctx.restore();
    }
  }

  function render(canvas, t, spec = {}) {
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    const W = canvas.width;
    const H = canvas.height;
    ctx.clearRect(0, 0, W, H);
    const pose = poseAt(t, spec);
    draw(ctx, pose, t, W, H, {
      avatar: spec.avatar || "classic",
      color: spec.color || "white",
      mood: spec.mood || "happy",
      light: Boolean(spec.light),
    });
  }

  window.FridayFace = {
    COLORS,
    AVATARS,
    MOODS: Object.keys(MOODS),
    poseAt,
    draw,
    render,
    lerp,
    smoothstep,
    clamp,
  };
})();
