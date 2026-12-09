# site-v2

A second Friday website, built 2026-11-27 as a recreation of the structure and feel of a 3D portfolio site the user named, with Friday's own scenes, copy and media. This folder is served as is, so nothing in it names that site. `site/` is the other site and is not touched by work here.

## Layout
- Static, no build step. Serve the folder with `Bun.serve` (directory index, `404.html` for misses).
- Pages: `index.html` (home), `about/`, `contact/`, `guide/`, `tools/`, `credits/`, `privacy/`, `404.html`. Each sets `data-root` on `<html>` (the relative path to this folder) and `data-page` on `<body>`.
- `app.js` (module) injects the header, menu and footer on every page, runs the preloader and mounts the scene. On the home page it builds the overlays from the hidden semantic `<main>`, so home copy is edited there, once.
- `scene.js` exports `STOPS` and `mountScene(canvas, { mode, screens, reducedMotion })`. The controller has `ready`, `corridorReady`, `enter`, `setProgress`, `setActiveScreen`, `setOpenScreen`, `setOpenImage`, `setDim`, `setPointer`, `resize`, `dispose`. `mode: "home"` is the camera path through five stops; `mode: "page"` is the dim sign wall behind subpages. Three.js (`vendor/three.module.min.js`, `vendor/gltf-loader.min.js`, `vendor/room-environment.min.js`) is vendored in `vendor/`. The `about` corridor (`corridor.js`, `corridor-conveyor.js`, `corridor-instancer.js`, `corridor-screens.js`, `corridor-ui.js`) loads `models/friday-corridor.glb` and `models/friday-corridor-meta.json` (rebuilt deterministically with `blender --background --factory-startup --python ../blender/build_corridor_assets.py`; never hand-edit `models/`).
- `media/work/<id>.mp4` is the looping clip on each home screen (the first slot of the open view); `media/work/<id>-<1..4>.jpg` are stills from it, shown in the open view, the guide and under reduced motion. The ids are the `data-id` values of the home `#work` articles. All of them are rendered from `../video/clips-v2/`: edit there, render once, cut each clip and its stills with ffmpeg.
- `face.js` is a byte-identical copy of `site/face.js` (web port of `FridayChat/Sources/FridayChat/FridayFace.swift`); change both together. `app.js` calls `FridayFace.init()`.
- `worker.js` + `wrangler.jsonc` (`run_worker_first`) handle only `/__/auth/*` and `/account`; `.assetsignore` keeps this file, the script and the config off the assets.
- `fonts/Doto-latin.woff2` (SIL Open Font License, text in `fonts/Doto-OFL.txt`) is the only typeface.

## Rules
- The company one-liner is "A second pair of hands for any app." It is the home hero tagline (`#tagline`, with `#subline` under it); say it once per page. Developer copy (MCP, Context API) lives on `tools/` only.
- Home `#work` holds five screens: `film` first, then four showcase clips (`teach`, `talk`, `write`, `memory`) rendered from `../video/clips-v2/`. `film` is `../video/sizzle/` (silent 1280x800 copy padded from 16:9 in `media/work/film.mp4`, stills `film-1..4.jpg`); its open view shows a Watch with sound button (`data-sound` on the article) that plays `media/friday-sizzle.mp4` (1280x720, 30 fps, with music) in a `<dialog>`. The music is CC BY 4.0 and is credited on `credits/`.
- The home page has no document scroll. Wheel, touch and keys move a 0..1 position that `PATH` in `app.js` maps to the scene's progress; `sceneName` decides which overlay shows.
- Show and hide interactive overlays with opacity plus `inert`, never with `visibility` under a transition: focus calls fail on an element that is still hidden.
- Getting Friday is direct download (no website login needed) from `contact/`, `about/`, and the menu. `app.js` `SYSTEMS` lists Mac (`download/Friday.dmg`), Windows (`releases/windows/FridaySetup.exe`), Linux (the `/install` curl line with Copy) and iPhone (the public TestFlight link); it detects the visitor's system from the user agent, shows that one as the main button, and the others as "Also for" switches. The static links in the HTML are the no-JS fallback. Users sign in once inside Friday (or bring their own model key). `worker.js` serves `/account` from the gateway's `/signin` page (Friday Cloud access, invites, download, sign out; it calls the gateway across origins) and passes `/__/auth/*` to `friday-voice-tvomt.firebaseapp.com`, so Firebase's auth domain, and the domain Google's account screen names, is friday.vastveit.dev. Everything else is a static asset. The DMG is not in git: `scripts/release.sh` builds it from `main`, copies it to `download/Friday.dmg` and deploys.
- No analytics, cookies or third-party requests; `privacy/` says so.
- The page never names a model or cloud vendor: the cloud is "Friday Cloud".
- No comments in code unless essential.

## Deploy
Production is https://friday.vastveit.dev, the Cloudflare Worker `friday` (`wrangler.jsonc`, script `worker.js`; `.assetsignore` keeps this file, the script and the config off the assets). **Never run `wrangler deploy` locally from `site-v2/`**: Wrangler snapshots the local folder for static assets, and `download/` (`Friday.dmg`, `latest.json`) is git-ignored and only populated inside the clean release checkout (`../FRIDAY-release`), so a local deploy either rolls `Friday.dmg` back to a stale copy or wipes `/download/*` to 404. The site ships only through `scripts/release.sh`, which deploys `origin/main` together with the matching notarized `Friday.dmg` and `latest.json`; a push alone publishes nothing. Credential setup is a maintainer fact (`docs/maintainers.md`).

After a release, the live site must show the change, `/download/latest.json` must answer 200 with the expected `build` and `commit`, and `/download/Friday.dmg` must answer 200 with the SHA-256 and byte size from `latest.json`. `scripts/live-check.sh` compares the live manifest and DMG hash with `origin/main`.

## Check
Serve the folder, open it in headless Chrome with GPU (`--headless --enable-gpu --use-angle=metal`), wait for `html[data-ready]`, then look at screenshots at 1440 and 390 wide. Seventeen wheel steps of 900 px, 700 ms apart, on the home page must pass through `body[data-scene]` values `intro`, `work`, `about`, `who`, `last`.
