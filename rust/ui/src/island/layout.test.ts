import { describe, expect, test } from "bun:test";
import { DEFAULT_APP_STATE } from "../state/appState";
import { ISLAND_PALETTE_DARK } from "../theme/tokens";
import {
  buildDockedDropPaths,
  computeBubbleColumnWidth,
  resolveIslandLayout,
} from "./layout";

describe("resolveIslandLayout (notchless top edge)", () => {
  test("computes exact Swift dimensions for compact, brief error, hover, and hover+extra", () => {
    const compact = resolveIslandLayout(DEFAULT_APP_STATE, {
      isHovered: false,
      isPointerOver: false,
      showsBriefError: false,
      windowWidth: 720,
    });
    expect(compact.canvasMode).toBe("compact");
    expect(compact.dropWidth).toBe(66);
    expect(compact.dropHeight).toBe(36);
    expect(compact.earRadius).toBe(10);
    expect(compact.outerCornerRadius).toBe(18);
    expect(compact.showsMeter).toBe(false);

    const briefError = resolveIslandLayout(
      { ...DEFAULT_APP_STATE, phase: "error", errorText: "Lost connection" },
      {
        isHovered: false,
        isPointerOver: false,
        showsBriefError: true,
        windowWidth: 720,
      },
    );
    expect(briefError.dropWidth).toBe(244);
    expect(briefError.dropHeight).toBe(36);
    expect(briefError.accentColor).toBe(ISLAND_PALETTE_DARK.accentError);

    const hover = resolveIslandLayout(DEFAULT_APP_STATE, {
      isHovered: true,
      isPointerOver: true,
      showsBriefError: false,
      windowWidth: 720,
    });
    expect(hover.canvasMode).toBe("hover");
    expect(hover.dropWidth).toBe(128);
    expect(hover.dropHeight).toBe(36);

    const hoverActing = resolveIslandLayout(
      { ...DEFAULT_APP_STATE, phase: "acting", actionText: "Opening Safari" },
      {
        isHovered: true,
        isPointerOver: true,
        showsBriefError: false,
        windowWidth: 720,
      },
    );
    expect(hoverActing.dropWidth).toBe(128);
    expect(hoverActing.dropHeight).toBe(56);
    expect(hoverActing.showsExtraHoverInfo).toBe(true);
  });

  test("applies rest mode precedence (nudge > compact) and fullScreenVideo tuck rule", () => {
    const nudgeLayout = resolveIslandLayout(
      { ...DEFAULT_APP_STATE, nudge: "Gate changed to B14", fullScreenVideo: true },
      {
        isHovered: false,
        isPointerOver: false,
        showsBriefError: false,
        windowWidth: 720,
      },
    );
    expect(nudgeLayout.canvasMode).toBe("nudge");
    expect(nudgeLayout.tucked).toBe(false);
    expect(nudgeLayout.accentColor).toBe(ISLAND_PALETTE_DARK.accentNudge);

    const tuckedIdle = resolveIslandLayout(
      { ...DEFAULT_APP_STATE, fullScreenVideo: true },
      {
        isHovered: false,
        isPointerOver: false,
        showsBriefError: false,
        windowWidth: 720,
      },
    );
    expect(tuckedIdle.tucked).toBe(true);
  });

  test("computeBubbleColumnWidth buckets short, medium, and long nudges", () => {
    expect(computeBubbleColumnWidth("Short note", 720)).toBe(344);
    expect(computeBubbleColumnWidth("x".repeat(100), 720)).toBe(372);
    expect(computeBubbleColumnWidth("x".repeat(220), 720)).toBe(432);
    expect(computeBubbleColumnWidth("x".repeat(220), 360)).toBe(312);
  });

  test("buildDockedDropPaths spans from (0,0) to (width,0) with closed fill and open contour", () => {
    const { fillPath, contourPath } = buildDockedDropPaths(66, 36, 10, 18);
    expect(contourPath.startsWith("M 0 0 ")).toBe(true);
    expect(contourPath.endsWith("66 0")).toBe(true);
    expect(contourPath.endsWith("Z")).toBe(false);
    expect(fillPath).toBe(`${contourPath} Z`);

    const leftPaths = buildDockedDropPaths(36, 66, 10, 18, "left");
    expect(leftPaths.contourPath.startsWith("M 0 0 ")).toBe(true);
    expect(leftPaths.contourPath.endsWith("0 66")).toBe(true);

    const rightPaths = buildDockedDropPaths(36, 66, 10, 18, "right");
    expect(rightPaths.contourPath.startsWith("M 36 0 ")).toBe(true);
    expect(rightPaths.contourPath.endsWith("36 66")).toBe(true);
  });

  test("resolves left/right side-docked dimensions and orb geometry matching Mac", () => {
    const sideCompact = resolveIslandLayout(DEFAULT_APP_STATE, {
      isHovered: false,
      isPointerOver: false,
      edge: "right",
      fraction: 0.5,
      showsBriefError: false,
      windowWidth: 720,
    });
    expect(sideCompact.isVerticalEdge).toBe(true);
    expect(sideCompact.dropWidth).toBe(36);
    expect(sideCompact.dropHeight).toBe(66);
    expect(sideCompact.hoverGrowsUp).toBe(true);
    expect(sideCompact.stackUp).toBe(true);

    const sideHover = resolveIslandLayout(DEFAULT_APP_STATE, {
      isHovered: true,
      isPointerOver: true,
      edge: "left",
      fraction: 0.15,
      showsBriefError: false,
      windowWidth: 720,
    });
    expect(sideHover.dropWidth).toBe(36);
    expect(sideHover.dropHeight).toBe(126);
    expect(sideHover.hoverGrowsUp).toBe(false);

    const orb = resolveIslandLayout(DEFAULT_APP_STATE, {
      isHovered: false,
      isPointerOver: false,
      isOrb: true,
      edge: "top",
      showsBriefError: false,
      windowWidth: 720,
    });
    expect(orb.dropWidth).toBe(44);
    expect(orb.dropHeight).toBe(44);
    expect(orb.panelWidth).toBe(68);
    expect(orb.panelHeight).toBe(68);
  });
});
