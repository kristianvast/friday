import { describe, expect, test } from "bun:test";
import { DragTracker } from "./dragTracker";
import {
  Ball,
  BALL_RADIUS,
  edgePath,
  latch,
  makeHoop,
  MAX_SPEED,
  normalizePlacement,
  type Display,
} from "./islandBall";
import { computeTuckRender, IslandTuckPhysics } from "./islandTuck";

function makeDisplay(
  id = "screen-1",
  x = 0,
  y = 0,
  width = 1440,
  height = 900,
  taskbar = 48,
): Display {
  return {
    id,
    frame: { x, y, width, height },
    work: { x, y, width, height: height - taskbar },
  };
}

describe("DragTracker", () => {
  test("computes weighted release velocity, zeroes after pause, and caps at maxSpeed", () => {
    const tracker = new DragTracker();
    tracker.reset({ x: 100, y: 400 }, 1.0);
    tracker.record({ x: 120, y: 410 }, 1.02);
    tracker.record({ x: 150, y: 425 }, 1.04);
    tracker.record({ x: 190, y: 445 }, 1.06);

    const v = tracker.release(1.07);
    expect(v.x).toBeGreaterThan(1400);
    expect(v.y).toBeGreaterThan(700);
    expect(tracker.release(1.2)).toEqual({ x: 0, y: 0 });

    const fast = new DragTracker();
    fast.reset({ x: 0, y: 0 }, 2.0);
    fast.record({ x: 500, y: 0 }, 2.01);
    const capped = fast.release(2.015);
    expect(Math.hypot(capped.x, capped.y)).toBeCloseTo(MAX_SPEED, 2);
  });

  test("detects 30pt shake with 3 reversals inside 0.65s and enforces 1s cooldown", () => {
    const tracker = new DragTracker();
    tracker.reset({ x: 500, y: 300 }, 0);
    expect(tracker.record({ x: 540, y: 300 }, 0.05)).toBe(false);
    expect(tracker.record({ x: 500, y: 300 }, 0.12)).toBe(false);
    expect(tracker.record({ x: 545, y: 300 }, 0.2)).toBe(false);
    expect(tracker.record({ x: 505, y: 300 }, 0.28)).toBe(true);
    expect(tracker.record({ x: 545, y: 300 }, 0.35)).toBe(false);
    expect(tracker.record({ x: 505, y: 300 }, 0.42)).toBe(false);
    expect(tracker.record({ x: 545, y: 300 }, 0.49)).toBe(false);
    expect(tracker.record({ x: 505, y: 300 }, 1.32)).toBe(false);
    expect(tracker.record({ x: 545, y: 300 }, 1.38)).toBe(false);
    expect(tracker.record({ x: 505, y: 300 }, 1.44)).toBe(true);
  });
});

describe("Ball physics and three-edge docking", () => {
  test("bounces off floor above floorBounceMinSpeed and latches to nearer side (never bottom)", () => {
    const screen = makeDisplay();
    const fastBall = new Ball({ x: 300, y: 800 }, { x: 0, y: 700 });
    let bouncedFloor = false;
    for (let i = 0; i < 30; i++) {
      const res = fastBall.step(1 / 120, [screen]);
      if (res.impact && res.impact.normal.y === -1) {
        bouncedFloor = true;
        break;
      }
    }
    expect(bouncedFloor).toBe(true);
    expect(fastBall.velocity.y).toBeLessThan(0);

    const slowLeft = new Ball({ x: 250, y: 828 }, { x: 0, y: 200 });
    const leftLand = slowLeft.step(1 / 60, [screen]);
    expect(leftLand.land?.edge).toBe("left");
    expect(leftLand.land?.fraction).toBeCloseTo(0.92, 2);

    const slowRight = new Ball({ x: 1100, y: 828 }, { x: 0, y: 200 });
    const rightLand = slowRight.step(1 / 60, [screen]);
    expect(rightLand.land?.edge).toBe("right");
    expect(rightLand.land?.fraction).toBeCloseTo(0.92, 2);
  });

  test("latch never selects bottom and normalizePlacement maps notch/bottom cleanly", () => {
    const screen = makeDisplay();
    expect(latch({ x: 720, y: 20 }, screen).edge).toBe("top");
    expect(latch({ x: 400, y: 840 }, screen).edge).toBe("left");
    expect(latch({ x: 1000, y: 840 }, screen).edge).toBe("right");

    expect(normalizePlacement({ edge: "notch", fraction: 0.2, screenID: "s1" }, "s1")).toEqual({
      edge: "top",
      fraction: 0.5,
      screenID: "s1",
    });
    expect(normalizePlacement({ edge: "bottom", fraction: 0.8, screenID: "s1" }, "s1")).toEqual({
      edge: "right",
      fraction: 0.92,
      screenID: "s1",
    });
  });

  test("crosses seamlessly into an adjacent screen instead of bouncing on the shared edge", () => {
    const leftScreen = makeDisplay("left", 0, 0, 1440, 900);
    const rightScreen = makeDisplay("right", 1440, 0, 1440, 900);
    const ball = new Ball({ x: 1410, y: 400 }, { x: 1200, y: 0 });
    let landedOnRight = false;
    for (let i = 0; i < 60; i++) {
      const res = ball.step(1 / 120, [leftScreen, rightScreen]);
      if (ball.position.x > 1440 + BALL_RADIUS) {
        landedOnRight = true;
        break;
      }
      expect(res.land).toBe(undefined);
    }
    expect(landedOnRight).toBe(true);
  });

  test("scores when falling downward through the hoop rim and slows the ball", () => {
    const screen = makeDisplay();
    const hoop = makeHoop(screen, "right");
    const rimCenter = (hoop.front + hoop.back) / 2;
    const ball = new Ball({ x: rimCenter, y: hoop.rim - 8 }, { x: 100, y: 900 });
    const res = ball.step(1 / 60, [screen], hoop);
    expect(res.score).toBe(true);
    expect(ball.scored).toBe(true);
    expect(ball.velocity.y).toBeLessThanOrEqual(460);
    expect(Math.abs(ball.velocity.x)).toBeLessThan(60);
  });

  test("edgePath builds a perimeter route across adjacent screens", () => {
    const a = makeDisplay("a", 0, 0, 1000, 800).frame;
    const b = makeDisplay("b", 1000, 0, 1000, 800).frame;
    const pts = edgePath({ x: 500, y: 22 }, { x: 1500, y: 22 }, "top", [a, b], 0, 1, 22);
    expect(pts.length).toBeGreaterThanOrEqual(4);
    expect(pts[0]).toEqual({ x: 500, y: 22 });
    expect(pts[pts.length - 1]).toEqual({ x: 1500, y: 22 });
  });
});

describe("IslandTuckPhysics", () => {
  test("tucks with anticipation kick, settles at 1, and pops back to 0", () => {
    const phys = new IslandTuckPhysics();
    phys.setTarget(true);
    expect(phys.velocity).toBe(-3.8);
    let sawOvershoot = false;
    let settled = false;
    for (let i = 0; i < 240; i++) {
      settled = phys.step(1 / 120);
      if (phys.value < 0) sawOvershoot = true;
      if (settled) break;
    }
    expect(sawOvershoot).toBe(true);
    expect(settled).toBe(true);
    expect(phys.value).toBe(1);

    phys.setTarget(false);
    let popped = false;
    for (let i = 0; i < 360; i++) {
      popped = phys.step(1 / 120);
      if (popped) break;
    }
    expect(popped).toBe(true);
    expect(phys.value).toBe(0);
    expect(computeTuckRender(0, "right", 36, 66).contentOpacity).toBe(1);
    expect(computeTuckRender(1, "right", 36, 66).offsetX).toBeGreaterThan(36);
  });
});
