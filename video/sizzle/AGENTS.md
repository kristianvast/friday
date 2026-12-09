# sizzle/ - Friday feature sizzle

HyperFrames project for a 58.5 s Apple-style feature sizzle (1920x1080, 60 fps) cut to music at 120 BPM. Own toolchain (HyperFrames + GSAP, pinned CLI), like `clips-v2/` and `film-v2/`.

## STRUCTURE
- `index.html`: master timeline `main`, 58.5 s, 14 scenes back to back (times in `SPEC.md`) plus `<audio id="music">`.
- `compositions/<id>.html`: one scene each: open, hero, talk, see, teach, write, do, remember, ontrack, bigjobs, iphone, feel, privacy, end.
- `assets/js/island.js`, `assets/js/friday-face.js`, `assets/css/mac.css`, icons, img, fonts: copied from `clips-v2/` (keep `friday-face.js` byte-identical to the other two copies).
- `assets/js/sizzle.js`: `window.Sz` helpers (`caps` beat-cut captions, `stack` building lists, `punch`, `clock`, `stroke`, `typed`). `assets/css/sizzle.css`: black stage, kicker, caption and stack type.
- `assets/music/`: source track, `sizzle-edit.mp3`, `SOURCE.md` (CC BY 4.0, attribution required).
- `beats.json`: beat grid of the edit (beat n = 0.5 n s; hits and sections).
- `renders/`: output, git-ignored.

## CONVENTIONS
- Every cut and caption change sits on a beat from `beats.json`; scene changes sit on downbeats or half bars.
- Same rules as `clips-v2/AGENTS.md`: no invented Friday UI, no model or cloud vendor names (the cloud is "Friday Cloud"), no Date.now/Math.random/timers/network.
- Never put a CSS transform on an element GSAP scales: the island wrappers (`.nw`) get their scale from `gsap.set`, and beat punches go on a parent.

## PIPELINE
`npm run check` -> `npx hyperframes snapshot --at <t,...>` -> `npx --yes hyperframes@0.9.102 render --quality delivery --fps 60 --output renders/friday-sizzle.mp4`.
