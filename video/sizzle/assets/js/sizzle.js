(() => {
  const IN = "expo.out";

  function caps(tl, list, o = {}) {
    const dy = o.dy ?? 40;
    list.forEach(([sel, t], i) => {
      const next = list[i + 1];
      tl.fromTo(sel, { opacity: 0, y: dy }, { opacity: 1, y: 0, duration: 0.42, ease: IN }, t);
      if (next) tl.to(sel, { opacity: 0, duration: 0.08, ease: "none" }, next[1] - 0.08);
      else if (o.end !== undefined) tl.to(sel, { opacity: 0, duration: 0.08, ease: "none" }, o.end - 0.08);
    });
  }

  function punch(tl, sel, t, k = 1.04, len = 0.39) {
    tl.to(sel, { scale: k, duration: 0.07, ease: "power2.out" }, t);
    tl.to(sel, { scale: 1, duration: len - 0.07, ease: "power3.out" }, t + 0.07);
  }

  function clock(tl, dur, fn) {
    const c = { t: 0 };
    tl.fromTo(c, { t: 0 }, { t: dur, duration: dur, ease: "none", onUpdate: () => fn(c.t) }, 0);
    fn(0);
  }

  const smooth = (a, b, t) => {
    const x = Math.max(0, Math.min(1, (t - a) / (b - a)));
    return x * x * (3 - 2 * x);
  };

  function stroke(el, p) {
    el.style.strokeDashoffset = (110 * (1 - p)).toFixed(2);
  }

  function typed(el, text, a, b, t) {
    const chars = Array.from(text);
    const n = t < a ? 0 : t >= b ? chars.length : Math.floor(((t - a) / (b - a)) * chars.length);
    el.textContent = chars.slice(0, n).join("");
    return n;
  }

  function stack(tl, list) {
    list.forEach(([sel, t]) => tl.fromTo(sel, { opacity: 0, x: -24 }, { opacity: 1, x: 0, duration: 0.36, ease: IN }, t));
  }

  window.Sz = { stack, caps, punch, clock, smooth, stroke, typed, IN };
})();
