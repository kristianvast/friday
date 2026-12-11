import { invoke } from "@tauri-apps/api/core";
import { useCallback, useEffect, useRef, type RefObject } from "react";
import { isTauriRuntime } from "../state/outbound";

export interface HitRect {
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
}

declare global {
  interface Window {
    __fridayHitRects?: readonly HitRect[];
  }
}

export function domRectToHitRect(box: DOMRect): HitRect | null {
  if (box.width <= 0 || box.height <= 0) return null;
  const x = Math.floor(box.left);
  const y = Math.floor(box.top);
  const width = Math.ceil(box.right) - x;
  const height = Math.ceil(box.bottom) - y;
  if (width <= 0 || height <= 0) return null;
  return { x, y, width, height };
}

export function hitRectsEqual(
  a: readonly HitRect[],
  b: readonly HitRect[],
): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    const ra = a[i];
    const rb = b[i];
    if (!ra || !rb) return false;
    if (
      ra.x !== rb.x ||
      ra.y !== rb.y ||
      ra.width !== rb.width ||
      ra.height !== rb.height
    ) {
      return false;
    }
  }
  return true;
}

function rectContains(outer: HitRect, inner: HitRect): boolean {
  return (
    inner.x >= outer.x &&
    inner.y >= outer.y &&
    inner.x + inner.width <= outer.x + outer.width &&
    inner.y + inner.height <= outer.y + outer.height
  );
}

export function useHitRects(
  rootRef: RefObject<HTMLElement | null>,
  disabled: boolean,
  suspendReport = false,
): () => void {
  const lastRef = useRef<readonly HitRect[] | null>(null);

  const report = useCallback(() => {
    if (suspendReport) return;
    const rects: HitRect[] = [];
    const root = rootRef.current;
    if (!disabled && root) {
      const nodes = root.querySelectorAll<HTMLElement>('[data-hit-rect="true"]');
      for (const el of nodes) {
        if (el.parentElement?.closest('[data-hit-rect="true"]')) continue;
        const style = window.getComputedStyle(el);
        if (style.visibility === "hidden" || style.display === "none") continue;
        const rect = domRectToHitRect(el.getBoundingClientRect());
        if (!rect) continue;
        if (rects.some((existing) => rectContains(existing, rect))) continue;
        rects.push(rect);
      }
    }

    if (lastRef.current && hitRectsEqual(lastRef.current, rects)) {
      return;
    }
    lastRef.current = rects;
    window.__fridayHitRects = rects;
    if (isTauriRuntime()) {
      void invoke("set_interactive", { rects });
    }
  }, [rootRef, disabled, suspendReport]);

  useEffect(() => {
    const root = rootRef.current;
    if (!root) return;
    const resizeObserver = new ResizeObserver(report);
    resizeObserver.observe(root);
    const mutationObserver = new MutationObserver(report);
    mutationObserver.observe(root, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: ["data-hit-rect", "style", "class"],
    });
    report();
    window.addEventListener("resize", report);
    return () => {
      resizeObserver.disconnect();
      mutationObserver.disconnect();
      window.removeEventListener("resize", report);
    };
  }, [rootRef, report]);

  return report;
}
