import type { Point } from "./islandBall";

class AxisShake {
  direction = 0;
  reversals: number[] = [];
  constructor(private extreme: number) {}
  record(value: number, time: number) {
    this.reversals = this.reversals.filter(t => time - t <= 0.65);
    const delta = value - this.extreme;
    if (!this.direction && Math.abs(delta) >= 30) this.direction = Math.sign(delta);
    if (delta * this.direction > 0) this.extreme = value;
    else if (delta * this.direction <= -30) {
      this.extreme = value;
      this.direction *= -1;
      this.reversals.push(time);
    }
    return this.reversals.length >= 3;
  }
}

export class DragTracker {
  private samples: { point: Point; time: number }[] = [];
  private x = new AxisShake(0);
  private y = new AxisShake(0);
  private lastShake = -Infinity;

  reset(point: Point, time: number) {
    this.samples = [{ point, time }];
    this.x = new AxisShake(point.x);
    this.y = new AxisShake(point.y);
  }
  record(point: Point, time: number) {
    this.samples.push({ point, time });
    this.samples = this.samples.filter(s => time - s.time <= 0.45);
    const x = this.x.record(point.x, time), y = this.y.record(point.y, time);
    if ((!x && !y) || time - this.lastShake < 1) return false;
    this.lastShake = time;
    this.x.reversals = [];
    this.y.reversals = [];
    return true;
  }
  centroid(fallback: Point = { x: 0, y: 0 }): Point {
    const n = this.samples.length;
    if (n === 0) return fallback;
    return this.samples.reduce((a, s) => ({ x: a.x + s.point.x / n, y: a.y + s.point.y / n }), { x: 0, y: 0 });
  }
  release(now: number): Point {
    const last = this.samples.at(-1);
    if (!last || now - last.time > 0.065) return { x: 0, y: 0 };
    let x = 0, y = 0, sum = 0;
    this.samples.forEach((b, i) => {
      const a = this.samples[i - 1];
      if (!a || last.time - a.time > 0.085 || b.time - a.time < 0.001) return;
      const w = Math.exp((b.time - last.time) * 24);
      x += (b.point.x - a.point.x) * w;
      y += (b.point.y - a.point.y) * w;
      sum += (b.time - a.time) * w;
    });
    const divisor = Math.max(sum, Math.hypot(x, y) / 2800);
    return divisor ? { x: x / divisor, y: y / divisor } : { x: 0, y: 0 };
  }
}
