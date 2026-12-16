import * as THREE from "./vendor/three.module.min.js";
import { buildCorridorSection } from "./corridor.js";

export const STOPS = { intro: 0, work: 0.25, about: 0.5, who: 0.75, last: 1 };

const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);
const lerp = (a, b, t) => a + (b - a) * t;
const smoothstep = (e0, e1, x) => {
  const t = clamp((x - e0) / (e1 - e0), 0, 1);
  return t * t * (3 - 2 * t);
};
const damp = (cur, target, lambda, dt) => lerp(cur, target, 1 - Math.exp(-lambda * dt));

const TERMINAL_LINES = [
  "friday@mac  listening  [audio_io ready]",
  "read_ui Mail -> e12 To  e14 Subject  e18 Body",
  "talk_key  right_option  tap -> zero-input draft",
  "capture  Messages  \"Still on for 2pm?\"",
  "memory.sqlite  local  query: maya usual cafe",
  "brief  morning  3 items  09:40 Mail  11:15 Calendar  13:05 Messages",
  "frame 16.6 ms  dpr 1.5  webgl2  60 fps",
  "writer  draft ready  zero typing  zero voice",
  "wake_word  on-device  phrase: Hey Friday",
  "chronicle  hourly summary  stored on this Mac",
  "list_open  Finder  Mail  Messages  Notes  Safari  Calendar",
  "activity.sqlite  local  retention 14d  private",
  "action  click Send -> Delivered  open Maps -> Usual Cafe",
  "mcp_server  friday_recent_activity  friday_wiki  ready",
];

function makeTerminalTexture() {
  const c = document.createElement("canvas");
  c.width = 2048;
  c.height = 2048;
  const ctx = c.getContext("2d");
  ctx.fillStyle = "#f7f8fa";
  ctx.fillRect(0, 0, c.width, c.height);

  ctx.strokeStyle = "rgba(24, 34, 48, 0.038)";
  ctx.lineWidth = 1.5;
  const step = 128;
  for (let x = 0; x <= c.width; x += step) {
    ctx.beginPath();
    ctx.moveTo(x, 0);
    ctx.lineTo(x, c.height);
    ctx.stroke();
  }
  for (let y = 0; y <= c.height; y += step) {
    ctx.beginPath();
    ctx.moveTo(0, y);
    ctx.lineTo(c.width, y);
    ctx.stroke();
  }

  ctx.font = "500 16px ui-monospace, SFMono-Regular, Menlo, Monaco, monospace";
  ctx.textBaseline = "top";
  const cols = [48, 720, 1390];
  for (let col = 0; col < cols.length; col++) {
    let y = 36 + col * 24;
    for (let block = 0; block < 7; block++) {
      for (let i = 0; i < TERMINAL_LINES.length; i++) {
        const line = TERMINAL_LINES[(i + block * 5 + col * 3) % TERMINAL_LINES.length];
        const shade = (i + block) % 3 === 0 ? "rgba(25, 34, 46, 0.16)" : "rgba(25, 34, 46, 0.095)";
        ctx.fillStyle = shade;
        ctx.fillText(line, cols[col], y);
        y += 24;
        if (y > c.height - 32) break;
      }
      y += 14;
    }
  }

  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = THREE.RepeatWrapping;
  tex.wrapT = THREE.RepeatWrapping;
  tex.repeat.set(1.3, 1.3);
  tex.anisotropy = 8;
  return tex;
}

function makeFallbackTexture(label = "FRIDAY") {
  const c = document.createElement("canvas");
  c.width = 512;
  c.height = 320;
  const ctx = c.getContext("2d");
  const g = ctx.createLinearGradient(0, 0, 512, 320);
  g.addColorStop(0, "#0f1722");
  g.addColorStop(1, "#1e2e42");
  ctx.fillStyle = g;
  ctx.fillRect(0, 0, 512, 320);
  ctx.fillStyle = "rgba(220, 238, 255, 0.7)";
  ctx.font = "600 28px ui-monospace, Menlo, monospace";
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.fillText(label.toUpperCase(), 256, 160);
  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

function makeTowerWindowTexture(seed) {
  const c = document.createElement("canvas");
  c.width = 512;
  c.height = 1024;
  const ctx = c.getContext("2d");

  ctx.fillStyle = "#0c1f33";
  ctx.fillRect(0, 0, 512, 1024);

  let s = seed * 9301 + 49297;
  const rnd = () => {
    s = (s * 16807) % 2147483647;
    return (s - 1) / 2147483646;
  };

  const cols = 4;
  const rows = 10;
  const padX = 14;
  const padY = 14;
  const cellW = (512 - padX * (cols + 1)) / cols;
  const cellH = (1024 - padY * (rows + 1)) / rows;

  for (let r = 0; r < rows; r++) {
    for (let col = 0; col < cols; col++) {
      const x = padX + col * (cellW + padX);
      const y = padY + r * (cellH + padY);
      const lit = rnd();

      ctx.fillStyle = "#06111e";
      ctx.fillRect(x - 3, y - 3, cellW + 6, cellH + 6);

      const barH = 16;
      ctx.fillStyle = lit > 0.48 ? "#2d5d8a" : "#152b42";
      ctx.fillRect(x, y, cellW, barH);

      const dotCols = ["#e86464", "#e8b454", "#54d682"];
      for (let d = 0; d < 3; d++) {
        ctx.fillStyle = lit > 0.4 ? dotCols[d] : "#243d57";
        ctx.beginPath();
        ctx.arc(x + 10 + d * 10, y + barH * 0.5, 3, 0, Math.PI * 2);
        ctx.fill();
      }

      if (lit > 0.68) {
        const g = ctx.createLinearGradient(x, y + barH, x, y + cellH);
        g.addColorStop(0, "#eaf7ff");
        g.addColorStop(1, "#8fd2ff");
        ctx.fillStyle = g;
        ctx.fillRect(x, y + barH, cellW, cellH - barH);
        ctx.fillStyle = "rgba(18, 52, 84, 0.24)";
        const lines = 2 + Math.floor(rnd() * 3);
        for (let l = 0; l < lines; l++) {
          ctx.fillRect(x + 10, y + barH + 10 + l * 13, cellW * (0.4 + rnd() * 0.4), 5);
        }
      } else if (lit > 0.36) {
        ctx.fillStyle = "#3572a8";
        ctx.fillRect(x, y + barH, cellW, cellH - barH);
        ctx.fillStyle = "rgba(195, 236, 255, 0.32)";
        ctx.fillRect(x + 8, y + barH + 10, cellW * 0.62, 7);
        ctx.fillRect(x + 8, y + barH + 24, cellW * 0.44, 7);
      } else {
        ctx.fillStyle = "#102438";
        ctx.fillRect(x, y + barH, cellW, cellH - barH);
      }
    }
  }

  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = THREE.RepeatWrapping;
  tex.wrapT = THREE.RepeatWrapping;
  tex.anisotropy = 4;
  return tex;
}

function makeNeonSignTexture(text, colorHex, glowHex, vertical = false) {
  const c = document.createElement("canvas");
  c.width = vertical ? 256 : 768;
  c.height = vertical ? 768 : 224;
  const ctx = c.getContext("2d");

  ctx.fillStyle = "#080b10";
  ctx.fillRect(0, 0, c.width, c.height);

  ctx.strokeStyle = "rgba(255,255,255,0.16)";
  ctx.lineWidth = 6;
  ctx.strokeRect(10, 10, c.width - 20, c.height - 20);

  ctx.save();
  ctx.shadowColor = glowHex;
  ctx.shadowBlur = 32;
  ctx.strokeStyle = colorHex;
  ctx.lineWidth = 7;
  ctx.strokeRect(20, 20, c.width - 40, c.height - 40);

  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.lineJoin = "round";

  if (vertical) {
    const chars = text.split("");
    const step = (c.height - 96) / Math.max(chars.length, 1);
    const fontSize = Math.min(82, Math.floor(step * 0.82));
    ctx.font = `700 ${fontSize}px ui-monospace, SFMono-Regular, Menlo, monospace`;
    chars.forEach((ch, idx) => {
      const cy = 54 + step * (idx + 0.5);
      ctx.shadowBlur = 36;
      ctx.shadowColor = glowHex;
      ctx.strokeStyle = colorHex;
      ctx.lineWidth = 10;
      ctx.strokeText(ch, c.width / 2, cy);
      ctx.shadowBlur = 10;
      ctx.fillStyle = "#ffffff";
      ctx.fillText(ch, c.width / 2, cy);
    });
  } else {
    const fontSize = text.length > 6 ? 94 : 114;
    ctx.font = `700 ${fontSize}px ui-monospace, SFMono-Regular, Menlo, monospace`;
    ctx.shadowBlur = 40;
    ctx.shadowColor = glowHex;
    ctx.strokeStyle = colorHex;
    ctx.lineWidth = 11;
    ctx.strokeText(text, c.width / 2, c.height / 2 + 4);
    ctx.shadowBlur = 12;
    ctx.fillStyle = "#ffffff";
    ctx.fillText(text, c.width / 2, c.height / 2 + 4);
  }
  ctx.restore();

  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.anisotropy = 4;
  return tex;
}

function makeCurvedScreenGeometry(w, h, segX = 28, segY = 18, bulge = 0.55) {
  const geo = new THREE.PlaneGeometry(w, h, segX, segY);
  const pos = geo.attributes.position;
  for (let i = 0; i < pos.count; i++) {
    const x = pos.getX(i);
    const y = pos.getY(i);
    const nx = x / (w * 0.5);
    const ny = y / (h * 0.5);
    const z = bulge * (1 - 0.65 * nx * nx - 0.35 * ny * ny);
    pos.setZ(i, z);
  }
  geo.computeVertexNormals();
  return geo;
}

function createFaceCanvasDriver() {
  const canvas = document.createElement("canvas");
  canvas.width = 160;
  canvas.height = 160;
  const ctx = canvas.getContext("2d");

  let localBlinkStart = -10;
  let localNextBlink = 2.4;
  const smoothLook = { x: 0, y: 0 };

  function paint(t, dt, pointerX, pointerY, reducedMotion) {
    const W = canvas.width;
    const H = canvas.height;
    ctx.clearRect(0, 0, W, H);
    ctx.fillStyle = "#000000";
    ctx.fillRect(0, 0, W, H);

    const cx = W * 0.5;
    const cy = H * 0.48;

    ctx.save();
    const headRx = W * 0.40;
    const headRy = H * 0.35;
    const grad = ctx.createRadialGradient(cx + 16, cy - 10, 6, cx, cy, headRx * 1.12);
    grad.addColorStop(0, "rgb(218, 0, 255)");
    grad.addColorStop(0.54, "rgb(156, 0, 255)");
    grad.addColorStop(0.82, "rgb(74, 0, 210)");
    grad.addColorStop(1, "rgb(0, 0, 0)");
    ctx.fillStyle = grad;
    ctx.beginPath();
    ctx.roundRect(cx - headRx, cy - headRy, headRx * 2, headRy * 2, headRy * 0.78);
    ctx.fill();

    const neckGrad = ctx.createLinearGradient(cx, cy + headRy * 0.62, cx, H);
    neckGrad.addColorStop(0, "rgb(112, 0, 210)");
    neckGrad.addColorStop(0.6, "rgb(48, 0, 140)");
    neckGrad.addColorStop(1, "rgb(0, 0, 0)");
    ctx.fillStyle = neckGrad;
    ctx.beginPath();
    ctx.moveTo(cx - headRx * 0.42, cy + headRy * 0.78);
    ctx.quadraticCurveTo(cx - headRx * 0.88, H * 0.9, cx - headRx * 1.12, H);
    ctx.lineTo(cx + headRx * 1.12, H);
    ctx.quadraticCurveTo(cx + headRx * 0.88, H * 0.9, cx + headRx * 0.42, cy + headRy * 0.78);
    ctx.closePath();
    ctx.fill();
    ctx.restore();

    const eyeW = 112;
    const eyeH = 74;
    if (!paint.eyeCanvas) {
      paint.eyeCanvas = document.createElement("canvas");
      paint.eyeCanvas.width = eyeW;
      paint.eyeCanvas.height = eyeH;
      paint.eyeCtx = paint.eyeCanvas.getContext("2d");
    }
    const ectx = paint.eyeCtx;
    ectx.clearRect(0, 0, eyeW, eyeH);

    const lookTarget = { x: clamp(pointerX, -1, 1), y: clamp(pointerY, -1, 1) };
    if (reducedMotion) {
      smoothLook.x = lookTarget.x;
      smoothLook.y = lookTarget.y;
    } else {
      smoothLook.x = damp(smoothLook.x, lookTarget.x, 10, dt);
      smoothLook.y = damp(smoothLook.y, lookTarget.y, 10, dt);
    }

    let open = 1;
    if (!reducedMotion) {
      if (t >= localNextBlink) {
        localBlinkStart = t;
        localNextBlink = t + 2.6 + ((Math.sin(t * 12.9898) * 43758.5453) % 1 + 1) * 1.4;
      }
      const e = t - localBlinkStart;
      if (e >= 0 && e < 0.16) open = 1 - Math.sin((e / 0.16) * Math.PI);
    }
    const ew = 24;
    const eh = 34 * Math.max(0.08, open);
    const gap = 16;
    const ecx = eyeW / 2 + smoothLook.x * 5;
    const ecy = eyeH / 2 + smoothLook.y * 4;
    for (let i = 0; i < 2; i++) {
      const ex = ecx + (i ? 1 : -1) * (gap + ew) * 0.5;
      ectx.save();
      ectx.fillStyle = "#ffffff";
      ectx.beginPath();
      ectx.ellipse(ex, ecy, ew * 0.5, eh * 0.5, 0, 0, Math.PI * 2);
      ectx.fill();
      if (open > 0.2) {
        ectx.clip();
        const pr = ew * 0.3;
        ectx.fillStyle = "#000000";
        ectx.beginPath();
        ectx.arc(ex + smoothLook.x * 5, ecy + smoothLook.y * 6, pr, 0, Math.PI * 2);
        ectx.fill();
      }
      ectx.restore();
    }

    const eyeImg = ectx.getImageData(0, 0, eyeW, eyeH);
    const dstX = Math.round(cx - eyeW * 0.5);
    const dstY = Math.round(cy - eyeH * 0.5);
    const baseImg = ctx.getImageData(dstX, dstY, eyeW, eyeH);
    const ed = eyeImg.data;
    const bd = baseImg.data;
    for (let i = 0; i < ed.length; i += 4) {
      const a = ed[i + 3];
      if (a > 24) {
        const lum = ed[i] / 255;
        if (lum > 0.4) {
          bd[i] = Math.min(255, Math.round(238 + lum * 17));
          bd[i + 1] = Math.round(lum * 255);
          bd[i + 2] = 255;
        } else {
          bd[i] = 28;
          bd[i + 1] = 0;
          bd[i + 2] = 255;
        }
      }
    }
    ctx.putImageData(baseImg, dstX, dstY);
  }

  paint(1.0, 1 / 60, 0, 0, true);
  const texture = new THREE.CanvasTexture(canvas);
  texture.minFilter = THREE.LinearFilter;
  texture.magFilter = THREE.LinearFilter;
  texture.generateMipmaps = false;

  return {
    texture,
    update(t, dt, pointerX, pointerY, reducedMotion) {
      paint(t, dt, pointerX, pointerY, reducedMotion);
      texture.needsUpdate = true;
    },
    dispose() {
      texture.dispose();
    },
  };
}

function buildIntroRoom(disposables) {
  const group = new THREE.Group();

  const roomGeo = new THREE.CylinderGeometry(18, 18, 42, 64, 1, true, Math.PI * 0.65, Math.PI * 1.7);
  const roomMat = new THREE.ShaderMaterial({
    side: THREE.BackSide,
    transparent: true,
    depthWrite: false,
    uniforms: {
      uWipe: { value: 0 },
      uOpen: { value: 0 },
      uTime: { value: 0 },
    },
    vertexShader: `
      varying vec2 vUv;
      void main() {
        vUv = uv;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
      }
    `,
    fragmentShader: `
      uniform float uWipe;
      uniform float uOpen;
      uniform float uTime;
      varying vec2 vUv;

      float gridLine(vec2 coord, float thickness) {
        vec2 g = abs(fract(coord - 0.5) - 0.5) / max(fwidth(coord), vec2(0.0005));
        float line = min(g.x, g.y);
        return 1.0 - smoothstep(thickness, thickness + 0.85, line);
      }

      void main() {
        vec2 majorUv = vec2(vUv.x * 42.0, vUv.y * 33.0);
        float major = gridLine(majorUv, 0.35);

        float dCenter = length((vUv - vec2(0.5, 0.5)) * vec2(2.6, 2.45));
        float subMask1 = smoothstep(0.95, 0.40, dCenter);
        float subMask2 = smoothstep(0.64, 0.22, dCenter);
        float sub1 = gridLine(majorUv * 2.0, 0.32) * subMask1;
        float sub2 = gridLine(majorUv * 4.0, 0.28) * subMask2;
        float lines = clamp(major * 0.68 + sub1 * 0.52 + sub2 * 0.42, 0.0, 1.0);

        float edgeFade = smoothstep(0.0, 0.09, vUv.y) * smoothstep(1.0, 0.91, vUv.y);
        lines *= edgeFade;

        vec3 darkCol = vec3(0.012, 0.014, 0.02) + vec3(0.86, 0.90, 0.96) * lines * 0.60;
        vec3 lightCol = vec3(0.968, 0.974, 0.985) - vec3(0.08) * lines;

        float wipeLine = smoothstep(uWipe - 0.06, uWipe + 0.06, 1.0 - vUv.y);
        vec3 col = mix(lightCol, darkCol, wipeLine);
        gl_FragColor = vec4(col, 1.0 - uOpen);
      }
    `,
  });
  const roomMesh = new THREE.Mesh(roomGeo, roomMat);
  roomMesh.position.set(0, 0, 5.5);
  group.add(roomMesh);
  disposables.push(roomGeo, roomMat);

  const floorGeo = new THREE.PlaneGeometry(34, 24, 1, 1);
  const floorMat = new THREE.ShaderMaterial({
    uniforms: {
      uWipe: { value: 0 },
    },
    vertexShader: `
      varying vec2 vUv;
      void main() {
        vUv = uv;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
      }
    `,
    fragmentShader: `
      uniform float uWipe;
      varying vec2 vUv;
      void main() {
        vec2 coord = vUv * vec2(28.0, 18.0);
        vec2 g = abs(fract(coord - 0.5) - 0.5) / max(fwidth(coord), vec2(0.0005));
        float line = 1.0 - smoothstep(0.35, 1.15, min(g.x, g.y));
        float fade = smoothstep(0.0, 0.25, vUv.y) * smoothstep(1.0, 0.15, vUv.y);
        vec3 darkCol = vec3(0.012, 0.014, 0.02) + vec3(0.80, 0.86, 0.92) * line * 0.48 * fade;
        vec3 lightCol = vec3(0.968, 0.974, 0.985) - vec3(0.06) * line * fade;
        vec3 col = mix(darkCol, lightCol, smoothstep(0.05, 0.95, uWipe));
        gl_FragColor = vec4(col, 1.0);
      }
    `,
  });
  const floorMesh = new THREE.Mesh(floorGeo, floorMat);
  floorMesh.rotation.x = -Math.PI * 0.5;
  floorMesh.position.set(0, -6.5, 2.0);
  group.add(floorMesh);
  disposables.push(floorGeo, floorMat);

  const faceDriver = createFaceCanvasDriver();
  const cols = 70;
  const rows = 70;
  const count = cols * rows;
  const boxGeo = new THREE.BoxGeometry(0.114, 0.114, 0.52);
  const instGeo = new THREE.InstancedBufferGeometry();
  instGeo.index = boxGeo.index;
  instGeo.attributes.position = boxGeo.attributes.position;
  instGeo.attributes.normal = boxGeo.attributes.normal;

  const gridUv = new Float32Array(count * 2);
  let idx = 0;
  for (let r = 0; r < rows; r++) {
    for (let c = 0; c < cols; c++) {
      gridUv[idx++] = (c + 0.5) / cols;
      gridUv[idx++] = 1.0 - (r + 0.5) / rows;
    }
  }
  instGeo.setAttribute("aGridUv", new THREE.InstancedBufferAttribute(gridUv, 2));
  const pushOffset = new THREE.InstancedBufferAttribute(new Float32Array(count * 3), 3);
  const pushState = new THREE.InstancedBufferAttribute(new Float32Array(count * 2), 2);
  for (let i = 0; i < count; i++) pushState.array[i * 2] = 1;
  pushOffset.setUsage(THREE.DynamicDrawUsage);
  pushState.setUsage(THREE.DynamicDrawUsage);
  instGeo.setAttribute("aPush", pushOffset);
  instGeo.setAttribute("aPushState", pushState);
  instGeo.instanceCount = count;
  boxGeo.dispose();

  const portraitMat = new THREE.ShaderMaterial({
    uniforms: {
      uFaceTex: { value: faceDriver.texture },
      uTime: { value: 0 },
      uDissolve: { value: 0 },
      uPointer: { value: new THREE.Vector2(0, 0) },
      uWave: { value: new THREE.Vector3(0, 0, 1) },
      uReveal: { value: 1 },
      uTurn: { value: 0 },
    },
    vertexShader: `
      attribute vec2 aGridUv;
      attribute vec3 aPush;
      attribute vec2 aPushState;
      uniform vec3 uWave;
      varying float vHeat;
      uniform sampler2D uFaceTex;
      uniform float uTime;
      uniform float uDissolve;
      uniform vec2 uPointer;
      uniform float uReveal;
      uniform float uTurn;

      varying vec3 vNormalW;
      varying float vRelief;
      varying float vEye;
      varying float vMask;
      varying vec2 vCellUv;

      float bayer4(vec2 p) {
        vec2 f = mod(floor(p), 4.0);
        int x = int(f.x);
        int y = int(f.y);
        int m = x + y * 4;
        if (m == 0) return 0.0 / 16.0;
        if (m == 1) return 8.0 / 16.0;
        if (m == 2) return 2.0 / 16.0;
        if (m == 3) return 10.0 / 16.0;
        if (m == 4) return 12.0 / 16.0;
        if (m == 5) return 4.0 / 16.0;
        if (m == 6) return 14.0 / 16.0;
        if (m == 7) return 6.0 / 16.0;
        if (m == 8) return 3.0 / 16.0;
        if (m == 9) return 11.0 / 16.0;
        if (m == 10) return 1.0 / 16.0;
        if (m == 11) return 9.0 / 16.0;
        if (m == 12) return 15.0 / 16.0;
        if (m == 13) return 7.0 / 16.0;
        if (m == 14) return 13.0 / 16.0;
        return 5.0 / 16.0;
      }

      void main() {
        vec4 s = texture2D(uFaceTex, aGridUv);
        float relief = s.r;
        float eye = s.g;
        float mask = s.b;

        float dither = bayer4(aGridUv * 70.0);
        float keep = step(dither * 0.88 + 0.08 + uDissolve * 0.95, mask);

        float sx = 10.2;
        float sy = 10.2;
        vec3 cellCenter = vec3((aGridUv.x - 0.5) * sx, (aGridUv.y - 0.5) * sy, relief * 2.65 + eye * 0.38);

        float front = uReveal * 8.0;
        float dist = length(cellCenter.xy - vec2(0.35, 0.5));
        float shown = smoothstep(front, front - 0.35, dist);
        float solid = keep * shown;
        cellCenter.z *= solid;

        float scaleXY = solid * mix(0.54, 1.04, clamp(relief * 1.15 + eye * 0.28, 0.0, 1.0));
        float scaleZ = solid * (0.42 + relief * 1.7 + eye * 0.52);

        vec3 localPos = position * vec3(scaleXY, scaleXY, scaleZ) * aPushState.x;
        vec2 fromWave = cellCenter.xy - uWave.xy;
        float waveDist = length(fromWave);
        float ring = smoothstep(4.6, 0.0, abs(waveDist - uWave.z * 36.0)) * (1.0 - uWave.z);
        vec3 worldPos = cellCenter + localPos + aPush + vec3(fromWave / max(waveDist, 0.0001) * ring * 0.3, ring * 0.35);
        vHeat = aPushState.y;

        float yaw = uPointer.x * 0.14 + uTurn;
        float pitch = uPointer.y * 0.09;
        float cy = cos(yaw), syaw = sin(yaw);
        float cp = cos(pitch), sp = sin(pitch);
        vec3 p1 = vec3(worldPos.x * cy + worldPos.z * syaw, worldPos.y, -worldPos.x * syaw + worldPos.z * cy);
        vec3 p2 = vec3(p1.x, p1.y * cp - p1.z * sp, p1.y * sp + p1.z * cp);

        float eps = 1.0 / 70.0;
        float rL = texture2D(uFaceTex, aGridUv - vec2(eps, 0.0)).r;
        float rR = texture2D(uFaceTex, aGridUv + vec2(eps, 0.0)).r;
        float rD = texture2D(uFaceTex, aGridUv - vec2(0.0, eps)).r;
        float rU = texture2D(uFaceTex, aGridUv + vec2(0.0, eps)).r;
        vec3 macroN = normalize(vec3((rL - rR) * 4.2, (rD - rU) * 4.2, 0.52));
        vec3 n = normalize(mix(normal, macroN, 0.65));

        vNormalW = normalize(mat3(modelMatrix) * n);
        vRelief = relief;
        vEye = eye;
        vMask = solid;
        vCellUv = aGridUv;

        gl_Position = projectionMatrix * modelViewMatrix * vec4(p2, 1.0);
      }
    `,
    fragmentShader: `
      varying vec3 vNormalW;
      varying float vRelief;
      varying float vEye;
      varying float vMask;
      varying vec2 vCellUv;
      varying float vHeat;

      void main() {
        if (vMask < 0.01) discard;
        vec3 n = normalize(vNormalW);

        vec3 keyDir = normalize(vec3(0.86, 0.22, 0.46));
        vec3 rimDir = normalize(vec3(-0.78, 0.15, 0.6));

        float key = max(dot(n, keyDir), 0.0);
        float keySide = smoothstep(0.28, 0.86, vCellUv.x);
        float rim = pow(max(dot(n, rimDir), 0.0), 3.4) * 0.16;

        vec3 shadowCol = vec3(0.018, 0.032, 0.056);
        vec3 midCol = vec3(0.16, 0.30, 0.46);
        vec3 keyCol = vec3(0.84, 0.94, 1.0);

        float shade = clamp(key * 0.72 + keySide * 0.42 - (1.0 - keySide) * 0.22, 0.0, 1.0);
        vec3 base = mix(shadowCol, midCol, smoothstep(0.05, 0.58, shade));
        base = mix(base, keyCol, pow(smoothstep(0.32, 1.0, shade), 1.45));
        base += vec3(0.28, 0.48, 0.72) * rim;
        base *= (0.34 + 0.78 * vRelief);

        vec3 eyeGlow = vec3(0.90, 0.98, 1.0) * (0.86 + 0.28 * keySide);
        vec3 col = mix(base, eyeGlow, smoothstep(0.18, 0.72, vEye));
        vec3 sheen = 0.5 + 0.5 * cos(6.2831853 * (vHeat * 0.9 + vCellUv.y * 2.0 + vec3(0.0, 0.33, 0.67)));
        vec3 hot = mix(vec3(0.10, 0.62, 0.74), sheen, 0.28) * (0.55 + 0.6 * vRelief);
        col = mix(col, hot, vHeat * 0.75 * (1.0 - smoothstep(0.18, 0.72, vEye) * 0.6));

        gl_FragColor = vec4(col, 1.0);
      }
    `,
  });

  const portraitMesh = new THREE.Mesh(instGeo, portraitMat);
  portraitMesh.frustumCulled = false;
  portraitMesh.position.set(0, 0.15, 0);
  group.add(portraitMesh);
  disposables.push(instGeo, portraitMat);

  return {
    group,
    faceDriver,
    roomMat,
    floorMat,
    portraitMat,
    portraitMesh,
    push: { cols, rows, count, offset: pushOffset, state: pushState },
  };
}

function buildWorkSection(screens, screenTextures, disposables) {
  const group = new THREE.Group();
  group.position.set(0, 0, -24);

  const termTex = makeTerminalTexture();
  disposables.push(termTex);

  const floorGeo = new THREE.PlaneGeometry(36, 15, 1, 1);
  const floorMat = new THREE.ShaderMaterial({
    uniforms: {
      uMap: { value: termTex },
    },
    vertexShader: `
      varying vec2 vUv;
      void main() {
        vUv = uv;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
      }
    `,
    fragmentShader: `
      uniform sampler2D uMap;
      varying vec2 vUv;
      void main() {
        vec3 texCol = texture2D(uMap, vUv * vec2(1.4, 1.1)).rgb;
        vec3 paper = vec3(0.968, 0.974, 0.982);
        float fadeBack = smoothstep(0.98, 0.42, vUv.y);
        float fadeLeft = smoothstep(0.14, 0.34, vUv.x);
        vec3 col = mix(paper, texCol, fadeBack * mix(0.45, 1.0, fadeLeft));
        gl_FragColor = vec4(col, 1.0);
      }
    `,
  });
  const floorMesh = new THREE.Mesh(floorGeo, floorMat);
  floorMesh.rotation.x = -Math.PI * 0.5;
  floorMesh.position.set(0, -3.55, 2.2);
  group.add(floorMesh);
  disposables.push(floorGeo, floorMat);

  const backGeo = new THREE.PlaneGeometry(80, 56);
  const backMat = new THREE.MeshBasicMaterial({ color: 0xf7f8fa });
  const backMesh = new THREE.Mesh(backGeo, backMat);
  backMesh.position.set(0, 4, -18);
  group.add(backMesh);
  disposables.push(backGeo, backMat);

  const carouselGroup = new THREE.Group();
  group.add(carouselGroup);

  const screenGeo = makeCurvedScreenGeometry(7.0, 4.38, 32, 20, 0.5);
  const bezelGeo = makeCurvedScreenGeometry(7.16, 4.54, 24, 16, 0.44);
  const bezelMat = new THREE.MeshBasicMaterial({ color: 0x10141a });
  disposables.push(screenGeo, bezelGeo, bezelMat);

  const screenCount = Math.max(screens.length, 1);
  const entries = [];
  for (let i = 0; i < screenCount; i++) {
    const holder = new THREE.Group();
    const tex = screenTextures[i]?.[0] || makeFallbackTexture(screens[i]?.id || `screen-${i + 1}`);

    const mat = new THREE.ShaderMaterial({
      uniforms: {
        uMap: { value: tex },
        uFocus: { value: i === 0 ? 1 : 0 },
      },
      vertexShader: `
        varying vec2 vUv;
        varying vec3 vNormalV;
        void main() {
          vUv = uv;
          vNormalV = normalize(normalMatrix * normal);
          gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
        }
      `,
      fragmentShader: `
        uniform sampler2D uMap;
        uniform float uFocus;
        varying vec2 vUv;
        varying vec3 vNormalV;
        void main() {
          vec3 texCol = texture2D(uMap, vUv).rgb;
          vec2 c = vUv * 2.0 - 1.0;
          float edge = 1.0 - 0.1 * dot(c, c);
          float fresnel = pow(1.0 - abs(vNormalV.z), 2.5) * 0.12;
          vec3 col = texCol * edge + vec3(0.86, 0.94, 1.0) * fresnel;
          col = mix(col * 0.94, col, uFocus);
          gl_FragColor = vec4(col, 1.0);
        }
      `,
    });

    const mesh = new THREE.Mesh(screenGeo, mat);
    const bezel = new THREE.Mesh(bezelGeo, bezelMat);
    bezel.position.z = -0.05;
    holder.add(bezel);
    holder.add(mesh);
    carouselGroup.add(holder);
    disposables.push(mat);

    entries.push({ holder, mat, mesh });
  }

  function layoutCarousel(carouselPos, aspect, time) {
    const isPortrait = aspect < 0.88;
    floorMesh.position.y = isPortrait ? -5.1 : -3.55;
    const count = entries.length;
    for (let i = 0; i < count; i++) {
      const delta = i - carouselPos;

      const { holder, mat } = entries[i];
      const absD = Math.abs(delta);
      const focus = clamp(1 - absD, 0, 1);
      mat.uniforms.uFocus.value = focus;

      if (isPortrait) {
        holder.scale.setScalar(0.76);
        holder.position.set(
          delta * 0.28,
          -delta * 4.45,
          -absD * 1.6 + Math.sin(time * 0.7 + i) * 0.04
        );
        holder.rotation.set(delta * 0.44, -delta * 0.1, delta * 0.05);
      } else {
        holder.scale.setScalar(1.0);
        holder.position.set(
          0.35 + delta * 5.55,
          -delta * 4.55 + Math.sin(time * 0.7 + i) * 0.04,
          -absD * 2.15
        );
        holder.rotation.set(delta * 0.28, -delta * 0.52, delta * 0.24);
      }
      holder.visible = absD < 1.85;
    }
  }

  return { group, layoutCarousel, entries, floorMesh, backMesh };
}

const CANYON_Z = -203.0;

function buildCanyonSection(lastCardTexture, disposables) {
  const group = new THREE.Group();
  group.position.set(0, 0, CANYON_Z);

  const texA = makeTowerWindowTexture(11);
  const texB = makeTowerWindowTexture(29);
  disposables.push(texA, texB);

  const towerMatA = new THREE.MeshStandardMaterial({
    map: texA,
    emissiveMap: texA,
    emissive: 0x8cd2ff,
    emissiveIntensity: 0.85,
    roughness: 0.48,
    metalness: 0.22,
    color: 0x457eb0,
  });
  const towerMatB = new THREE.MeshStandardMaterial({
    map: texB,
    emissiveMap: texB,
    emissive: 0x6cbcf2,
    emissiveIntensity: 0.72,
    roughness: 0.52,
    metalness: 0.22,
    color: 0x356996,
  });
  const frameMat = new THREE.MeshStandardMaterial({
    color: 0x122b44,
    roughness: 0.55,
    metalness: 0.3,
  });
  disposables.push(towerMatA, towerMatB, frameMat);

  const fold = { uTwist: { value: 0 }, uTwistOriginY: { value: 0.6 } };
  for (const mat of [towerMatA, towerMatB, frameMat]) {
    mat.onBeforeCompile = (shader) => {
      Object.assign(shader.uniforms, fold);
      shader.vertexShader = shader.vertexShader
        .replace("void main() {", `uniform float uTwist;
      uniform float uTwistOriginY;
      vec3 mirrorWarp(vec3 p) {
        float r = clamp((${CANYON_Z.toFixed(1)} - p.z) / 130.0, 0.0, 1.0) * uTwist;
        float c = cos(r * -3.14159265), s = sin(r * -3.14159265);
        vec2 m = vec2(p.y - uTwistOriginY, p.x * (1.0 - r * 0.35));
        vec2 t = vec2(c * m.x - s * m.y, s * m.x + c * m.y);
        return vec3(t.y, t.x + uTwistOriginY, p.z);
      }
      void main() {`)
        .replace("#include <project_vertex>", `vec4 mvPosition = vec4(transformed, 1.0);
      #ifdef USE_INSTANCING
        mvPosition = instanceMatrix * mvPosition;
      #endif
      mvPosition = modelMatrix * mvPosition;
      mvPosition.xyz = mirrorWarp(mvPosition.xyz);
      mvPosition = viewMatrix * mvPosition;
      gl_Position = projectionMatrix * mvPosition;`);
    };
  }

  const unitBox = new THREE.BoxGeometry(1, 1, 1, 2, 28, 4);
  disposables.push(unitBox);

  const countA = 46;
  const countB = 46;
  const countF = 56;
  const towersA = new THREE.InstancedMesh(unitBox, towerMatA, countA);
  const towersB = new THREE.InstancedMesh(unitBox, towerMatB, countB);
  const frames = new THREE.InstancedMesh(unitBox, frameMat, countF);
  const dummy = new THREE.Object3D();

  let seed = 4242;
  const rnd = () => {
    seed = (seed * 16807) % 2147483647;
    return (seed - 1) / 2147483646;
  };

  let ia = 0;
  let ib = 0;
  let ifr = 0;
  for (let row = 0; row < 23; row++) {
    const z = -row * 5.2;
    for (const side of [-1, 1]) {
      const dist = 8.4 + rnd() * 3.8;
      const w = 4.6 + rnd() * 4.2;
      const h = 26 + rnd() * 28;
      const d = 4.2 + rnd() * 3.2;
      const y = (rnd() - 0.5) * 10;

      dummy.position.set(side * (dist + w * 0.35), y, z);
      dummy.rotation.set(0, 0, 0);
      dummy.scale.set(w, h, d);
      dummy.updateMatrix();

      if ((row + (side > 0 ? 1 : 0)) % 2 === 0 && ia < countA) {
        towersA.setMatrixAt(ia++, dummy.matrix);
      } else if (ib < countB) {
        towersB.setMatrixAt(ib++, dummy.matrix);
      }

      if (ifr < countF && rnd() > 0.25) {
        dummy.position.set(side * (dist - 0.8), y + (rnd() - 0.5) * 9, z - 1.2);
        dummy.scale.set(2.2 + rnd() * 1.8, 0.55 + rnd() * 0.7, d * 1.15);
        dummy.updateMatrix();
        frames.setMatrixAt(ifr++, dummy.matrix);
      }
    }
  }
  towersA.count = ia;
  towersB.count = ib;
  frames.count = ifr;
  towersA.instanceMatrix.needsUpdate = true;
  towersB.instanceMatrix.needsUpdate = true;
  frames.instanceMatrix.needsUpdate = true;
  group.add(towersA, towersB, frames);

  const glowGeo = new THREE.PlaneGeometry(260, 260);
  const glowMat = new THREE.ShaderMaterial({
    transparent: true,
    depthWrite: false,
    uniforms: {
      uDarken: { value: 0 },
    },
    vertexShader: `
      varying vec2 vUv;
      void main() {
        vUv = uv;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
      }
    `,
    fragmentShader: `
      uniform float uDarken;
      varying vec2 vUv;
      void main() {
        vec2 c = (vUv - 0.5) * vec2(3.6, 2.2);
        float glow = exp(-dot(c, c) * 3.8);
        vec3 bright = vec3(0.54, 0.86, 1.0) * glow;
        vec3 dim = vec3(0.06, 0.16, 0.28) * glow;
        vec3 col = mix(bright, dim, uDarken);
        gl_FragColor = vec4(col, glow * mix(0.88, 0.36, uDarken));
      }
    `,
  });
  const glowPlane = new THREE.Mesh(glowGeo, glowMat);
  glowPlane.position.set(0, 0, -120);
  group.add(glowPlane);
  disposables.push(glowGeo, glowMat);

  const moteCount = 340;
  const motePositions = new Float32Array(moteCount * 3);
  const motePhases = new Float32Array(moteCount);
  for (let i = 0; i < moteCount; i++) {
    motePositions[i * 3] = (rnd() - 0.5) * 26;
    motePositions[i * 3 + 1] = (rnd() - 0.5) * 28;
    motePositions[i * 3 + 2] = -rnd() * 115;
    motePhases[i] = rnd() * Math.PI * 2;
  }
  const moteGeo = new THREE.BufferGeometry();
  moteGeo.setAttribute("position", new THREE.BufferAttribute(motePositions, 3));
  moteGeo.setAttribute("aPhase", new THREE.BufferAttribute(motePhases, 1));
  const moteMat = new THREE.ShaderMaterial({
    transparent: true,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
    uniforms: {
      uTime: { value: 0 },
      uPixelRatio: { value: 1 },
    },
    vertexShader: `
      attribute float aPhase;
      uniform float uTime;
      uniform float uPixelRatio;
      varying float vAlpha;
      void main() {
        vec3 p = position;
        p.y += sin(uTime * 0.35 + aPhase) * 1.1 + mod(uTime * 0.45 + aPhase * 3.0, 22.0) - 11.0;
        p.x += cos(uTime * 0.25 + aPhase * 1.7) * 0.5;
        vec4 mv = modelViewMatrix * vec4(p, 1.0);
        gl_PointSize = clamp((30.0 / max(-mv.z, 1.0)) * uPixelRatio, 1.5, 6.0);
        vAlpha = 0.4 + 0.55 * (0.5 + 0.5 * sin(uTime * 1.4 + aPhase * 4.0));
        gl_Position = projectionMatrix * mv;
      }
    `,
    fragmentShader: `
      varying float vAlpha;
      void main() {
        vec2 d = abs(gl_PointCoord - 0.5);
        float sq = 1.0 - smoothstep(0.28, 0.48, max(d.x, d.y));
        gl_FragColor = vec4(0.82, 0.95, 1.0, sq * vAlpha);
      }
    `,
  });
  const motes = new THREE.Points(moteGeo, moteMat);
  group.add(motes);
  disposables.push(moteGeo, moteMat);

  const cardGroup = new THREE.Group();
  const cardGeo = new THREE.PlaneGeometry(5.6, 3.5);
  const cardMat = new THREE.ShaderMaterial({
    fog: false,
    uniforms: {
      uMap: { value: lastCardTexture },
      uFill: { value: 0 },
      uDrift: { value: new THREE.Vector2(0, 0) },
      uShift: { value: 0 },
      uHide: { value: null },
    },
    vertexShader: `
      varying vec2 vUv;
      void main() {
        vUv = uv;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
      }
    `,
    fragmentShader: `
      uniform sampler2D uMap;
      uniform sampler2D uHide;
      uniform float uFill;
      uniform float uShift;
      uniform vec2 uDrift;
      varying vec2 vUv;
      void main() {
        vec2 fromCenter = vUv * 2.0 - 1.0;
        vec2 uv = (vUv - 0.5) * mix(1.0, 0.8, uFill) + 0.5 + (uDrift * (0.7 + 0.3 * dot(fromCenter, fromCenter)) + vec2(uShift, 0.0)) * uFill;
        vec3 col = texture2D(uMap, clamp(uv, 0.002, 0.998)).rgb;
        float lum = dot(col, vec3(0.299, 0.587, 0.114));
        vec3 mood = mix(vec3(lum), col, 1.3) * 1.7;
        vec2 c = vUv * 2.0 - 1.0;
        float innerVig = 1.0 - 0.4 * smoothstep(0.5, 1.6, dot(c, c));
        mood *= innerVig;
        gl_FragColor = vec4(mix(col, mood, uFill) * (1.0 - texture2D(uHide, vUv).r * uFill), 1.0);
      }
    `,
  });
  const cardMesh = new THREE.Mesh(cardGeo, cardMat);

  const GX = 192;
  const GY = 120;
  const cells = GX * GY;
  const scatterRest = new Float32Array(cells * 3);
  const scatterUv = new Float32Array(cells * 2);
  for (let j = 0; j < GY; j++) {
    for (let i = 0; i < GX; i++) {
      const k = j * GX + i;
      scatterUv[k * 2] = (i + 0.5) / GX;
      scatterUv[k * 2 + 1] = (j + 0.5) / GY;
      scatterRest[k * 3] = (scatterUv[k * 2] - 0.5) * 5.6;
      scatterRest[k * 3 + 1] = (scatterUv[k * 2 + 1] - 0.5) * 3.5;
      scatterRest[k * 3 + 2] = 0.02;
    }
  }
  const scatterGeo = new THREE.BufferGeometry();
  const scatterOffset = new THREE.BufferAttribute(new Float32Array(cells * 3), 3);
  const scatterLife = new THREE.BufferAttribute(new Float32Array(cells), 1);
  scatterOffset.setUsage(THREE.DynamicDrawUsage);
  scatterLife.setUsage(THREE.DynamicDrawUsage);
  scatterGeo.setAttribute("position", new THREE.BufferAttribute(scatterRest, 3));
  scatterGeo.setAttribute("aUv", new THREE.BufferAttribute(scatterUv, 2));
  scatterGeo.setAttribute("aOffset", scatterOffset);
  scatterGeo.setAttribute("aLife", scatterLife);
  const hideBytes = new Uint8Array(cells * 4);
  const hideTex = new THREE.DataTexture(hideBytes, GX, GY, THREE.RGBAFormat);
  hideTex.needsUpdate = true;
  cardMat.uniforms.uHide.value = hideTex;
  const scatterMat = new THREE.ShaderMaterial({
    transparent: true,
    depthTest: false,
    depthWrite: false,
    fog: false,
    uniforms: {
      uMap: { value: lastCardTexture },
      uFill: cardMat.uniforms.uFill,
      uDrift: cardMat.uniforms.uDrift,
      uShift: cardMat.uniforms.uShift,
      uPointSize: { value: 12 },
    },
    vertexShader: `
      attribute vec2 aUv;
      attribute vec3 aOffset;
      attribute float aLife;
      uniform float uPointSize;
      varying vec2 vUv;
      varying float vLife;
      void main() {
        vUv = aUv;
        vLife = aLife;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(position + aOffset, 1.0);
        gl_PointSize = aLife > 0.0 ? uPointSize * (1.0 + aLife * 0.4) : 0.0;
      }
    `,
    fragmentShader: `
      uniform sampler2D uMap;
      uniform float uFill;
      uniform float uShift;
      uniform vec2 uDrift;
      varying vec2 vUv;
      varying float vLife;
      void main() {
        float d = length(gl_PointCoord - 0.5);
        float alpha = smoothstep(0.0, 0.05, vLife) * (1.0 - smoothstep(0.95, 1.0, vLife)) * smoothstep(0.5, 0.2, d);
        if (alpha < 0.01) discard;
        vec2 fromCenter = vUv * 2.0 - 1.0;
        vec2 uv = (vUv - 0.5) * mix(1.0, 0.8, uFill) + 0.5 + (uDrift * (0.7 + 0.3 * dot(fromCenter, fromCenter)) + vec2(uShift, 0.0)) * uFill;
        vec3 col = texture2D(uMap, clamp(uv, 0.002, 0.998)).rgb;
        float lum = dot(col, vec3(0.299, 0.587, 0.114));
        vec3 mood = mix(vec3(lum), col, 1.3) * 1.7;
        gl_FragColor = vec4(mix(col, mood, uFill) * pow(1.0 + vLife * 6.0, 1.0 / 2.4), alpha);
      }
    `,
  });
  const scatterPoints = new THREE.Points(scatterGeo, scatterMat);
  scatterPoints.frustumCulled = false;
  scatterPoints.renderOrder = 5;
  disposables.push(scatterGeo, scatterMat, hideTex);
  const scatter = {
    GX,
    GY,
    cells,
    rest: scatterRest,
    offset: scatterOffset,
    life: scatterLife,
    velocity: new Float32Array(cells * 3),
    hide: new Float32Array(cells),
    hideBytes,
    hideTex,
    mat: scatterMat,
  };

  const borderGeo = new THREE.BoxGeometry(5.86, 3.76, 0.14);
  const borderMat = new THREE.MeshStandardMaterial({
    color: 0x182636,
    emissive: 0x224b72,
    emissiveIntensity: 0.48,
    roughness: 0.28,
    metalness: 0.42,
  });
  const borderMesh = new THREE.Mesh(borderGeo, borderMat);
  borderMesh.position.z = -0.09;
  cardGroup.add(borderMesh, cardMesh, scatterPoints);
  cardGroup.position.set(0.15, 0.05, -76);
  group.add(cardGroup);
  disposables.push(cardGeo, cardMat, borderGeo, borderMat);

  const canyonLight = new THREE.DirectionalLight(0x92d4ff, 2.1);
  canyonLight.position.set(4, 14, 10);
  group.add(canyonLight);

  return {
    group,
    glowMat,
    moteMat,
    cardGroup,
    cardMat,
    scatter,
    borderMesh,
    towerMatA,
    towerMatB,
    fold,
    canyonLight,
  };
}

function buildOpenGalleryScene(disposables) {
  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x060709);

  const starCount = 420;
  const starPos = new Float32Array(starCount * 3);
  const starSizes = new Float32Array(starCount);
  let s = 9001;
  const rnd = () => {
    s = (s * 16807) % 2147483647;
    return (s - 1) / 2147483646;
  };
  for (let i = 0; i < starCount; i++) {
    starPos[i * 3] = (rnd() - 0.5) * 44;
    starPos[i * 3 + 1] = (rnd() - 0.5) * 26;
    starPos[i * 3 + 2] = -3 - rnd() * 24;
    starSizes[i] = 1.4 + rnd() * 3.4;
  }
  const starGeo = new THREE.BufferGeometry();
  starGeo.setAttribute("position", new THREE.BufferAttribute(starPos, 3));
  starGeo.setAttribute("aSize", new THREE.BufferAttribute(starSizes, 1));
  const starMat = new THREE.ShaderMaterial({
    transparent: true,
    depthWrite: false,
    uniforms: {
      uTime: { value: 0 },
      uPixelRatio: { value: 1 },
    },
    vertexShader: `
      attribute float aSize;
      uniform float uTime;
      uniform float uPixelRatio;
      varying float vBright;
      void main() {
        vec3 p = position;
        p.x += sin(uTime * 0.14 + position.y * 0.5) * 0.18;
        p.y += cos(uTime * 0.12 + position.x * 0.4) * 0.14;
        vec4 mv = modelViewMatrix * vec4(p, 1.0);
        gl_PointSize = aSize * uPixelRatio;
        vBright = 0.45 + 0.55 * fract(sin(position.x * 12.9898 + position.y * 78.233) * 43758.5453);
        gl_Position = projectionMatrix * mv;
      }
    `,
    fragmentShader: `
      varying float vBright;
      void main() {
        vec2 d = gl_PointCoord - 0.5;
        float r = smoothstep(0.5, 0.12, length(d));
        gl_FragColor = vec4(vec3(0.88, 0.91, 0.96) * vBright, r * 0.85);
      }
    `,
  });
  const stars = new THREE.Points(starGeo, starMat);
  scene.add(stars);
  disposables.push(starGeo, starMat);

  const panelGroup = new THREE.Group();
  scene.add(panelGroup);

  const panelGeo = new THREE.PlaneGeometry(5.6, 3.5);
  const backingGeo = new THREE.PlaneGeometry(5.68, 3.58);
  const backingMat = new THREE.MeshBasicMaterial({ color: 0x050608 });
  disposables.push(panelGeo, backingGeo, backingMat);

  const slots = [];
  for (let i = 0; i < 5; i++) {
    const holder = new THREE.Group();
    const mat = new THREE.MeshBasicMaterial({ color: 0xffffff });
    const mesh = new THREE.Mesh(panelGeo, mat);
    const back = new THREE.Mesh(backingGeo, backingMat);
    back.position.z = -0.02;
    holder.add(back, mesh);
    panelGroup.add(holder);
    disposables.push(mat);
    slots.push({ holder, mat });
  }

  function updatePanels(textures, slidePos, aspect, openBlend) {
    const count = Math.max(textures.length, 1);
    const centerIdx = Math.round(slidePos);
    const isPortrait = aspect < 0.85;
    const scale = isPortrait ? 0.62 : 0.96;
    const spacingX = isPortrait ? 4.4 : 6.75;

    for (let sIdx = 0; sIdx < slots.length; sIdx++) {
      const slotIndex = centerIdx + (sIdx - 2);
      const offset = slotIndex - slidePos;
      const texIdx = ((slotIndex % count) + count) % count;
      const { holder, mat } = slots[sIdx];

      const nextMap = textures[texIdx] || null;
      if (mat.map !== nextMap) {
        mat.map = nextMap;
        mat.needsUpdate = true;
      }

      const absO = Math.abs(offset);
      const easeIn = smoothstep(0, 1, openBlend);
      holder.scale.setScalar(scale * (0.9 + 0.1 * easeIn));
      holder.position.set(
        offset * spacingX,
        0.18 + (1 - easeIn) * 0.4,
        -absO * 0.55
      );
      holder.rotation.set(0, -clamp(offset, -1.5, 1.5) * 0.18, 0);
      holder.visible = absO < 2.2;
    }
  }

  return { scene, starMat, updatePanels };
}

function buildPageScene(disposables) {
  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x040508);
  scene.fog = new THREE.FogExp2(0x040508, 0.032);

  const facadeGroup = new THREE.Group();
  facadeGroup.position.set(-2.6, 0.35, -14.2);
  facadeGroup.rotation.set(-0.07, 0.34, 0.02);
  scene.add(facadeGroup);

  const wallGeo = new THREE.BoxGeometry(24, 24, 2.2);
  const wallMat = new THREE.MeshStandardMaterial({
    color: 0x161b24,
    roughness: 0.78,
    metalness: 0.22,
  });
  const wall = new THREE.Mesh(wallGeo, wallMat);
  wall.position.set(0, 0, -1.3);
  facadeGroup.add(wall);
  disposables.push(wallGeo, wallMat);

  const bayGeo = new THREE.BoxGeometry(1.9, 2.5, 0.18);
  const bayMat = new THREE.MeshStandardMaterial({
    color: 0x1d2635,
    roughness: 0.45,
    metalness: 0.35,
  });
  const bays = new THREE.InstancedMesh(bayGeo, bayMat, 36);
  const dummy = new THREE.Object3D();
  let bi = 0;
  for (let r = 0; r < 6; r++) {
    for (let c = 0; c < 6; c++) {
      dummy.position.set(-8.5 + c * 3.4, -7.2 + r * 3.1, -0.14);
      dummy.updateMatrix();
      bays.setMatrixAt(bi++, dummy.matrix);
    }
  }
  bays.instanceMatrix.needsUpdate = true;
  facadeGroup.add(bays);
  disposables.push(bayGeo, bayMat);

  const signs = [
    { name: "MAIL", color: "#ff3b30", glow: "#ff2d20", x: -4.2, y: 4.3, z: 0.45, w: 4.8, h: 1.4, v: false },
    { name: "FINDER", color: "#2e8bff", glow: "#1c78ff", x: 1.2, y: 3.1, z: 0.65, w: 5.4, h: 1.5, v: false },
    { name: "NOTES", color: "#ffb830", glow: "#ff9f1a", x: -6.35, y: 1.4, z: 0.55, w: 1.45, h: 4.5, v: true },
    { name: "CALENDAR", color: "#2ee66b", glow: "#18cc55", x: -0.3, y: 0.8, z: 0.5, w: 6.2, h: 1.5, v: false },
    { name: "SAFARI", color: "#3296ff", glow: "#2480ff", x: -3.2, y: -1.6, z: 0.6, w: 5.2, h: 1.45, v: false },
    { name: "TERMINAL", color: "#34eb74", glow: "#1cd45c", x: 2.3, y: -1.2, z: 0.45, w: 6.0, h: 1.45, v: false },
    { name: "MUSIC", color: "#ff4248", glow: "#ff2430", x: -4.8, y: -3.6, z: 0.5, w: 4.8, h: 1.4, v: false },
    { name: "XCODE", color: "#ffad2e", glow: "#ff9514", x: 1.1, y: -3.4, z: 0.58, w: 4.8, h: 1.4, v: false },
  ];

  const signMaterials = [];
  const boxMat = new THREE.MeshStandardMaterial({ color: 0x0e1117, roughness: 0.68, metalness: 0.35 });
  disposables.push(boxMat);

  for (const s of signs) {
    const tex = makeNeonSignTexture(s.name, s.color, s.glow, s.v);
    disposables.push(tex);

    const frameGeo = new THREE.BoxGeometry(s.w + 0.16, s.h + 0.16, 0.36);
    const frame = new THREE.Mesh(frameGeo, boxMat);
    frame.position.set(s.x, s.y, s.z - 0.18);
    facadeGroup.add(frame);

    const faceGeo = new THREE.PlaneGeometry(s.w, s.h);
    const faceMat = new THREE.MeshBasicMaterial({
      map: tex,
      color: new THREE.Color(0x6c7482),
    });
    const face = new THREE.Mesh(faceGeo, faceMat);
    face.position.set(s.x, s.y, s.z + 0.02);
    facadeGroup.add(face);
    signMaterials.push({ mat: faceMat, phase: s.x * 1.3 + s.y * 0.7 });
    disposables.push(frameGeo, faceGeo, faceMat);
  }

  const amb = new THREE.AmbientLight(0x1f2838, 1.0);
  const key = new THREE.PointLight(0x3a82d6, 9.5, 24);
  key.position.set(-1.5, 2.5, -9.5);
  const warm = new THREE.PointLight(0xd94c2c, 7.5, 22);
  warm.position.set(-5.5, -2.5, -9.5);
  const green = new THREE.PointLight(0x28c864, 6.0, 20);
  green.position.set(1.5, -0.5, -9.5);
  scene.add(amb, key, warm, green);

  return { scene, facadeGroup, signMaterials };
}

function buildPostPass(disposables) {
  const postScene = new THREE.Scene();
  const postCam = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);

  const postGeo = new THREE.PlaneGeometry(2, 2);
  const postMat = new THREE.ShaderMaterial({
    depthTest: false,
    depthWrite: false,
    uniforms: {
      tDiffuse: { value: null },
      uResolution: { value: new THREE.Vector2(1440, 900) },
      uTime: { value: 0 },
      uDim: { value: 0 },
      uReduced: { value: 0 },
      uLightScene: { value: 0 },
      uTransitionBoost: { value: 0 },
      uPageDim: { value: 0 },
      uOpenDip: { value: 0 },
      uFish: { value: 0 },
      uCorridorCalm: { value: 0 },
    },
    vertexShader: `
      varying vec2 vUv;
      void main() {
        vUv = uv;
        gl_Position = vec4(position.xy, 0.0, 1.0);
      }
    `,
    fragmentShader: `
      uniform sampler2D tDiffuse;
      uniform vec2 uResolution;
      uniform float uTime;
      uniform float uDim;
      uniform float uReduced;
      uniform float uLightScene;
      uniform float uTransitionBoost;
      uniform float uPageDim;
      uniform float uOpenDip;
      uniform float uFish;
      uniform float uCorridorCalm;
      varying vec2 vUv;

      float hash12(vec2 p) {
        vec3 p3 = fract(vec3(p.xyx) * 0.1031);
        p3 += dot(p3, p3.yzx + 33.33);
        return fract((p3.x + p3.y) * p3.z);
      }

      float hash11(float p) {
        p = fract(p * 0.1031);
        p *= p + 33.33;
        p *= p + p;
        return fract(p);
      }

      void main() {
        float aspect = uResolution.x / max(uResolution.y, 1.0);
        vec2 fr = (vUv * 2.0 - 1.0) * vec2(aspect, 1.0);
        vec2 fa = fr * fr;
        vec2 centered = (fr - vec2((1.0 - fa.y) * fr.x, (1.0 - fa.x) * fr.y) * uFish * 1.2) / vec2(aspect, 1.0);
        float r2 = dot(centered, centered);

        float barrel = 0.022;
        vec2 bCentered = centered * (1.0 + barrel * r2) / (1.0 + barrel * 0.96);
        vec2 uv = clamp(bCentered * 0.5 + 0.5, 0.0, 1.0);

        vec2 px = (vUv - 0.5) * uResolution;
        vec2 halfRes = uResolution * 0.5;
        float cornerR = min(uResolution.x, uResolution.y) * 0.032;
        vec2 q = abs(px) - (halfRes - vec2(cornerR));
        float cornerDist = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - cornerR;
        float crtMask = 1.0 - smoothstep(-2.0, 2.0, cornerDist);

        float anim = 1.0 - uReduced;
        float t = uTime * anim;

        float bandCenter = 0.075 + 0.022 * sin(t * 0.68);
        float bandEnv = exp(-pow((uv.y - bandCenter) / 0.032, 2.0)) * anim * (1.0 - uCorridorCalm * 0.82);
        float fineWave = sin(uv.y * 210.0 + t * 22.0) * 0.0065
                       + sin(uv.y * 480.0 - t * 38.0) * 0.0032;
        float bandJitter = (hash12(vec2(floor(uv.y * 340.0), floor(t * 24.0))) - 0.5) * 0.020;
        float wobbleX = (fineWave + bandJitter) * (bandEnv + uTransitionBoost * 0.06 * anim);

        float lineId = floor(uv.y * 420.0);
        float lineJitter = (hash12(vec2(lineId, floor(t * 22.0))) - 0.5) * 0.0007 * anim;

        float tearBucket = floor(t * 10.0);
        float tearRow = floor(uv.y * 300.0);
        float tearRnd = hash12(vec2(tearRow, tearBucket));
        float tearOn = step(0.994 - uTransitionBoost * 0.012, tearRnd) * anim;
        float tearStart = hash11(tearRow * 1.7 + tearBucket * 3.1) * 0.76;
        float tearLen = 0.05 + hash11(tearRow * 2.9 + tearBucket) * 0.14;
        float tearMask = tearOn * step(tearStart, uv.x) * step(uv.x, tearStart + tearLen);
        float tearShift = tearMask * (hash11(tearRow + tearBucket * 7.3) - 0.5) * 0.022;

        vec2 sampleUv = clamp(vec2(uv.x + wobbleX + lineJitter + tearShift, uv.y), 0.001, 0.999);

        float chromaAmt = (0.00042 + 0.00065 * r2 + bandEnv * 0.0016 + uTransitionBoost * 0.0005);
        float rCh = texture2D(tDiffuse, clamp(sampleUv + vec2(chromaAmt, 0.0), 0.001, 0.999)).r;
        float gCh = texture2D(tDiffuse, sampleUv).g;
        float bCh = texture2D(tDiffuse, clamp(sampleUv - vec2(chromaAmt, 0.0), 0.001, 0.999)).b;
        vec3 col = vec3(rCh, gCh, bCh);

        vec3 bleedL = texture2D(tDiffuse, clamp(sampleUv - vec2(0.0022, 0.0), 0.001, 0.999)).rgb;
        vec3 bleedR = texture2D(tDiffuse, clamp(sampleUv + vec2(0.0022, 0.0), 0.001, 0.999)).rgb;
        vec3 bleed = (bleedL + bleedR) * 0.5;
        col = mix(col, max(col, bleed * 0.96), 0.16);
        col += (col - bleed) * 0.10;

        float scanCount = clamp(uResolution.y * 0.42, 240.0, 420.0);
        float scanWave = 0.5 + 0.5 * sin(uv.y * scanCount * 6.2831853);
        float scanDepth = mix(0.11, 0.04, uLightScene);
        col *= 1.0 - scanDepth * scanWave;

        float streakY = floor(uv.y * 360.0);
        float streakX = floor(uv.x * 48.0 + hash11(streakY + floor(t * 24.0)) * 9.0);
        float streakVal = hash12(vec2(streakX, streakY + floor(t * 26.0) * 13.0));
        float trackStreak = smoothstep(0.958, 0.996, streakVal) * bandEnv * 0.36;
        float tearFlash = tearMask * 0.14;
        col += vec3(0.88, 0.93, 0.98) * (trackStreak + tearFlash);

        float grain = (hash12(floor(vUv * uResolution * 0.75) + floor(t * 24.0) * 17.3) - 0.5);
        float grainAmp = (0.04 + uTransitionBoost * 0.048) * anim * mix(1.0, 0.45, uLightScene);
        col += vec3(grain * grainAmp);

        float cornerGlow = smoothstep(0.95, 1.98, r2);
        float vigAmt = mix(0.22, 0.04, uLightScene);
        col *= 1.0 - vigAmt * cornerGlow;

        col *= mix(1.0, 0.64, uPageDim);
        col *= 1.0 - uOpenDip * 0.85;

        if (uDim > 0.001) {
          float lum = dot(col, vec3(0.299, 0.587, 0.114));
          vec3 dimmed = mix(col, vec3(lum), 0.85) * 0.25;
          col = mix(col, dimmed, uDim);
        }

        col = clamp(col, 0.0, 1.0) * crtMask;
        gl_FragColor = vec4(col, 1.0);
      }
    `,
  });

  const quad = new THREE.Mesh(postGeo, postMat);
  postScene.add(quad);
  disposables.push(postGeo, postMat);

  return { postScene, postCam, postMat };
}

export function mountScene(canvas, options = {}) {
  const mode = options.mode === "page" ? "page" : "home";
  const screens = Array.isArray(options.screens) ? options.screens : [];
  const reducedMotion = Boolean(options.reducedMotion);

  const renderer = new THREE.WebGLRenderer({
    canvas,
    antialias: false,
    alpha: false,
    powerPreference: "high-performance",
  });
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.06;

  const disposables = [];
  const texLoader = new THREE.TextureLoader();

  let disposed = false;
  let rafId = 0;
  let dirty = true;
  let isVisible = true;
  let isDocHidden = typeof document !== "undefined" ? document.hidden : false;
  let lastNow = performance.now();
  let elapsed = 0;
  let lastFacePaint = -1;
  let entryStart = Infinity;

  let progress = 0;
  let activeScreen = 0;
  let carouselPos = 0;
  let openScreen = null;
  let lastOpenScreen = 0;
  let openBlend = 0;
  let openImageTarget = 0;
  let openImagePos = 0;
  let dimTarget = 0;
  let dimCurrent = 0;
  const pointerTarget = { x: 0, y: 0 };
  const pointer = { x: 0, y: 0 };

  let width = Math.max(canvas.clientWidth || window.innerWidth || 1440, 1);
  let height = Math.max(canvas.clientHeight || window.innerHeight || 900, 1);
  let dpr = Math.min(window.devicePixelRatio || 1, 1.5);

  const rt = new THREE.WebGLRenderTarget(Math.round(width * dpr), Math.round(height * dpr), {
    minFilter: THREE.LinearFilter,
    magFilter: THREE.LinearFilter,
    format: THREE.RGBAFormat,
  });
  disposables.push(rt);

  const post = buildPostPass(disposables);
  post.postMat.uniforms.tDiffuse.value = rt.texture;
  post.postMat.uniforms.uReduced.value = reducedMotion ? 1 : 0;
  post.postMat.uniforms.uPageDim.value = mode === "page" ? 1 : 0;

  const camera = new THREE.PerspectiveCamera(46, width / height, 0.1, 240);

  let homeScene = null;
  let intro = null;
  let work = null;
  let corridor = null;
  let canyon = null;
  let openGallery = null;
  let pageRig = null;
  let screenTextures = [];
  const screenVideos = [];

  function requestRender() {
    dirty = true;
    if (reducedMotion && !disposed && !rafId && isVisible && !isDocHidden) {
      rafId = requestAnimationFrame(tick);
    }
  }

  function syncVideos() {
    if (!screenVideos.length) return;
    const activeOpen = openBlend > 0.05 ? clamp(lastOpenScreen, 0, screenTextures.length - 1) : -1;
    const workVisible = activeOpen < 0 && work && work.group.visible;
    for (let i = 0; i < screenVideos.length; i++) {
      const sv = screenVideos[i];
      const shouldPlay =
        !isDocHidden &&
        isVisible &&
        (activeOpen >= 0 ? sv.screenIndex === activeOpen : workVisible && Boolean(work.entries[sv.screenIndex]?.holder.visible));
      if (shouldPlay) {
        if (sv.video.paused) sv.video.play().catch(() => {});
      } else if (!sv.video.paused) {
        sv.video.pause();
      }
    }
  }

  function warmWithVisibility(setup, camZ = 0) {
    if (!homeScene || disposed) return;
    const prevIntro = intro.group.visible;
    const prevWork = work.group.visible;
    const prevCorridor = corridor.group.visible;
    const prevCanyon = canyon.group.visible;
    const prevCard = canyon.cardGroup.visible;
    const prevBorder = canyon.borderMesh.visible;
    const prevCamZ = camera.position.z;
    const prevRT = renderer.getRenderTarget();
    setup();
    camera.position.set(0, 0, camZ);
    camera.lookAt(0, 0, camZ - 30);
    camera.updateMatrixWorld();
    rt.viewport.set(0, 0, 4, 4);
    renderer.setRenderTarget(rt);
    renderer.render(homeScene, camera);
    rt.viewport.set(0, 0, rt.width, rt.height);
    renderer.setRenderTarget(prevRT);
    camera.position.z = prevCamZ;
    intro.group.visible = prevIntro;
    work.group.visible = prevWork;
    corridor.group.visible = prevCorridor;
    canyon.group.visible = prevCanyon;
    canyon.cardGroup.visible = prevCard;
    canyon.borderMesh.visible = prevBorder;
  }

  if (mode === "home") {
    screenTextures = screens.map((s, sIdx) => {
      const imgs = Array.isArray(s.images) && s.images.length ? s.images : [""];
      return imgs.map((url, idx) => {
        if (idx === 0 && s.video && !reducedMotion) {
          const video = Object.assign(document.createElement("video"), { src: s.video, poster: url, muted: true, loop: true, playsInline: true, preload: "metadata" });
          screenVideos.push({ video, screenIndex: sIdx });
          const tex = new THREE.VideoTexture(video);
          tex.colorSpace = THREE.SRGBColorSpace;
          disposables.push(tex, { dispose() { video.pause(); video.removeAttribute("src"); video.load(); } });
          return tex;
        }
        if (!url) {
          const fb = makeFallbackTexture(s.id || `work-${idx + 1}`);
          disposables.push(fb);
          return fb;
        }
        const tex = texLoader.load(
          url,
          () => requestRender(),
          undefined,
          () => requestRender()
        );
        tex.colorSpace = THREE.SRGBColorSpace;
        tex.anisotropy = 4;
        disposables.push(tex);
        return tex;
      });
    });

    if (screenTextures.length === 0) {
      const fb = makeFallbackTexture("FRIDAY");
      disposables.push(fb);
      screenTextures.push([fb]);
    }

    homeScene = new THREE.Scene();
    homeScene.background = new THREE.Color(0x040507);
    homeScene.fog = new THREE.FogExp2(0x040507, 0.012);

    const amb = new THREE.AmbientLight(0x9ec0e6, 0.72);
    homeScene.add(amb);

    intro = buildIntroRoom(disposables);
    work = buildWorkSection(screens, screenTextures, disposables);
    corridor = buildCorridorSection(renderer, disposables, () => {
      warmWithVisibility(() => {
        intro.group.visible = false;
        work.group.visible = false;
        corridor.group.visible = true;
        canyon.group.visible = false;
      }, -78);
      warmWithVisibility(() => {
        intro.group.visible = false;
        work.group.visible = false;
        corridor.group.visible = true;
        canyon.group.visible = true;
        canyon.cardGroup.visible = true;
        canyon.borderMesh.visible = true;
      }, -235);
      requestRender();
    });
    const lastTexture = texLoader.load(new URL("./media/last.jpg", import.meta.url).href, () => requestRender());
    lastTexture.colorSpace = THREE.SRGBColorSpace;
    lastTexture.anisotropy = 4;
    disposables.push(lastTexture);
    canyon = buildCanyonSection(lastTexture, disposables);
    openGallery = buildOpenGalleryScene(disposables);

    homeScene.add(intro.group, work.group, corridor.group, canyon.group);

    warmWithVisibility(() => {
      intro.group.visible = true;
      work.group.visible = true;
      corridor.group.visible = false;
      canyon.group.visible = true;
      canyon.cardGroup.visible = true;
      canyon.borderMesh.visible = true;
    }, -235);
    const prevRT = renderer.getRenderTarget();
    rt.viewport.set(0, 0, 4, 4);
    renderer.setRenderTarget(rt);
    renderer.render(openGallery.scene, camera);
    rt.viewport.set(0, 0, rt.width, rt.height);
    renderer.setRenderTarget(prevRT);
  } else {
    pageRig = buildPageScene(disposables);
  }

  const bgColor = new THREE.Color();
  const cBlack = new THREE.Color(0x040507);
  const cWhite = new THREE.Color(0xf7f8fa);
  const cCorridor = new THREE.Color(0x04060a);
  const cCanyonBlue = new THREE.Color(0x216aa3);
  const cCanyonDark = new THREE.Color(0x071524);

  const camPos = new THREE.Vector3();
  const camLook = new THREE.Vector3();

  function updateSize() {
    width = Math.max(canvas.clientWidth || window.innerWidth || 1440, 1);
    height = Math.max(canvas.clientHeight || window.innerHeight || 900, 1);
    dpr = Math.min(window.devicePixelRatio || 1, 1.5);

    renderer.setPixelRatio(dpr);
    renderer.setSize(width, height, false);

    const bw = Math.max(Math.round(width * dpr), 1);
    const bh = Math.max(Math.round(height * dpr), 1);
    rt.setSize(bw, bh);

    const aspect = width / height;
    camera.aspect = aspect;
    camera.fov = aspect < 0.85 ? 58 : 46;
    camera.updateProjectionMatrix();

    post.postMat.uniforms.uResolution.value.set(bw, bh);
    if (canyon) canyon.moteMat.uniforms.uPixelRatio.value = dpr;
    if (openGallery) openGallery.starMat.uniforms.uPixelRatio.value = dpr;
    requestRender();
  }

  function updateHome(dt) {
    const aspect = width / height;
    const isPortrait = aspect < 0.85;
    const p = progress;

    const introZ = isPortrait ? 13.8 : 11.4;
    const workZ = isPortrait ? -13.0 : -13.6;
    const aboutZ = -78.0;
    const whoZ = CANYON_Z - 32.0;
    const cardFloatZ = CANYON_Z - 64.5;
    const cardWorldZ = CANYON_Z - 75.0;
    const tanHalfFov = Math.tan(THREE.MathUtils.degToRad(camera.fov * 0.5));
    const fillDist = Math.min(3.5 / (2 * tanHalfFov), 5.6 / (2 * tanHalfFov * Math.max(aspect, 0.4))) * 0.94;
    const lastZ = cardWorldZ + fillDist;

    let z;
    let y = 0;
    let x = 0;
    let roll = 0;
    let lookZ;
    let lookY = 0;

    if (p <= 0.25) {
      const k = smoothstep(0, 0.25, p);
      z = lerp(introZ, workZ, k);
      y = Math.sin(k * Math.PI) * 0.75;
      lookZ = z - 11.2;
    } else if (p <= 0.5) {
      const k = smoothstep(0.25, 0.5, p);
      z = lerp(workZ, aboutZ, k);
      y = lerp(0, -0.35, k);
      lookZ = z - 24;
      lookY = lerp(0, -1.0, k);
    } else if (p <= 0.75) {
      const k = smoothstep(0.5, 0.75, p);
      z = lerp(aboutZ, whoZ, k);
      y = lerp(-0.35, 0.6, k);
      roll = lerp(0, 0.52, smoothstep(0.26, 1.0, k));
      lookZ = z - 34;
      lookY = lerp(-1.0, -0.2, k);
    } else if (p <= 0.9) {
      const k = smoothstep(0.75, 0.9, p);
      z = lerp(whoZ, cardFloatZ, k);
      y = lerp(0.6, 0.05, k);
      roll = lerp(0.52, 0.22, k);
      lookZ = z - 16;
      lookY = lerp(-0.2, 0.05, k);
    } else {
      const k = smoothstep(0.9, 1.0, p);
      z = lerp(cardFloatZ, lastZ, k);
      y = lerp(0.05, 0, k);
      roll = lerp(0.22, 0, k);
      lookZ = cardWorldZ;
      lookY = 0;
    }

    const lastFill = smoothstep(0.9, 1.0, p);
    const parScale = (isPortrait ? 0.15 : 0.3) * (1 - lastFill * 0.85);
    x += pointer.x * parScale;
    y += pointer.y * (parScale * 0.55);

    camPos.set(x, y, z);
    camLook.set(pointer.x * 0.22 * (1 - lastFill), lookY + pointer.y * 0.14 * (1 - lastFill), lookZ);
    camera.position.copy(camPos);
    camera.lookAt(camLook);
    camera.rotation.z += roll;

    const wipe = smoothstep(0.04, 0.19, p);
    intro.roomMat.uniforms.uWipe.value = wipe;
    intro.roomMat.uniforms.uOpen.value = smoothstep(0.1, 0.15, p);
    intro.roomMat.uniforms.uTime.value = elapsed;
    intro.floorMat.uniforms.uWipe.value = wipe;
    intro.portraitMat.uniforms.uTime.value = elapsed;
    intro.portraitMat.uniforms.uDissolve.value = smoothstep(0.05, 0.18, p);
    intro.portraitMat.uniforms.uPointer.value.set(pointer.x, pointer.y);
    intro.portraitMesh.position.y = 0.15 + smoothstep(0, 0.2, p) * 2.2;
    const entry = elapsed - entryStart;
    const reveal = smoothstep(0.1, 0.55, entry);
    const turn = clamp((entry - 0.2) / 0.95, 0, 1);
    intro.portraitMat.uniforms.uReveal.value = reveal;
    intro.portraitMat.uniforms.uTurn.value = 0.8 * (1 - turn * turn * (3 - 2 * turn));

    if (p < 0.26 && (reducedMotion || elapsed - lastFacePaint >= 1 / 30 || lastFacePaint < 0)) {
      intro.faceDriver.update(elapsed, Math.max(dt, 1 / 60), pointer.x, pointer.y, reducedMotion);
      lastFacePaint = elapsed;
    }

    intro.group.visible = p < 0.22;
    work.group.visible = p > 0.05 && p < 0.39;
    corridor.group.visible = p > 0.27 && p < 0.74;
    canyon.group.visible = p > 0.54;

    if (work.group.visible) {
      work.layoutCarousel(carouselPos, aspect, reducedMotion ? 0 : elapsed);
    }

    if (corridor.group.visible) {
      corridor.update(elapsed, z - corridor.group.position.z, reducedMotion, aspect);
    }

    if (canyon.group.visible) {
      const darkBlend = smoothstep(0.76, 0.92, p);
      canyon.glowMat.uniforms.uDarken.value = darkBlend;
      const cityTravel = clamp((p - 0.56) / 0.34, 0, 1);
      canyon.fold.uTwist.value = (1 - Math.cos(clamp((cityTravel - 0.24) / 0.76, 0, 1) * Math.PI)) * 0.5;
      canyon.moteMat.uniforms.uTime.value = reducedMotion ? 1.5 : elapsed;
      canyon.towerMatA.emissiveIntensity = lerp(0.88, 0.38, darkBlend);
      canyon.towerMatB.emissiveIntensity = lerp(0.74, 0.3, darkBlend);
      canyon.canyonLight.intensity = lerp(2.1, 0.95, darkBlend);

      const rockT = reducedMotion ? 0 : elapsed;
      canyon.cardGroup.visible = p > 0.78;
      const cardReveal = smoothstep(0.8, 0.9, p);
      const floatScale = isPortrait ? 0.62 : 1.0;
      const cardScale = lerp(floatScale * (0.7 + 0.3 * cardReveal), 1.0, lastFill);
      canyon.cardGroup.scale.setScalar(cardScale);
      canyon.cardGroup.position.set(
        lerp(lerp(0.6, 0.15, cardReveal) + pointer.x * 0.18, 0, lastFill),
        lerp(lerp(-0.9, 0.05, cardReveal) + Math.sin(rockT * 0.9) * 0.12, 0, lastFill),
        lerp(-84.0, -75.0, cardReveal)
      );
      canyon.cardGroup.rotation.set(
        lerp(0.04 + Math.sin(rockT * 0.7) * 0.045, 0, lastFill),
        lerp(-0.16 + Math.cos(rockT * 0.55) * 0.075, 0, lastFill),
        lerp(-0.06 + Math.sin(rockT * 0.45) * 0.035, 0, lastFill)
      );
      canyon.borderMesh.visible = lastFill < 0.88;
      canyon.cardMat.uniforms.uFill.value = lastFill;
      const driftX = (reducedMotion ? 0 : Math.sin(elapsed * 0.28) * 0.012) + pointer.x * 0.052;
      const driftY = (reducedMotion ? 0 : Math.cos(elapsed * 0.22) * 0.009) - pointer.y * 0.04;
      canyon.cardMat.uniforms.uDrift.value.set(driftX, driftY);
      canyon.cardMat.uniforms.uShift.value = isPortrait ? -0.27 : 0;
    }

    let lightScene = 0;
    let fogDensity = 0.011;
    if (p <= 0.25) {
      bgColor.copy(cBlack).lerp(cWhite, wipe);
      lightScene = wipe;
      fogDensity = lerp(0.011, 0.002, wipe);
    } else if (p <= 0.5) {
      const k = smoothstep(0.27, 0.36, p);
      bgColor.copy(cWhite).lerp(cCorridor, k);
      lightScene = 1 - k;
      fogDensity = lerp(0.002, 0.0165, k);
    } else if (p <= 0.75) {
      const k = smoothstep(0.62, 0.74, p);
      bgColor.copy(cCorridor).lerp(cCanyonBlue, k);
      fogDensity = lerp(0.0165, 0.016, k);
    } else {
      const k = smoothstep(0.76, 0.92, p);
      bgColor.copy(cCanyonBlue).lerp(cCanyonDark, k);
      fogDensity = lerp(0.016, 0.024, k);
    }

    homeScene.background.copy(bgColor);
    homeScene.fog.color.copy(bgColor);
    homeScene.fog.density = fogDensity;

    const d0 = Math.abs(p - 0.125);
    const d1 = Math.abs(p - 0.375);
    const d2 = Math.abs(p - 0.625);
    const transBoost = Math.max(
      smoothstep(0.07, 0.0, d0),
      smoothstep(0.07, 0.0, d1),
      smoothstep(0.07, 0.0, d2)
    );

    post.postMat.uniforms.uLightScene.value = lightScene * (1 - openBlend);
    post.postMat.uniforms.uTransitionBoost.value = transBoost * (1 - openBlend);
    post.postMat.uniforms.uFish.value = (isPortrait ? 0.2 : 0.1) * (1 - lastFill) * (1 - openBlend);
    post.postMat.uniforms.uCorridorCalm.value = smoothstep(0.32, 0.40, p) * (1 - smoothstep(0.64, 0.72, p)) * (1 - openBlend);

    if (!reducedMotion) {
      camera.updateMatrixWorld();
      updatePortraitPush(dt, p);
      updateScatter(dt, lastFill, isPortrait);
    }
  }

  function updatePage() {
    const t = reducedMotion ? 0 : elapsed;
    camera.position.set(
      Math.sin(t * 0.16) * 0.42 + pointer.x * 0.55,
      Math.cos(t * 0.12) * 0.28 + pointer.y * 0.35,
      0
    );
    camera.lookAt(-1.7 + pointer.x * 0.2, 0.25 + pointer.y * 0.15, -14.2);

    for (let i = 0; i < pageRig.signMaterials.length; i++) {
      const sm = pageRig.signMaterials[i];
      const pulse = reducedMotion ? 0.44 : 0.41 + 0.05 * Math.sin(t * 1.4 + sm.phase);
      sm.mat.color.setRGB(pulse, pulse * 1.03, pulse * 1.08);
    }
    post.postMat.uniforms.uLightScene.value = 0;
    post.postMat.uniforms.uTransitionBoost.value = 0;
  }

  const raycaster = new THREE.Raycaster();
  const pointerNdc = new THREE.Vector2();
  const localRay = new THREE.Ray();
  const inverseWorld = new THREE.Matrix4();
  const localPlane = new THREE.Plane(new THREE.Vector3(0, 0, 1), 0);
  const localHit = new THREE.Vector3();
  let pointerSeen = false;

  function pointerOn(object, planeZ) {
    if (!pointerSeen) return null;
    object.updateWorldMatrix(true, false);
    pointerNdc.set(pointerTarget.x, -pointerTarget.y);
    raycaster.setFromCamera(pointerNdc, camera);
    localRay.copy(raycaster.ray).applyMatrix4(inverseWorld.copy(object.matrixWorld).invert());
    localPlane.constant = -planeZ;
    return localRay.intersectPlane(localPlane, localHit);
  }

  const PUSH_RADIUS = 1.25;
  const PUSH_LIMIT = 1.7;
  const PUSH_MIN_SPEED = 0.6;
  const pushVelocity = intro ? new Float32Array(intro.push.count * 3) : null;
  const pushWait = intro ? new Float32Array(intro.push.count) : null;
  const pushCursor = { x: 0, y: 0, px: 0, py: 0, vx: 0, vy: 0, tracking: false, inside: false };
  let pushMoving = 0;
  let waveTime = 2;

  function updatePortraitPush(dt, p) {
    const { cols, rows, count, offset, state } = intro.push;
    const hit = p < 0.1 && dt > 0 ? pointerOn(intro.portraitMesh, 1.3) : null;
    if (hit) {
      if (!pushCursor.tracking) {
        pushCursor.tracking = true;
        pushCursor.x = pushCursor.px = hit.x;
        pushCursor.y = pushCursor.py = hit.y;
      }
      const follow = 1 - Math.exp(-60 * dt);
      pushCursor.x += (hit.x - pushCursor.x) * follow;
      pushCursor.y += (hit.y - pushCursor.y) * follow;
      const dx = pushCursor.x - pushCursor.px;
      const dy = pushCursor.y - pushCursor.py;
      if (dx * dx + dy * dy > 1e-8) {
        pushCursor.vx = dx / dt;
        pushCursor.vy = dy / dt;
      } else {
        const fade = Math.exp(-15 * dt);
        pushCursor.vx *= fade;
        pushCursor.vy *= fade;
      }
      pushCursor.px = pushCursor.x;
      pushCursor.py = pushCursor.y;
      const inside = Math.hypot(hit.x, hit.y) < 4.6;
      if (inside && !pushCursor.inside) {
        waveTime = 0;
        intro.portraitMat.uniforms.uWave.value.set(hit.x, hit.y, 0);
      }
      pushCursor.inside = inside;
    } else {
      pushCursor.vx = pushCursor.vy = 0;
      pushCursor.tracking = pushCursor.inside = false;
    }
    waveTime += dt;
    const waveLeft = 1 - Math.min(waveTime / 1.5, 1);
    intro.portraitMat.uniforms.uWave.value.z = 1 - waveLeft * waveLeft;

    const cursorSpeed = Math.hypot(pushCursor.vx, pushCursor.vy);
    const speed = cursorSpeed * 0.5;
    const gate = smoothstep(0, 0.01, speed) * Math.min(speed, 2);
    if (gate <= 0 && pushMoving === 0) return;
    const dirX = cursorSpeed > 0 ? pushCursor.vx / cursorSpeed : 0;
    const dirY = cursorSpeed > 0 ? pushCursor.vy / cursorSpeed : 0;
    const coast = Math.exp(-0.85 * dt);
    const off = offset.array;
    const st = state.array;
    pushMoving = 0;
    for (let i = 0; i < count; i++) {
      const a = i * 3;
      const b = i * 2;
      if (pushWait[i] > 0) {
        pushWait[i] -= dt / 0.45;
        st[b] = 1 - Math.max(pushWait[i], 0);
        st[b + 1] = 0;
        pushMoving++;
        continue;
      }
      let vx = pushVelocity[a];
      let vy = pushVelocity[a + 1];
      if (gate > 0) {
        const cx = ((i % cols) + 0.5) / cols * 10.2 - 5.1 + off[a] - pushCursor.x;
        const cy = 5.1 - (Math.floor(i / cols) + 0.5) / rows * 10.2 + off[a + 1] - pushCursor.y;
        const reach = 1 - smoothstep(0, PUSH_RADIUS, Math.hypot(cx, cy));
        if (reach > 0) {
          vx += dirX * 30 * reach * gate * dt;
          vy += dirY * 30 * reach * gate * dt;
        }
      }
      const v = Math.hypot(vx, vy);
      const travelled = Math.hypot(off[a], off[a + 1]);
      if (v >= PUSH_MIN_SPEED || travelled > 0) {
        const kept = Math.max(v * coast, PUSH_MIN_SPEED) / Math.max(v, 1e-6);
        vx *= kept;
        vy *= kept;
        off[a] += vx * dt;
        off[a + 1] += vy * dt;
        const now = Math.hypot(off[a], off[a + 1]);
        if (now >= PUSH_LIMIT) {
          off[a] = off[a + 1] = vx = vy = 0;
          pushWait[i] = 1;
          st[b] = 0;
        } else {
          st[b] = 1 - smoothstep(PUSH_LIMIT * 0.5, PUSH_LIMIT, now);
        }
        st[b + 1] = Math.min(1, v / 2.2);
        pushMoving++;
      } else {
        vx *= coast;
        vy *= coast;
        st[b + 1] = 0;
      }
      pushVelocity[a] = vx;
      pushVelocity[a + 1] = vy;
    }
    offset.needsUpdate = true;
    state.needsUpdate = true;
  }

  const scatterLast = { x: 0, y: 0, sx: 0, sy: 0, tracking: false };
  let scatterAlive = 0;

  function updateScatter(dt, lastFill, isPortrait) {
    const s = canyon.scatter;
    const hit = lastFill > 0.6 && dt > 0 && openScreen === null ? pointerOn(canyon.cardGroup, 0.02) : null;
    if (!hit && scatterAlive === 0) {
      scatterLast.tracking = false;
      return;
    }
    const distance = camera.position.distanceTo(canyon.cardGroup.getWorldPosition(localHit.clone()));
    const tanHalf = Math.tan((camera.fov * Math.PI) / 360);
    const cardScale = canyon.cardGroup.scale.x;
    const halfHeight = (tanHalf * distance) / cardScale;
    const unit = halfHeight * 0.3;
    const radius = halfHeight * (isPortrait ? 0.252 : 0.42);
    s.mat.uniforms.uPointSize.value = ((5.6 / s.GX) * cardScale * (height * dpr)) / (2 * tanHalf * distance) * 1.7;

    let windX = 0;
    let windY = 0;
    if (hit) {
      if (scatterLast.tracking) {
        windX = (hit.x - scatterLast.x) / dt;
        windY = (hit.y - scatterLast.y) / dt;
      }
      scatterLast.x = hit.x;
      scatterLast.y = hit.y;
      scatterLast.tracking = true;
    } else {
      scatterLast.tracking = false;
    }

    const screenSpeed = Math.hypot(pointerTarget.x - scatterLast.sx, pointerTarget.y - scatterLast.sy) / dt;
    scatterLast.sx = pointerTarget.x;
    scatterLast.sy = pointerTarget.y;
    const moving = smoothstep(0.08, 0.6, screenSpeed);
    const { rest, velocity, hide, hideBytes } = s;
    const off = s.offset.array;
    const life = s.life.array;
    const scale = 0.57 / unit;
    const t = elapsed;
    const soft = 0.48 * unit;
    const hideRate = 1 - Math.exp(-20 * dt);
    scatterAlive = 0;
    for (let i = 0; i < s.cells; i++) {
      const a = i * 3;
      const x = rest[a] + off[a];
      const y = rest[a + 1] + off[a + 1];
      const strength = hit && moving > 0 ? (1 - smoothstep(0, radius, Math.hypot(x - hit.x, y - hit.y))) * moving : 0;
      const shown = life[i] > 0 ? 1 : 0;
      if (hide[i] !== shown) {
        hide[i] += (shown - hide[i]) * hideRate;
        if (Math.abs(shown - hide[i]) < 0.02) hide[i] = shown;
        hideBytes[i * 4] = hide[i] * 255;
        scatterAlive++;
      }
      if (strength <= 0 && life[i] === 0) continue;
      scatterAlive++;
      let vx = velocity[a];
      let vy = velocity[a + 1];
      let vz = velocity[a + 2];
      const before = Math.hypot(vx, vy, vz);
      const fromAxis = Math.max(Math.hypot(x, y), soft);
      const z = off[a + 2];
      const turn = (Math.sin(y * scale + t * 1.3) + Math.cos(z * scale - t * 0.9 + x * scale * 0.5)) * 2.9;
      vx += ((-x / fromAxis) * 7.9 * unit * strength + windX * strength * 8.1 - vy * turn - vx * 2.5) * dt;
      vy += ((-y / fromAxis) * 7.9 * unit * strength + windY * strength * 8.1 + vx * turn - vy * 2.5) * dt;
      vz += (Math.sin((x + y) * scale + t * 0.7) * Math.hypot(vx, vy) * 0.6 - vz * 2.5) * dt;
      off[a] += vx * dt;
      off[a + 1] += vy * dt;
      off[a + 2] += vz * dt;
      const after = Math.hypot(vx, vy, vz);
      const travelled = Math.hypot(off[a], off[a + 1], off[a + 2]);
      const settled = after < 0.1 * unit && after < before && travelled > 0.001 * unit;
      if (life[i] >= 0.95 || travelled / unit >= 0.95 || settled) {
        life[i] = Math.max(life[i], 0.95) + (dt * 0.05) / 0.3;
        if (life[i] >= 1) {
          life[i] = off[a] = off[a + 1] = off[a + 2] = vx = vy = vz = 0;
        }
      } else if (after < 0.1 * unit && after < before) {
        life[i] = off[a] = off[a + 1] = off[a + 2] = vx = vy = vz = 0;
      } else {
        life[i] = Math.max(travelled / unit, 0.0001);
      }
      velocity[a] = vx;
      velocity[a + 1] = vy;
      velocity[a + 2] = vz;
    }
    s.offset.needsUpdate = true;
    s.life.needsUpdate = true;
    s.hideTex.needsUpdate = true;
  }

  let resolveReady;
  const ready = new Promise((res) => {
    resolveReady = res;
  });
  let readyResolved = false;

  function renderFrame(dt) {
    if (reducedMotion) {
      carouselPos = activeScreen;
      openBlend = openScreen !== null ? 1 : 0;
      openImagePos = openImageTarget;
      dimCurrent = dimTarget;
      pointer.x = pointerTarget.x;
      pointer.y = pointerTarget.y;
    } else {
      carouselPos = damp(carouselPos, activeScreen, 8.5, dt);
      openBlend = damp(openBlend, openScreen !== null ? 1 : 0, 10, dt);
      openImagePos = damp(openImagePos, openImageTarget, 9.5, dt);
      dimCurrent = damp(dimCurrent, dimTarget, 9, dt);
      pointer.x = damp(pointer.x, pointerTarget.x, 5, dt);
      pointer.y = damp(pointer.y, pointerTarget.y, 5, dt);
    }

    post.postMat.uniforms.uTime.value = elapsed;
    post.postMat.uniforms.uDim.value = dimCurrent;
    post.postMat.uniforms.uOpenDip.value = Math.sin(clamp(openBlend, 0, 1) * Math.PI);

    renderer.setRenderTarget(rt);

    if (mode === "page") {
      updatePage();
      renderer.render(pageRig.scene, camera);
    } else if (openBlend > 0.5) {
      const aspect = width / height;
      const idx = clamp(lastOpenScreen, 0, screenTextures.length - 1);
      camera.position.set(pointer.x * 0.3, pointer.y * 0.18, 10.6);
      camera.lookAt(0, 0, 0);
      camera.rotation.z = 0;
      openGallery.starMat.uniforms.uTime.value = reducedMotion ? 0 : elapsed;
      openGallery.updatePanels(screenTextures[idx], openImagePos, aspect, openBlend);
      post.postMat.uniforms.uLightScene.value = 0;
      post.postMat.uniforms.uTransitionBoost.value = (1 - openBlend) * 0.6;
      renderer.render(openGallery.scene, camera);
      syncVideos();
    } else {
      updateHome(dt);
      if (openBlend > 0.01) {
        post.postMat.uniforms.uTransitionBoost.value = Math.max(
          post.postMat.uniforms.uTransitionBoost.value,
          openBlend * 0.6
        );
      }
      renderer.render(homeScene, camera);
      syncVideos();
    }

    renderer.setRenderTarget(null);
    renderer.render(post.postScene, post.postCam);

    if (!readyResolved) {
      readyResolved = true;
      resolveReady();
    }
  }

  function tick(now) {
    rafId = 0;
    if (disposed || !isVisible || isDocHidden) return;

    const dt = clamp((now - lastNow) / 1000, 0.001, 0.05);
    lastNow = now;
    if (!reducedMotion) {
      elapsed += dt;
    }

    if (!reducedMotion || dirty) {
      dirty = false;
      renderFrame(dt);
    }

    if (!reducedMotion) {
      rafId = requestAnimationFrame(tick);
    }
  }

  function startLoop() {
    if (disposed || rafId || !isVisible || isDocHidden) return;
    lastNow = performance.now();
    rafId = requestAnimationFrame(tick);
  }

  function stopLoop() {
    if (rafId) {
      cancelAnimationFrame(rafId);
      rafId = 0;
    }
  }

  const onVisibility = () => {
    isDocHidden = document.hidden;
    if (isDocHidden) {
      stopLoop();
      syncVideos();
    } else {
      dirty = true;
      startLoop();
    }
  };
  document.addEventListener("visibilitychange", onVisibility);

  let io = null;
  if (typeof IntersectionObserver !== "undefined") {
    io = new IntersectionObserver(
      (entries) => {
        const entry = entries[0];
        isVisible = entry ? entry.isIntersecting : true;
        if (isVisible) {
          dirty = true;
          startLoop();
        } else {
          stopLoop();
        }
      },
      { threshold: 0 }
    );
    io.observe(canvas);
  }

  updateSize();
  renderFrame(1 / 60);
  if (!reducedMotion) {
    startLoop();
  }

  return {
    ready,
    corridorReady: corridor ? corridor.ready : Promise.resolve(),
    enter() {
      entryStart = reducedMotion ? elapsed - 99 : elapsed;
      requestRender();
    },
    setProgress(p) {
      if (mode === "page") return;
      progress = clamp(Number(p) || 0, 0, 1);
      requestRender();
    },
    setActiveScreen(i) {
      const maxIdx = Math.max(screens.length - 1, 0);
      activeScreen = clamp(Number(i) || 0, 0, maxIdx);
      requestRender();
    },
    setOpenScreen(i) {
      if (i === null || i === undefined) {
        openScreen = null;
      } else {
        const maxIdx = Math.max(screens.length - 1, 0);
        const clamped = clamp(Math.round(Number(i) || 0), 0, maxIdx);
        openScreen = clamped;
        lastOpenScreen = clamped;
        openImageTarget = 0;
        if (reducedMotion || openBlend < 0.05) {
          openImagePos = 0;
        }
      }
      requestRender();
    },
    setOpenImage(i) {
      const idx = clamp(lastOpenScreen, 0, Math.max(screenTextures.length - 1, 0));
      const len = Math.max(screenTextures[idx]?.length || 1, 1);
      openImageTarget = ((Math.round(Number(i) || 0) % len) + len) % len;
      requestRender();
    },
    setDim(on) {
      dimTarget = on ? 1 : 0;
      requestRender();
    },
    setPointer(x, y) {
      pointerSeen = true;
      pointerTarget.x = clamp(Number(x) || 0, -1, 1);
      pointerTarget.y = clamp(Number(y) || 0, -1, 1);
      requestRender();
    },
    resize() {
      updateSize();
    },
    dispose() {
      if (disposed) return;
      disposed = true;
      stopLoop();
      document.removeEventListener("visibilitychange", onVisibility);
      if (io) io.disconnect();
      if (intro) intro.faceDriver.dispose();
      for (const item of disposables) {
        if (item && typeof item.dispose === "function") item.dispose();
      }
      renderer.dispose();
    },
  };
}
