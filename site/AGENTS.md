# site/ - original landing page

Static one-page landing site: pinned isometric diagram, technical sections, chaptered hero film, face picker, invite form and a canvas minigame. No build step. Distinct domain from `site-v2/` (the production 3D site), so it has its own file (score ~8).

## STRUCTURE
- `index.html` (~500 lines): every section; script order at the bottom matters.
- `main.js`: defines the globals `$`, `$$`, `reduced` used by `hero.js`, `fx.js`, `game.js`; it must load first. Also posts the invite form to the gateway's public `/v1/invite` (gateway URL lives here; see `server/AGENTS.md`).
- `hero.js`: hero film player; chapter buttons carry beat times in `data-at`.
- `fx.js` + `fx.css`: effects. `game.js`: the minigame (`#game`).
- `face.js`: web port of `Sources/FridayUI/FridayFace.swift` as `window.FridayFace`; byte-identical to `site-v2/face.js`, change both together.
- `styles.css`: tokens and layout. `fonts.css` + `fonts/`: self-hosted Inter, JetBrains Mono, Space Grotesk.
- `media/friday-film.{mp4,jpg}`: web encode of `../video/film-v2/`'s render.

## CONVENTIONS
- Colours are two token scales in `styles.css`: `--n*` paper and ink, `--o*` mint (`--o8` marks and text, `--o9` fills with `--on-o` text). The theme follows the system by default.
- Every `canvas[data-face]` inside an `.eyes` pill is a face; `data-fixed` faces ignore the picker in `#faces`.
- Look: mono uppercase type with hard edges.
- The cloud is "Friday Cloud": never name a model or cloud vendor.
- Unshipped features (phone app, sync, always-on, calling agents) sit in `#next`, marked coming.
- No comments in code unless essential.

## ANTI-PATTERNS
- Never rebuild this site from scratch or swap in a generic template: change it in place and keep the pinned isometric diagram, the technical sections, the type and the minigame. A from-scratch pastel rebuild was rejected.
- Never load `hero.js` / `fx.js` / `game.js` before `main.js`.
- Never add third-party requests or fonts from a CDN.
- Work on `site-v2/` does not touch this folder, and the reverse.

## CHECK
- Serve the folder with `Bun.serve` (directory index).
- Capture with `new Bun.WebView({ backend: "chrome" })`, scrolling each section into view: the default WebKit view flattens the 3D diagram into one slab.
- Check light and dark (system theme) and a phone width.
