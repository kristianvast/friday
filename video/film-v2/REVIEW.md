# FRIDAY Product Film v2 — REVIEW

## Creative Calls (Story Rework)
- **Core narrative**: Reworked the entire opening half around Friday's zero-input capability ("Write anywhere"). Instead of opening with a long spoken command, the viewer sees Maya's text arrive (`"Still on for 2pm?"`) over an empty focused field, ONE tap of right Option with zero typing and zero voice, and Friday drafting `"Running ten minutes late. See you at 2:10, usual cafe?"` directly from screen context + local memory (`Design review ends 14:10`, `You & Maya: usual cafe`).
- **Progressive nudge ladder**:
  - Beat 2 (`2.60–7.20 s`): Zero input — `"Say nothing. She already knows."` (also exported as the website poster frame `site/media/friday-film.jpg`).
  - Beat 3 (`7.20–10.60 s`): Typing nudge — `"Or nudge her."` (`"10 min late"` + tap `⌥` -> polished reply).
  - Beat 4 (`10.60–14.00 s`): One-word voice nudge — `"Or say one word."` (hold `⌥` edit bar with pink listening eyes, equalizer bars, and `"warmer"` -> warmer rewrite `"So sorry — running ten min late! Coffee's on me at 2:10?"`).
  - Beat 5 (`14.00–17.00 s`): Short app-driving beat — `"Or just ask. Friday does it."` (pointer clicks Send -> `"Delivered"`, then clicks Maps in the Dock -> `"Usual Cafe · 6 min walk"`).
- **Duration & pacing**: 33.80 s total (1014 frames at 30 fps), synced to the 92 BPM beat grid of `assets/music/bed.mp3` trimmed at `media-start=7.885s` so the quiet intro covers Beat 1 and the full beat drops right on Beat 2 (`2.60 s`). Later beats (`06-remembers` through `11-end`) were retimed to 2.30–3.50 s each and updated for story continuity with Maya's cafe thread.
- **Look & face**: Preserved the daylight-glass palette (`#f6f5fb`, soft eye-color blobs, frosted glass panels, violet `#6b4eff`, SF Pro Rounded heavy sentence case) and deterministic `assets/js/friday-face.js` renderer. Zero vendor/model names anywhere.

## Verification & Measurements
- **Automated gate**: `npx hyperframes check --json` passed (`ok: true`) with **0 errors and 0 warnings** across all 7 checkers (`lint`, `runtime`, `layout`, `motion`, `contrast`, `craft`, `audio`).
- **Visual inspection**: Inspected 18 frames across all 11 beats (`0.9s`, `2.0s`, `3.1s`, `4.8s`, `6.2s`, `7.8s`, `9.8s`, `11.3s`, `13.3s`, `15.0s`, `16.4s`, `18.8s`, `21.5s`, `24.4s`, `27.1s`, `29.6s`, `32.6s`, `33.55s`) plus full-resolution PNGs of Beats 2, 5, and 8.
- **Fixes applied after first rework review**:
  - Hid `"Friday pulled from"` label in Beat 2 until just before the 3 context chips enter at `0.68 s`.
  - Bumped all micro tags (`Screen`, `Memory`, `option`, `Delivered`) to `>= 28 px` to clear every `text_below_floor` warning.
  - Replaced duplicate `maps.png` inside the Beat 5 Usual Cafe card with an inline route pin SVG and tightened card copy to `"6 min walk"` arriving at `1.58 s`.
  - Fixed flipped chat bubble alignment and deepened badge contrast (`#4b2ee0` / `#0e4a8a`) in Beat 8 (`08-everywhere.html`).
  - Pulled the closing `"Hey Friday"` pill in Beat 11 to `1.36 s` so it holds `2.14 s` (above the `2.00 s` end-card floor).
- **Not heard**: The mixed audio (music bed + 19 SFX cues) was verified via `hyperframes audio --json` and `ffprobe` loudness/clipping metrics, not listened to by ear.

## Weakest Shot
- **Beat 8 (`08-everywhere.html`, 22.50–25.25 s)**: While now contrast-clean and story-consistent with Maya's cafe thread, the MacBook-to-iPhone sync transfer still uses a straight horizontal rail rather than an arcing beam or live Dynamic Island notification drop.
