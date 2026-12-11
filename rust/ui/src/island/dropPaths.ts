import type { Edge } from "../physics/islandBall";

export interface DropSvgPaths {
  readonly fillPath: string;
  readonly contourPath: string;
}

export function buildDockedDropPaths(
  width: number,
  height: number,
  earRadius: number,
  outerCornerRadius: number,
  edge: Edge = "top",
): DropSvgPaths {
  const isVertical = edge === "left" || edge === "right";
  const span = Math.max(1, isVertical ? height : width);
  const depth = Math.max(1, isVertical ? width : height);
  const ear = Math.max(0, Math.min(earRadius, depth * 0.5, span * 0.28));
  const radius = Math.max(
    0,
    Math.min(outerCornerRadius, depth - ear, (span - 2 * ear) * 0.5),
  );
  const leftX = ear;
  const rightX = span - ear;
  const k = 0.55228475;
  const n = (v: number) => Number(v.toFixed(3));

  const pt = (x: number, y: number): string => {
    switch (edge) {
      case "top":
        return `${n(x)} ${n(y)}`;
      case "left":
        return `${n(y)} ${n(x)}`;
      case "right":
        return `${n(width - y)} ${n(x)}`;
    }
  };

  const parts: string[] = [`M ${pt(0, 0)}`];
  if (ear > 0) {
    parts.push(`C ${pt(ear * k, 0)} ${pt(leftX, ear * (1 - k))} ${pt(leftX, ear)}`);
  }
  parts.push(`L ${pt(leftX, depth - radius)}`);
  if (radius > 0) {
    parts.push(
      `C ${pt(leftX, depth - radius * (1 - k))} ${pt(leftX + radius * (1 - k), depth)} ${pt(leftX + radius, depth)}`,
    );
  }
  parts.push(`L ${pt(rightX - radius, depth)}`);
  if (radius > 0) {
    parts.push(
      `C ${pt(rightX - radius * (1 - k), depth)} ${pt(rightX, depth - radius * (1 - k))} ${pt(rightX, depth - radius)}`,
    );
  }
  parts.push(`L ${pt(rightX, ear)}`);
  if (ear > 0) {
    parts.push(`C ${pt(rightX, ear * (1 - k))} ${pt(span - ear * k, 0)} ${pt(span, 0)}`);
  }

  const contourPath = parts.join(" ");
  return {
    contourPath,
    fillPath: `${contourPath} Z`,
  };
}
