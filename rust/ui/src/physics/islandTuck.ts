import type { Edge, Point, Rect } from "./islandBall";

export const TUCK_CONSTANTS = {
  anticipationKick: -3.8,
  tuckTarget: 1.16,
  tuckPull: 48.0,
  tuckDamping: 5.0,
  pulseKick: -2.2,
  pulsePull: 68.0,
  pulseApex: 0.85,
  pulseReturnVelocity: -4.2,
  popInitialVelocity: -4.6,
  popDuration: 0.36,
  popBounce: 0.5,
  edgeOvershootPad: 18,
} as const;

const POP_OMEGA = (2 * Math.PI) / TUCK_CONSTANTS.popDuration;
const POP_STIFFNESS = POP_OMEGA * POP_OMEGA;
const POP_DAMPING = 2 * (1 - TUCK_CONSTANTS.popBounce) * POP_OMEGA;

export class IslandTuckPhysics {
  value = 0;
  velocity = 0;
  hiding = false;
  pulsing = false;

  setTarget(hidden: boolean): void {
    this.pulsing = false;
    this.hiding = hidden;
    if (hidden) {
      if (this.value < 0.15 && this.velocity >= -0.5) {
        this.velocity = TUCK_CONSTANTS.anticipationKick;
      }
    } else if (this.value > 0.85 && this.velocity >= 0) {
      this.velocity = TUCK_CONSTANTS.popInitialVelocity;
    }
  }

  startPulse(): void {
    this.pulsing = true;
    this.hiding = true;
    if (this.value < 0.15 && this.velocity >= -0.5) {
      this.velocity = TUCK_CONSTANTS.pulseKick;
    }
  }

  snap(hidden: boolean): void {
    this.pulsing = false;
    this.hiding = hidden;
    this.value = hidden ? 1 : 0;
    this.velocity = 0;
  }

  step(rawDt: number): boolean {
    const dt = Math.min(Math.max(rawDt, 1 / 240), 1 / 30);
    const h = dt * 0.5;
    for (let i = 0; i < 2; i++) {
      if (this.hiding) {
        const pull = this.pulsing ? TUCK_CONSTANTS.pulsePull : TUCK_CONSTANTS.tuckPull;
        const a =
          (TUCK_CONSTANTS.tuckTarget - this.value) * pull -
          this.velocity * TUCK_CONSTANTS.tuckDamping;
        this.velocity += a * h;
        this.value += this.velocity * h;
        if (this.pulsing && this.value >= TUCK_CONSTANTS.pulseApex) {
          this.pulsing = false;
          this.hiding = false;
          this.velocity = TUCK_CONSTANTS.pulseReturnVelocity;
        } else if (!this.pulsing && this.value >= 1.0) {
          this.value = 1.0;
          this.velocity = 0;
          return true;
        }
      } else {
        const a = -this.value * POP_STIFFNESS - this.velocity * POP_DAMPING;
        this.velocity += a * h;
        this.value += this.velocity * h;
        if (this.value < -0.32) {
          this.value = -0.32;
          if (this.velocity < 0) this.velocity = 0;
        }
      }
    }
    if (!this.hiding && Math.abs(this.value) < 0.002 && Math.abs(this.velocity) < 0.04) {
      this.value = 0;
      this.velocity = 0;
      return true;
    }
    return false;
  }
}

export interface TuckRender {
  readonly dropWidth: number;
  readonly dropHeight: number;
  readonly offsetX: number;
  readonly offsetY: number;
  readonly scaleX: number;
  readonly scaleY: number;
  readonly transformOrigin: string;
  readonly contentOffsetX: number;
  readonly contentOffsetY: number;
  readonly eyeScaleX: number;
  readonly eyeScaleY: number;
  readonly contentOpacity: number;
}

export function tuckTransformOrigin(edge: Edge): string {
  switch (edge) {
    case "left":
      return "left center";
    case "right":
      return "right center";
    case "top":
      return "center top";
  }
}

export function tuckWallDirection(edge: Edge): Point {
  switch (edge) {
    case "left":
      return { x: -1, y: 0 };
    case "right":
      return { x: 1, y: 0 };
    case "top":
      return { x: 0, y: -1 };
  }
}

export function tuckGazeVector(edge: Edge, hiding: boolean, tuck: number): Point | null {
  const dir = tuckWallDirection(edge);
  if (hiding) return dir;
  if (tuck > -0.02) return { x: -dir.x * 0.85, y: -dir.y * 0.85 };
  return null;
}

export function tuckAnimFrame(home: Rect, edge: Edge): Rect {
  const pad = TUCK_CONSTANTS.edgeOvershootPad;
  switch (edge) {
    case "left":
      return { x: home.x, y: home.y, width: home.width + pad, height: home.height };
    case "right":
      return { x: home.x - pad, y: home.y, width: home.width + pad, height: home.height };
    case "top":
      return { x: home.x, y: home.y, width: home.width, height: home.height + pad };
  }
}

export function computeTuckRender(
  tuck: number,
  edge: Edge,
  homeWidth: number,
  homeHeight: number,
): TuckRender {
  const origin = tuckTransformOrigin(edge);
  if (Math.abs(tuck) < 0.0001) {
    return {
      dropWidth: homeWidth,
      dropHeight: homeHeight,
      offsetX: 0,
      offsetY: 0,
      scaleX: 1,
      scaleY: 1,
      transformOrigin: origin,
      contentOffsetX: 0,
      contentOffsetY: 0,
      eyeScaleX: 1,
      eyeScaleY: 1,
      contentOpacity: 1,
    };
  }

  const t = Math.min(1, Math.max(-0.32, tuck));
  const vertical = edge === "left" || edge === "right";
  const depth = vertical ? homeWidth : homeHeight;

  if (t <= 0) {
    const s = -t;
    const stretch = Math.min(TUCK_CONSTANTS.edgeOvershootPad - 2, s * depth * 0.85);
    const crossPinch = Math.max(0.92, 1 - s * 0.2);
    const push = stretch * 0.32;
    return {
      dropWidth: vertical ? homeWidth + stretch : homeWidth,
      dropHeight: vertical ? homeHeight : homeHeight + stretch,
      offsetX: 0,
      offsetY: 0,
      scaleX: vertical ? 1 : crossPinch,
      scaleY: vertical ? crossPinch : 1,
      transformOrigin: origin,
      contentOffsetX: edge === "left" ? push : edge === "right" ? -push : 0,
      contentOffsetY: edge === "top" ? push : 0,
      eyeScaleX: vertical ? 1 + s * 0.28 : 1 - s * 0.14,
      eyeScaleY: vertical ? 1 - s * 0.14 : 1 + s * 0.28,
      contentOpacity: 1,
    };
  }

  const slide = t * (depth + 3);
  const lean = t * 4;
  const crossPinch = Math.max(0.8, 1 - t * 0.2);
  const normalStretch = 1 + t * 0.1;
  const opacity = Math.max(0, Math.min(1, 1 - (t - 0.32) / 0.55));
  return {
    dropWidth: homeWidth,
    dropHeight: homeHeight,
    offsetX: edge === "left" ? -slide : edge === "right" ? slide : 0,
    offsetY: edge === "top" ? -slide : 0,
    scaleX: vertical ? normalStretch : crossPinch,
    scaleY: vertical ? crossPinch : normalStretch,
    transformOrigin: origin,
    contentOffsetX: edge === "left" ? -lean : edge === "right" ? lean : 0,
    contentOffsetY: edge === "top" ? -lean : 0,
    eyeScaleX: vertical ? Math.max(0.65, 1 - t * 0.28) : 1 + t * 0.1,
    eyeScaleY: vertical ? 1 + t * 0.1 : Math.max(0.65, 1 - t * 0.28),
    contentOpacity: opacity,
  };
}
