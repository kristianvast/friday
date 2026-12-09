# FRIDAY Product Film v2 — SPEC

```text
GOAL:    Show a viewer in 33.8 seconds that you do not need to type or say anything: Friday reads
         the screen and her local memory to write the reply on one tap, lets you nudge her with a
         few words or a single spoken word, drives apps when asked, and stays local on your Mac.
OUTPUT:  HyperFrames, 1920 x 1080, 30 fps (H.264 yuv420p +faststart web MP4 < 8 MB + 1600 px poster JPG)
TIME:    33.8 s x 30 fps = 1014 frames; bed.mp3 @ 92 BPM (~0.652 s/beat, 2.609 s/bar),
         trimmed at media-start 7.885 s so the quiet intro covers Shot 1 (0.00–2.60 s) and the full
         groove drops right on Shot 2 ("Say nothing. She already knows." at 2.60 s).
LOOK:    Daylight glass — ground #f6f5fb with two soft blurred ambient blobs (110 px blur) tinted
         per beat in Friday's eye palette (lavender #bd9eff, sky #73bfff, amber #ffc252, pink #ff8cb8,
         mint #73f2c7). Frosted white glass panels (rgba(255,255,255,0.64–0.86), white rim, 28–44 px
         radius). Ink #15131f, secondary ink #49455e, accent violet #6b4eff. Obsidian #0b0a14 reserved
         for Friday's notch pill, mini caret pill, voice edit chip, and Mac/iPhone bezels.
         Display face: SF Pro Rounded weight 800, 78–120 px, sentence case. UI face: SF Pro 26–46 px.
SHOTS:
  01 [0.00–2.60 s | f0–78]     Message arrives (lavender): Sleeping white eyes with z in obsidian notch
                               pill above Messages. Maya's bubble "Still on for 2pm?" arrives (receive.mp3).
                               Reply field focuses empty with blinking violet caret.
  02 [2.60–7.20 s | f78–216]   Say nothing. She already knows. (sky, beat drop, POSTER BEAT):
                               ONE tap of tactile ⌥ right option keycap (talk.mp3) — zero typing, zero
                               voice. Tiny obsidian pill with sky eyes pops by the caret and writes:
                               "Running ten minutes late. See you at 2:10, usual cafe?" (typing.mp3).
                               Context chips show what she pulled: Screen ("Maya: Still on for 2pm?"),
                               Memory ("Design review ends 14:10"), Memory ("You & Maya: usual cafe").
  03 [7.20–10.60 s | f216–318] Or nudge her. (amber): User types only "10 min late" (typing.mp3), taps ⌥
                               (talk.mp3), tiny amber eyes pop by the caret and expand it into the full
                               polished reply "Running ten minutes late — see you at 2:10!".
  04 [10.60–14.00 s | f318–420] Or say one word. (lavender/pink): Hold ⌥ edit bar pops above the draft
                               with listening pink eyes, live audio bars, and a single word "warmer"
                               (talk.mp3). Draft rewrites warmer: "So sorry — running ten min late!
                               Coffee's on me at 2:10?" (typing.mp3 + pay.mp3).
  05 [14.00–17.00 s | f420–510] Or just ask. Friday does it. (mint, short beat): Pointer moves on its own,
                               clicks Send in Messages ("Delivered", send.mp3), then clicks Maps in Dock
                               (click1.mp3) to open "Usual Cafe · 6 min walk".
  06 [17.00–19.75 s | f510–593] Remembers your day. (pink): Timeline cards (Mail, Calendar, Messages icons
                               + pink eyes) paired with Today filling 3 sourced to-dos + "on your Mac" lock.
  07 [19.75–22.50 s | f593–675] Yours. Local. (mint): Obsidian Mac holding Memory/Timeline/Today on device
                               while "Friday Cloud" toggle snaps firmly Off (click1.mp3).
  08 [22.50–25.25 s | f675–758] Same Friday on your phone. (sky): MacBook + sync pulse (pay.mp3) + sliding
                               obsidian iPhone with matching sky eyes & synced Maya chat + "Coming" pill.
  09 [25.25–28.00 s | f758–840] Calls your agents. (lavender): Central Friday pill dispatches animated
                               curve pulses to generic "Coding agent", "Research agent", "Writing agent".
  10 [28.00–30.30 s | f840–909] Make her yours. (multi-color): Rapid-fire ~6-frame montage of all 5 real
                               avatars (classic, glow, sparkle, pixel, beads) landing on pink heart eyes.
  11 [30.30–33.80 s | f909–1014] Friday (daylight aurora): Centered white eyes in obsidian pill, "Friday",
                               "Open source. Free. Local first.", ending on violet "Hey Friday" pill.
BANNED:
  - Vendor/model names (Gemini, Google, Vertex, OpenAI, Claude, Codex), dark void grounds, orange/red
    brutalism, Math.random(), Date.now(), timers, drifting landed titles, overlapping audio tracks.
QA:
  Run `npx hyperframes check --json` (0 errors), snapshot every changed beat (0.9s, 1.9s, 3.6s, 6.2s,
  7.8s, 9.8s, 11.4s, 13.3s, 15.1s, 16.4s, 18.8s, 21.5s, 24.4s, 27.1s, 29.6s, 32.6s), inspect all
  with read tool, then render and verify final MP4 + zero-input poster JPG with ffprobe.
```
