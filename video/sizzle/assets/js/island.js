(() => {
  const ACCENT = {
    connecting: "#b3e0ff",
    listening: "#38bdf7",
    thinking: "#828cfa",
    speaking: "#fabf30",
    acting: "#38bdf7",
  };
  const FACE = { idle: "asleep", connecting: "wake" };

  function render(root, t, o) {
    const q = (s) => root.querySelector(s);
    const face = q(".isl-face");
    const dot = q(".isl-dot");
    const spin = q(".isl-spin");
    const badge = q(".isl-badge");
    const d = 23 * (o.wide || 0);
    q(".isl-body").style.transform = `scaleX(${(506 + 2 * d) / 506})`;
    q(".isl-ear.l").style.transform = `translateX(${-d}px)`;
    q(".isl-ear.r").style.transform = `translateX(${d}px)`;
    face.style.transform = `translateX(${-d}px)`;
    const p = o.phase;
    window.FridayFace.render(face, t, {
      phase: o.face || FACE[p] || p,
      wakeAt: o.wakeAt,
      look: o.look || { x: 0, y: 0 },
      voice: o.voice || 0,
      blinks: o.blinks || [],
      color: "white",
    });
    const accent = ACCENT[p] || ACCENT.listening;
    const level = o.level || 0;
    dot.style.opacity = p in ACCENT && p !== "acting" ? "1" : "0";
    dot.style.background = accent;
    dot.style.boxShadow = `0 0 ${6 + 14 * level}px ${accent}`;
    dot.style.transform = `translateX(${d}px) scale(${1 + 0.45 * level})`;
    if (spin) {
      spin.style.opacity = p === "acting" && !o.tasks ? "1" : "0";
      spin.style.transform = `translateX(${d}px) rotate(${t * 300}deg)`;
    }
    if (badge) {
      badge.style.opacity = p === "acting" && o.tasks ? "1" : "0";
      badge.style.transform = `translateX(${d}px)`;
      badge.textContent = o.tasks || "";
    }
  }

  window.FridayIsland = { render };
})();
