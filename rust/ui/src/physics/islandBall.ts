export interface Point {
  readonly x: number;
  readonly y: number;
}
export interface Rect extends Point {
  readonly width: number;
  readonly height: number;
}
export interface Display {
  readonly id: string;
  readonly frame: Rect;
  readonly work: Rect;
  readonly scale?: number;
  readonly primary?: boolean;
}
export type Edge = "left" | "right" | "top";
export interface Placement {
  readonly edge: Edge;
  readonly fraction: number;
  readonly screenID: string;
}

export const BALL_RADIUS = 22;
export const DRAG_PANEL_SIZE = 68;
export const GRAVITY = 2100;
export const AIR_DRAG = 0.22;
export const RESTITUTION = 0.6;
export const TANGENTIAL_FRICTION = 0.88;
export const FLOOR_FRICTION = 0.84;
export const THROW_MIN_SPEED = 160;
export const MAX_SPEED = 2800;
export const WALL_BOUNCE_MIN_SPEED = 820;
export const FLOOR_BOUNCE_MIN_SPEED = 420;
export const MAX_BOUNCES = 8;
export const MIN_FRACTION = 0.08;
export const MAX_FRACTION = 0.92;

export const clamp = (v: number, lo: number, hi: number): number =>
  Math.min(Math.max(v, lo), hi);
export const right = (r: Rect): number => r.x + r.width;
export const bottom = (r: Rect): number => r.y + r.height;

export function containing(p: Point, screens: readonly Display[]): Display {
  const first = screens[0];
  if (!first) {
    return {
      id: "primary",
      frame: { x: 0, y: 0, width: 1440, height: 900 },
      work: { x: 0, y: 0, width: 1440, height: 860 },
    };
  }
  const distance = ({ frame: r }: Display) =>
    Math.hypot(p.x - clamp(p.x, r.x, right(r)), p.y - clamp(p.y, r.y, bottom(r)));
  return screens.reduce((a, b) => (distance(a) <= distance(b) ? a : b), first);
}

export function hasAdjacentScreen(
  p: Point,
  edge: Edge | "bottom",
  s: Display,
  screens: readonly Display[],
): boolean {
  const a = s.frame;
  return screens.some(({ id, frame: b }) => {
    if (id === s.id) return false;
    if (edge === "left" || edge === "right") {
      return (
        Math.abs(edge === "left" ? right(b) - a.x : b.x - right(a)) <= 6 &&
        p.y >= b.y - 8 &&
        p.y <= bottom(b) + 8
      );
    }
    return (
      Math.abs(edge === "top" ? bottom(b) - a.y : b.y - bottom(a)) <= 6 &&
      p.x >= b.x - 8 &&
      p.x <= right(b) + 8
    );
  });
}

export function horizontalFraction(x: number, work: Rect): number {
  const raw = work.width > 0 ? (x - work.x) / work.width : 0.5;
  return clamp(raw, MIN_FRACTION, MAX_FRACTION);
}

export function verticalFraction(y: number, work: Rect): number {
  const raw = work.height > 0 ? (y - work.y) / work.height : 0.5;
  return clamp(raw, MIN_FRACTION, MAX_FRACTION);
}

export function nearerSide(p: Point, r: Rect): "left" | "right" {
  return p.x <= r.x + r.width / 2 ? "left" : "right";
}

function makePlacement(p: Point, edge: Edge, s: Display): Placement {
  return {
    edge,
    fraction: edge === "top" ? horizontalFraction(p.x, s.work) : verticalFraction(p.y, s.work),
    screenID: s.id,
  };
}

export function normalizePlacement(
  raw: { readonly edge: string; readonly fraction: number; readonly screenID: string },
  screenID: string,
): Placement {
  const frac = Number.isFinite(raw.fraction) ? clamp(raw.fraction, MIN_FRACTION, MAX_FRACTION) : 0.5;
  if (raw.edge === "notch") return { edge: "top", fraction: 0.5, screenID };
  if (raw.edge === "bottom") {
    return { edge: frac < 0.5 ? "left" : "right", fraction: MAX_FRACTION, screenID };
  }
  if (raw.edge === "left" || raw.edge === "right" || raw.edge === "top") {
    return { edge: raw.edge, fraction: frac, screenID };
  }
  return { edge: "top", fraction: 0.5, screenID };
}

export function latch(p: Point, s: Display): Placement {
  const f = s.frame;
  const dLeft = Math.abs(p.x - f.x);
  const dRight = Math.abs(right(f) - p.x);
  const dTop = Math.abs(p.y - f.y);
  const dBottom = Math.abs(bottom(s.work) - p.y);
  const edge: Edge =
    dTop < Math.min(dLeft, dRight) && dTop <= dBottom ? "top" : nearerSide(p, f);
  return makePlacement(p, edge, s);
}

export interface HoopGeometry {
  readonly screenID: string;
  readonly edge: "left" | "right";
  readonly board: Rect;
  readonly face: number;
  readonly back: number;
  readonly front: number;
  readonly rim: number;
  readonly panel: Rect;
}

export function makeHoop(s: Display, edge: "left" | "right"): HoopGeometry {
  const { frame, work } = s;
  const isRight = edge === "right";
  const cy = Math.max(work.y + 120, Math.min(bottom(work) - 130, work.y + work.height * 0.42));
  const board: Rect = {
    x: isRight ? right(frame) - 10 : frame.x,
    y: Math.round(cy - 56),
    width: 10,
    height: 112,
  };
  const face = isRight ? board.x : right(board);
  const back = face + (isRight ? -4 : 4);
  const front = back + (isRight ? -82 : 82);
  const rim = bottom(board) - 28;
  const panel: Rect = {
    x: Math.round(isRight ? right(frame) - 124 : frame.x),
    y: Math.round(Math.max(frame.y, Math.min(rim - 160, bottom(work) - 236))),
    width: 124,
    height: 236,
  };
  return { screenID: s.id, edge, board, face, back, front, rim, panel };
}

export interface BallImpact {
  readonly normal: Point;
  readonly intensity: number;
}

export interface BallStepResult {
  impact?: BallImpact;
  score?: boolean;
  land?: Placement;
  screen?: Display;
}

export class Ball {
  bounces = 0;
  scored = false;
  position: { x: number; y: number };
  velocity: { x: number; y: number };

  constructor(position: Point, velocity: Point) {
    this.position = { x: position.x, y: position.y };
    this.velocity = { x: velocity.x, y: velocity.y };
  }

  private collideHoop(h: HoopGeometry): BallImpact | undefined {
    const p = this.position;
    const v = this.velocity;
    const n = h.edge === "right" ? -1 : 1;
    if (
      p.y >= h.board.y - BALL_RADIUS * 0.4 &&
      p.y <= bottom(h.board) + BALL_RADIUS * 0.4 &&
      (p.x - h.face) * n < BALL_RADIUS &&
      (p.x - h.face) * n > -10 &&
      v.x * n < 0
    ) {
      const impact = Math.abs(v.x);
      p.x = h.face + n * BALL_RADIUS;
      v.x = n * impact * 0.72;
      v.y *= 0.92;
      return { normal: { x: n, y: 0 }, intensity: Math.min(1, impact / 1200) };
    }
    const minDist = BALL_RADIUS + 4.5;
    for (const x of [h.front, h.back]) {
      const dx = p.x - x;
      const dy = p.y - h.rim;
      const dist = Math.hypot(dx, dy);
      if (dist <= 0.001 || dist >= minDist) continue;
      const nx = dx / dist;
      const ny = dy / dist;
      const vn = v.x * nx + v.y * ny;
      p.x = x + nx * minDist;
      p.y = h.rim + ny * minDist;
      if (vn < 0) {
        v.x -= 1.58 * vn * nx;
        v.y -= 1.58 * vn * ny;
        return { normal: { x: nx, y: ny }, intensity: Math.min(1, -vn / 1100) };
      }
    }
    return undefined;
  }

  step(dt: number, screens: readonly Display[], hoop?: HoopGeometry | null): BallStepResult {
    if (screens.length === 0) return {};
    const p = this.position;
    const v = this.velocity;
    const h = clamp(dt, 0.001, 1 / 30) / 2;
    const result: BallStepResult = {};

    for (let i = 0; i < 2; i++) {
      const prev = { x: p.x, y: p.y };
      const drag = Math.max(0, 1 - AIR_DRAG * h);
      v.x *= drag;
      v.y = (v.y + GRAVITY * h) * drag;
      p.x += v.x * h;
      p.y += v.y * h;

      if (hoop) {
        result.impact = this.collideHoop(hoop) ?? result.impact;
        if (!this.scored && prev.y <= hoop.rim && p.y > hoop.rim) {
          const denom = p.y - prev.y;
          const t = denom > 0.0001 ? (hoop.rim - prev.y) / denom : 0.5;
          const crossX = prev.x + (p.x - prev.x) * t;
          const rimMinX = Math.min(hoop.front, hoop.back);
          const rimMaxX = Math.max(hoop.front, hoop.back);
          if (crossX >= rimMinX + 4 && crossX <= rimMaxX - 4) {
            this.scored = true;
            result.score = true;
            v.x *= 0.48;
            v.y = Math.min(v.y * 0.62, 460);
          }
        }
      }

      const s = containing(p, screens);
      const f = s.frame;
      const floor = bottom(s.work);
      const side =
        v.x < 0 && p.x - BALL_RADIUS <= f.x
          ? "left"
          : v.x > 0 && p.x + BALL_RADIUS >= right(f)
            ? "right"
            : null;
      const level =
        v.y < 0 && p.y - BALL_RADIUS <= f.y
          ? "top"
          : v.y > 0 && p.y + BALL_RADIUS >= floor
            ? "bottom"
            : null;
      const edge =
        side && !hasAdjacentScreen(p, side, s, screens)
          ? side
          : level && !hasAdjacentScreen(p, level, s, screens)
            ? level
            : null;
      if (!edge) continue;

      const horizontal = edge === "left" || edge === "right";
      const impact = Math.abs(horizontal ? v.x : v.y);
      const nearHoop =
        hoop !== undefined &&
        hoop !== null &&
        hoop.screenID === s.id &&
        hoop.edge === edge &&
        p.y >= hoop.board.y - BALL_RADIUS &&
        p.y <= bottom(hoop.board) + BALL_RADIUS;

      if (horizontal) {
        p.x = edge === "left" ? f.x + BALL_RADIUS : right(f) - BALL_RADIUS;
      } else {
        p.y = edge === "top" ? f.y + BALL_RADIUS : floor - BALL_RADIUS;
      }

      const minBounce = edge === "bottom" ? FLOOR_BOUNCE_MIN_SPEED : WALL_BOUNCE_MIN_SPEED;
      if (!nearHoop && (impact < minBounce || this.bounces >= MAX_BOUNCES)) {
        result.land = makePlacement(p, edge === "bottom" ? nearerSide(p, f) : edge, s);
        result.screen = s;
        break;
      }

      const n = edge === "left" || edge === "top" ? 1 : -1;
      if (horizontal) {
        v.x = n * impact * RESTITUTION;
        v.y *= TANGENTIAL_FRICTION;
      } else {
        v.y = n * impact * RESTITUTION;
        v.x *= edge === "bottom" ? FLOOR_FRICTION : TANGENTIAL_FRICTION;
      }
      this.bounces += 1;
      result.impact = {
        normal: { x: horizontal ? n : 0, y: horizontal ? 0 : n },
        intensity: Math.min(1, impact / 1400),
      };
    }
    return result;
  }
}

function insetRect(r: Rect, inset: number): Rect {
  return {
    x: r.x + inset,
    y: r.y + inset,
    width: Math.max(0, r.width - inset * 2),
    height: Math.max(0, r.height - inset * 2),
  };
}

function onPerimeter(r: Rect, p: Point): Point {
  const x = clamp(p.x, r.x, right(r));
  const y = clamp(p.y, r.y, bottom(r));
  const dL = x - r.x;
  const dR = right(r) - x;
  const dT = y - r.y;
  const dB = bottom(r) - y;
  const m = Math.min(dL, dR, dT, dB);
  if (m === dL) return { x: r.x, y };
  if (m === dR) return { x: right(r), y };
  if (m === dT) return { x, y: r.y };
  return { x, y: bottom(r) };
}

function perimeterParam(r: Rect, p: Point): number {
  const w = r.width;
  const h = r.height;
  if (Math.abs(p.y - r.y) <= 0.5) return clamp(p.x - r.x, 0, w);
  if (Math.abs(p.x - right(r)) <= 0.5) return w + clamp(p.y - r.y, 0, h);
  if (Math.abs(p.y - bottom(r)) <= 0.5) return w + h + clamp(right(r) - p.x, 0, w);
  return 2 * w + h + clamp(bottom(r) - p.y, 0, h);
}

function perimeterWalk(r: Rect, from: Point, to: Point): Point[] {
  const w = r.width;
  const h = r.height;
  const total = 2 * (w + h);
  if (total <= 0) return [to];
  const a = perimeterParam(r, from);
  const b = perimeterParam(r, to);
  const cw = (b - a + total) % total;
  const ccw = (a - b + total) % total;
  const corners: readonly { readonly d: number; readonly p: Point }[] = [
    { d: 0, p: { x: r.x, y: r.y } },
    { d: w, p: { x: right(r), y: r.y } },
    { d: w + h, p: { x: right(r), y: bottom(r) } },
    { d: 2 * w + h, p: { x: r.x, y: bottom(r) } },
  ];
  const pts: Point[] = [];
  if (cw <= ccw) {
    const passed = corners
      .map((c) => ({ dist: (c.d - a + total) % total, p: c.p }))
      .filter((c) => c.dist > 0.5 && c.dist < cw - 0.5)
      .sort((u, v) => u.dist - v.dist);
    for (const c of passed) pts.push(c.p);
  } else {
    const passed = corners
      .map((c) => ({ dist: (a - c.d + total) % total, p: c.p }))
      .filter((c) => c.dist > 0.5 && c.dist < ccw - 0.5)
      .sort((u, v) => u.dist - v.dist);
    for (const c of passed) pts.push(c.p);
  }
  pts.push(to);
  return pts;
}

function crossing(
  a: Rect,
  b: Rect,
  edge: Edge,
  near: Point,
  r: number,
): { readonly exit: Point; readonly entry: Point } | null {
  const ra = insetRect(a, r);
  const rb = insetRect(b, r);
  const toRight = Math.abs(right(a) - b.x) < 6;
  const toLeft = Math.abs(right(b) - a.x) < 6;
  const toDown = Math.abs(bottom(a) - b.y) < 6;
  const toUp = Math.abs(bottom(b) - a.y) < 6;
  const span = (lo: number, hi: number): [number, number] | null => {
    if (hi <= lo) return null;
    return hi - lo >= 2 * r ? [lo + r, hi - r] : [(lo + hi) / 2, (lo + hi) / 2];
  };
  if (toRight || toLeft) {
    const s = span(Math.max(a.y, b.y), Math.min(bottom(a), bottom(b)));
    if (s) {
      const y = s[0];
      return {
        exit: { x: toRight ? right(ra) : ra.x, y: clamp(y, ra.y, bottom(ra)) },
        entry: { x: toRight ? rb.x : right(rb), y: clamp(y, rb.y, bottom(rb)) },
      };
    }
  }
  if (toUp || toDown) {
    const s = span(Math.max(a.x, b.x), Math.min(right(a), right(b)));
    if (s) {
      const [lo, hi] = s;
      const x = edge === "right" || (edge !== "left" && near.x > (lo + hi) / 2) ? hi : lo;
      return {
        exit: { x: clamp(x, ra.x, right(ra)), y: toDown ? bottom(ra) : ra.y },
        entry: { x: clamp(x, rb.x, right(rb)), y: toDown ? rb.y : bottom(rb) },
      };
    }
  }
  return null;
}

export function edgePath(
  start: Point,
  end: Point,
  edge: Edge,
  frames: readonly Rect[],
  fromIndex: number,
  toIndex: number,
  inset = 22,
): Point[] {
  if (fromIndex < 0 || toIndex < 0 || fromIndex >= frames.length || toIndex >= frames.length) {
    return [start, end];
  }
  const prev = new Map<number, number>([[fromIndex, fromIndex]]);
  const queue = [fromIndex];
  while (queue.length > 0 && !prev.has(toIndex)) {
    const i = queue.shift();
    if (i === undefined) break;
    const fi = frames[i];
    if (!fi) continue;
    for (let j = 0; j < frames.length; j++) {
      const fj = frames[j];
      if (!fj || prev.has(j)) continue;
      if (crossing(fi, fj, edge, start, inset)) {
        prev.set(j, i);
        queue.push(j);
      }
    }
  }
  if (!prev.has(toIndex)) return [start, end];
  const chain: number[] = [toIndex];
  while (chain[0] !== fromIndex) {
    const p = prev.get(chain[0] ?? fromIndex);
    if (p === undefined) break;
    chain.unshift(p);
  }
  const firstFrame = frames[fromIndex];
  const lastFrame = frames[toIndex];
  if (!firstFrame || !lastFrame) return [start, end];

  let here = onPerimeter(insetRect(firstFrame, inset), start);
  const points: Point[] = [start, here];
  for (let k = 0; k < chain.length - 1; k++) {
    const aIdx = chain[k];
    const bIdx = chain[k + 1];
    if (aIdx === undefined || bIdx === undefined) continue;
    const fa = frames[aIdx];
    const fb = frames[bIdx];
    if (!fa || !fb) continue;
    const cross = crossing(fa, fb, edge, here, inset);
    if (!cross) return [start, end];
    points.push(...perimeterWalk(insetRect(fa, inset), here, cross.exit));
    points.push(cross.entry);
    here = cross.entry;
  }
  const rest = insetRect(lastFrame, inset);
  points.push(...perimeterWalk(rest, here, onPerimeter(rest, end)));
  points.push(end);
  return points;
}

export function nearestEdgeOnFrame(p: Point, f: Rect, horizontal: boolean): Edge {
  const sideEdge: Edge = p.x - f.x < right(f) - p.x ? "left" : "right";
  const sideDist = Math.min(p.x - f.x, right(f) - p.x);
  const topDist = Math.abs(p.y - f.y);
  if (Math.abs(sideDist - topDist) < 1) return horizontal ? "top" : sideEdge;
  return sideDist < topDist ? sideEdge : "top";
}
