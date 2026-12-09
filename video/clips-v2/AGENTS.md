# clips-v2/ - showcase clips for site-v2

HyperFrames project that renders the five home showcase clips of `site-v2/` (1600x1000, 30 fps). Its own toolchain (HyperFrames + GSAP, pinned CLI), so it has its own file (score ~10, distinct domain). `film/` and `film-v2/` are separate HyperFrames projects with their own files.

## STRUCTURE
- `index.html`: master timeline `main`, 50 s, five sub-compositions back to back: `write` 0-9 s, `talk` 9-21, `today` 21-30, `memory` 30-40, `teach` 40-50.
- `compositions/<id>.html`: one per clip; `teach.html` (~630 lines) is the largest (lasso, callouts, 3D gearset overlay).
- `assets/js/island.js`: `window.FridayIsland.render(root, t, o)`, the island, drop chat and writer pill drawn from the real app views.
- `assets/js/friday-face.js`: seek-deterministic face (`poseAt`, `render`, ...); byte-identical to `film-v2/assets/js/friday-face.js`. Not the interactive `site/face.js`.
- `assets/css/mac.css`, `assets/icons/`, `assets/img/`, `assets/fonts/`: the macOS stage.
- `hyperframes.json`, `meta.json`, `package.json`: project config; scripts pin `hyperframes@0.9.102`.
- `renders/`: output, git-ignored.

## CONVENTIONS
- Each composition registers one paused root GSAP timeline on `window.__timelines["<id>"]`; child timelines added to it stay unpaused.
- Timed elements carry `class="clip"`, `data-start` and a duration; sub-compositions mount with `data-composition-src`.
- Island, drop and writer visuals copy the real views in `Sources/FridayUI/`; subtitles carry the explanation.
- The clip ids are the `data-id` values of the `#work` articles in `site-v2/index.html`.

## ANTI-PATTERNS
- Never invent Friday UI that the app does not have.
- Never name a model or cloud vendor on screen: the cloud is "Friday Cloud".
- No `Date.now()`, `Math.random()`, timers or network fetches: frames must be seek-deterministic.
- Do not run the dev server in a background shell wrapper: use `npx hyperframes preview --background`, check with `--status`, end with `--stop`.

## PIPELINE
1. Edit a composition, then `npm run check` (or `npx hyperframes check --json`).
2. Inspect frames: `npx hyperframes snapshot --at 1,3,5` (or `--composition <id>`).
3. Render all once: `npm run render`.
4. Cut each clip with ffmpeg into `site-v2/media/work/<id>.mp4` plus stills `<id>-<1..4>.jpg`.
