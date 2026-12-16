export const SCREEN_W = 640;
export const SCREEN_H = 406;

const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);

export function drawNotchEyes(ctx, lookX, lookY, activeMint) {
  const nw = 108, nx = (SCREEN_W - nw) * 0.5;
  const exOff = clamp(lookX, -1, 1) * 2.4;
  const eyOff = clamp(lookY, -1, 1) * 1.8;
  for (const s of [-1, 1]) {
    const ex = SCREEN_W * 0.5 + s * 11 + exOff, ey = 13 + eyOff;
    ctx.fillStyle = "#ffffff";
    ctx.beginPath();
    ctx.ellipse(ex, ey, 4.2, 5.6, 0, 0, Math.PI * 2);
    ctx.fill();
    ctx.fillStyle = "#000000";
    ctx.beginPath();
    ctx.arc(ex + exOff * 0.45, ey + eyOff * 0.45, 1.8, 0, Math.PI * 2);
    ctx.fill();
  }
  ctx.fillStyle = activeMint ? "#adfaa7" : "#4da3ff";
  ctx.beginPath();
  ctx.arc(nx + nw - 13, 13, 2.8, 0, Math.PI * 2);
  ctx.fill();
}

export function drawStaticBackdrop(ctx, profile, profileIdx) {
  const grad = ctx.createLinearGradient(0, 0, SCREEN_W, SCREEN_H);
  grad.addColorStop(0, profile.bgA);
  grad.addColorStop(1, profile.bgB);
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, SCREEN_W, SCREEN_H);

  const wx = 42, wy = 38, ww = SCREEN_W - 84, wh = 318, sideW = 132;
  drawWindowShell(ctx, profile.light, wx, wy, ww, wh);

  const ink = profile.light ? "#16202e" : "#e6eef8";
  const sub = profile.light ? "#64748b" : "#8a9bb2";
  ctx.fillStyle = profile.light ? "rgba(222, 229, 238, 0.55)" : "rgba(12, 16, 24, 0.65)";
  ctx.fillRect(wx + 1, wy + 28, sideW, wh - 29);

  for (let r = 0; r < 5; r++) {
    if (r === (profileIdx % 3)) {
      ctx.fillStyle = profile.light ? "rgba(46, 139, 255, 0.16)" : "rgba(77, 163, 255, 0.22)";
      ctx.beginPath();
      ctx.roundRect(wx + 10, wy + 40 + r * 36, sideW - 20, 28, 6);
      ctx.fill();
    }
    ctx.fillStyle = r === (profileIdx % 3) ? ink : sub;
    ctx.fillRect(wx + 18, wy + 50 + r * 36, sideW - 42 - (r % 2) * 18, 7);
  }

  drawDock(ctx);

  ctx.fillStyle = "rgba(12, 16, 24, 0.56)";
  ctx.fillRect(0, 0, SCREEN_W, 22);
  ctx.fillStyle = "rgba(255, 255, 255, 0.92)";
  ctx.beginPath();
  ctx.ellipse(16, 11, 2.3, 3.3, 0, 0, Math.PI * 2);
  ctx.ellipse(22.5, 11, 2.3, 3.3, 0, 0, Math.PI * 2);
  ctx.fill();
  ctx.font = "700 11px -apple-system, BlinkMacSystemFont, sans-serif";
  ctx.textBaseline = "middle";
  ctx.fillText(profile.app, 33, 11);
  ctx.font = "500 10.5px -apple-system, BlinkMacSystemFont, sans-serif";
  ctx.fillStyle = "rgba(255, 255, 255, 0.78)";
  ctx.fillText("File   Edit   View   Window", 94, 11);
  ctx.fillText("14:32", SCREEN_W - 42, 11);

  const nw = 108, nh = 26, nx = (SCREEN_W - nw) * 0.5;
  ctx.fillStyle = "#000000";
  ctx.beginPath();
  ctx.moveTo(nx - 8, 0);
  ctx.quadraticCurveTo(nx, 0, nx, 8);
  ctx.lineTo(nx, nh - 8);
  ctx.quadraticCurveTo(nx, nh, nx + 9, nh);
  ctx.lineTo(nx + nw - 9, nh);
  ctx.quadraticCurveTo(nx + nw, nh, nx + nw, nh - 8);
  ctx.lineTo(nx + nw, 8);
  ctx.quadraticCurveTo(nx + nw, 0, nx + nw + 8, 0);
  ctx.closePath();
  ctx.fill();
}

export function drawNotchAndBar(ctx, appName, lookX, lookY, activeMint) {
  ctx.fillStyle = "rgba(12, 16, 24, 0.56)";
  ctx.fillRect(0, 0, SCREEN_W, 22);
  ctx.fillStyle = "rgba(255, 255, 255, 0.92)";
  ctx.beginPath();
  ctx.ellipse(16, 11, 2.3, 3.3, 0, 0, Math.PI * 2);
  ctx.ellipse(22.5, 11, 2.3, 3.3, 0, 0, Math.PI * 2);
  ctx.fill();
  ctx.font = "700 11px -apple-system, BlinkMacSystemFont, sans-serif";
  ctx.textBaseline = "middle";
  ctx.fillText(appName, 33, 11);
  ctx.font = "500 10.5px -apple-system, BlinkMacSystemFont, sans-serif";
  ctx.fillStyle = "rgba(255, 255, 255, 0.78)";
  ctx.fillText("File   Edit   View   Window", 94, 11);
  ctx.fillText("14:32", SCREEN_W - 42, 11);

  const nw = 108, nh = 26, nx = (SCREEN_W - nw) * 0.5;
  ctx.fillStyle = "#000000";
  ctx.beginPath();
  ctx.moveTo(nx - 8, 0);
  ctx.quadraticCurveTo(nx, 0, nx, 8);
  ctx.lineTo(nx, nh - 8);
  ctx.quadraticCurveTo(nx, nh, nx + 9, nh);
  ctx.lineTo(nx + nw - 9, nh);
  ctx.quadraticCurveTo(nx + nw, nh, nx + nw, nh - 8);
  ctx.lineTo(nx + nw, 8);
  ctx.quadraticCurveTo(nx + nw, 0, nx + nw + 8, 0);
  ctx.closePath();
  ctx.fill();

  drawNotchEyes(ctx, lookX, lookY, activeMint);
}

export function drawDock(ctx) {
  const dw = 228, dh = 26, dx = (SCREEN_W - dw) * 0.5, dy = SCREEN_H - 33;
  ctx.fillStyle = "rgba(240, 246, 255, 0.24)";
  ctx.beginPath();
  ctx.roundRect(dx, dy, dw, dh, 9);
  ctx.fill();
  const cols = ["#2e8bff", "#30d158", "#5ac8fa", "#ff9f0a", "#ff453a", "#bf5af2", "#64d2ff", "#ffd60a"];
  for (let i = 0; i < cols.length; i++) {
    ctx.fillStyle = cols[i];
    ctx.beginPath();
    ctx.roundRect(dx + 12 + i * 26, dy + 4, 18, 18, 4.5);
    ctx.fill();
  }
}

function drawWindowShell(ctx, light, wx, wy, ww, wh) {
  ctx.fillStyle = light ? "rgba(248, 250, 253, 0.96)" : "rgba(18, 23, 32, 0.96)";
  ctx.beginPath();
  ctx.roundRect(wx, wy, ww, wh, 11);
  ctx.fill();
  ctx.strokeStyle = light ? "rgba(15, 23, 38, 0.14)" : "rgba(255, 255, 255, 0.14)";
  ctx.lineWidth = 1.2;
  ctx.stroke();

  ctx.fillStyle = light ? "rgba(232, 237, 244, 0.9)" : "rgba(26, 33, 46, 0.95)";
  ctx.beginPath();
  ctx.roundRect(wx, wy, ww, 28, [11, 11, 0, 0]);
  ctx.fill();

  const dots = ["#ff5f57", "#febc2e", "#28c840"];
  for (let i = 0; i < 3; i++) {
    ctx.fillStyle = dots[i];
    ctx.beginPath();
    ctx.arc(wx + 16 + i * 14, wy + 14, 4.4, 0, Math.PI * 2);
    ctx.fill();
  }
}

export function drawAppBody(ctx, profile, profileIdx, tNorm, sample, skipShell = false) {
  const wx = 42, wy = 38, ww = SCREEN_W - 84, wh = 318, sideW = 132;
  const ink = profile.light ? "#16202e" : "#e6eef8";
  const sub = profile.light ? "#64748b" : "#8a9bb2";

  if (!skipShell) {
    drawWindowShell(ctx, profile.light, wx, wy, ww, wh);
    ctx.fillStyle = profile.light ? "rgba(222, 229, 238, 0.55)" : "rgba(12, 16, 24, 0.65)";
    ctx.fillRect(wx + 1, wy + 28, sideW, wh - 29);

    for (let r = 0; r < 5; r++) {
      if (r === (profileIdx % 3)) {
        ctx.fillStyle = profile.light ? "rgba(46, 139, 255, 0.16)" : "rgba(77, 163, 255, 0.22)";
        ctx.beginPath();
        ctx.roundRect(wx + 10, wy + 40 + r * 36, sideW - 20, 28, 6);
        ctx.fill();
      }
      ctx.fillStyle = r === (profileIdx % 3) ? ink : sub;
      ctx.fillRect(wx + 18, wy + 50 + r * 36, sideW - 42 - (r % 2) * 18, 7);
    }
  }

  const cx0 = wx + sideW + 20, cw = ww - sideW - 38;
  if (profile.clip.endsWith("SteerTrackpad")) {
    ctx.fillStyle = profile.light ? "#e5eefb" : "#1d2d44";
    ctx.beginPath();
    ctx.roundRect(cx0, wy + 44, cw * 0.92, 46, 10);
    ctx.fill();
    const isMail = profile.app === "Mail";
    ctx.fillStyle = profile.light ? "#1c2b3d" : "#dceaff";
    ctx.font = "600 12px -apple-system, BlinkMacSystemFont, sans-serif";
    ctx.fillText(isMail ? "Jonas Berg: Could you send the signed Q4 deck?" : "Maya: Still on for 2:00 today?", cx0 + 14, wy + 67);

    const draftAmt = clamp((tNorm - 0.08) / 0.42, 0.15, 1);
    ctx.fillStyle = profile.light ? "#ffffff" : "#131b28";
    ctx.strokeStyle = tNorm < 0.28 ? "#34c759" : profile.light ? "rgba(30, 50, 80, 0.18)" : "rgba(140, 180, 230, 0.24)";
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.roundRect(cx0, wy + 108, cw, 118, 10);
    ctx.fill();
    ctx.stroke();

    const reply = isMail
      ? "Sent the signed Q4 deck to the shared folder just now."
      : "Running ten minutes late, see you at 2:10 at the usual spot.";
    const shown = reply.slice(0, Math.max(4, Math.floor(reply.length * draftAmt)));
    ctx.fillStyle = profile.light ? "#141d29" : "#e6f0fc";
    ctx.font = "500 13px -apple-system, BlinkMacSystemFont, sans-serif";
    ctx.fillText(shown.slice(0, 44), cx0 + 14, wy + 138);
    if (shown.length > 44) ctx.fillText(shown.slice(44).trimStart(), cx0 + 14, wy + 160);

    ctx.fillStyle = tNorm > 0.80 ? "#0062e6" : "#1d82ff";
    ctx.beginPath();
    ctx.roundRect(cx0 + cw - 92, wy + 244, 88, 30, 8);
    ctx.fill();
    ctx.fillStyle = "#ffffff";
    ctx.font = "700 12px -apple-system, BlinkMacSystemFont, sans-serif";
    ctx.fillText("Send ↵", cx0 + cw - 68, wy + 259);
  } else if (profile.clip.endsWith("SteerScreen")) {
    const dragShift = sample.kind === "screen" && tNorm >= 0.28 && tNorm <= 0.66
      ? clamp((sample.su - 0.34) * 260, -10, 128)
      : tNorm > 0.66 ? 116 : 0;

    for (let c = 0; c < 2; c++) {
      const bx = cx0 + (c === 0 ? dragShift : 0) + c * 195, by = wy + 52 + c * 8;
      ctx.fillStyle = profile.light ? "#eef4fb" : "#192536";
      ctx.strokeStyle = c === 0 && sample.sd < 0.03 ? "#2ee66b" : "rgba(120,145,175,0.28)";
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.roundRect(bx, by, 172, 108, 10);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = c === 0 ? "#2e8bff" : "#32d74b";
      ctx.fillRect(bx + 14, by + 20, 96, 10);
      ctx.fillStyle = sub;
      ctx.fillRect(bx + 14, by + 42, 134, 7);
      ctx.fillRect(bx + 14, by + 56, 110, 7);
    }

    ctx.fillStyle = tNorm > 0.74 ? "#28c840" : "#2e8bff";
    ctx.beginPath();
    ctx.roundRect(cx0 + 115, wy + 205, 148, 34, 9);
    ctx.fill();
    ctx.fillStyle = "#ffffff";
    ctx.font = "700 12px -apple-system, BlinkMacSystemFont, sans-serif";
    ctx.fillText(tNorm > 0.74 ? "Applied ✓" : "Apply Layout", cx0 + 148, wy + 222);
  } else {
    ctx.fillStyle = profile.light ? "#eef3fa" : "#1b2434";
    ctx.beginPath();
    ctx.roundRect(cx0, wy + 46, 210, 232, 10);
    ctx.fill();
    for (let slot = 0; slot < 4; slot++) {
      const sy = wy + 62 + slot * 52;
      ctx.fillStyle = slot === 1 && tNorm > 0.64 ? "rgba(46, 230, 107, 0.24)" : "rgba(46, 139, 255, 0.14)";
      ctx.beginPath();
      ctx.roundRect(cx0 + 12, sy, 186, 40, 7);
      ctx.fill();
      ctx.fillStyle = ink;
      ctx.fillRect(cx0 + 22, sy + 15, 118, 8);
    }

    const tx = cx0 + 222;
    ctx.fillStyle = profile.light ? "rgba(255, 255, 255, 0.94)" : "rgba(24, 32, 46, 0.95)";
    ctx.beginPath();
    ctx.roundRect(tx, wy + 46, 162, 152, 12);
    ctx.fill();
    ctx.fillStyle = profile.light ? "#141c26" : "#e8f0fa";
    ctx.font = "700 12px -apple-system, BlinkMacSystemFont, sans-serif";
    ctx.fillText("Today", tx + 14, wy + 66);
    const sources = ["Mail: Jonas Berg", "Messages: Maya", "Safari: Flight SK402"];
    for (let i = 0; i < 3; i++) {
      ctx.strokeStyle = i === 0 && tNorm > 0.68 ? "#28c840" : "#94a3b8";
      ctx.lineWidth = 1.6;
      ctx.beginPath();
      ctx.arc(tx + 20, wy + 94 + i * 32, 6, 0, Math.PI * 2);
      ctx.stroke();
      ctx.fillStyle = profile.light ? "#334155" : "#b8c7dc";
      ctx.font = "500 10px -apple-system, BlinkMacSystemFont, sans-serif";
      ctx.fillText(sources[i], tx + 33, wy + 94 + i * 32);
    }

    if (tNorm >= 0.10 && tNorm <= 0.68) {
      const prog = clamp((tNorm - 0.10) / 0.46, 0, 1);
      ctx.strokeStyle = "#2ee66b";
      ctx.lineWidth = 3;
      ctx.beginPath();
      ctx.ellipse(SCREEN_W * 0.5, SCREEN_H * 0.44, 92, 54, 0, -Math.PI * 0.5, -Math.PI * 0.5 + Math.PI * 2 * prog);
      ctx.stroke();
    }
  }
}

export function drawCursorAndTouch(ctx, sample) {
  const onScreen = sample.kind === "screen" || sample.kind === "hover";
  const px = onScreen ? sample.su * SCREEN_W : 185 + clamp(sample.pu, 0, 1) * 355;
  const py = onScreen ? (1 - sample.sv) * SCREEN_H : 92 + (1 - clamp(sample.pv, 0, 1)) * 225;
  const touching = onScreen ? sample.sd < 0.032 : sample.pd < 0.012;

  if (touching) {
    ctx.strokeStyle = "rgba(173, 250, 167, 0.95)";
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.arc(px, py, onScreen ? 15 : 11, 0, Math.PI * 2);
    ctx.stroke();
    ctx.fillStyle = "rgba(173, 250, 167, 0.26)";
    ctx.fill();
  }

  ctx.save();
  ctx.translate(px, py);
  ctx.fillStyle = "#0b0f17";
  ctx.strokeStyle = "#ffffff";
  ctx.lineWidth = 1.8;
  ctx.beginPath();
  ctx.moveTo(0, 0);
  ctx.lineTo(0, 17);
  ctx.lineTo(4.6, 13.2);
  ctx.lineTo(8.2, 20.5);
  ctx.lineTo(11.0, 19.0);
  ctx.lineTo(7.4, 11.8);
  ctx.lineTo(12.8, 11.8);
  ctx.closePath();
  ctx.fill();
  ctx.stroke();
  ctx.restore();
  return { px, py, touching };
}
