# FRIDAY Sizzle — SPEC

```text
GOAL:    58.5 s Apple-style feature sizzle for Friday. Fast kinetic cuts on the beat; real island,
         drop chat, writer pill, Today panel, ink and face; ends on the eyes, "Friday", the line and the URL.
OUTPUT:  HyperFrames, 1920 x 1080, 60 fps, renders/friday-sizzle.mp4 (git-ignored).
MUSIC:   assets/music/sizzle-edit.mp3: "Path To Victory" by Universfield, CC BY 4.0 (assets/music/SOURCE.md).
         120.00 BPM, beat n at 0.5 n s (30 frames a beat at 60 fps), bar = 2 s, downbeats at 0.5 + 2k.
         Hits: music in 1.5 · drop 8.5 · stop 39.5 · break 40.5 · pickup 48.5 · return 50.5 · final hit 56.5.
         Grid and sections: beats.json (onset analysis, re-run on the finished edit).
LOOK:    Black (#000) ground, one soft radial glow per scene (mint #73f2c7, sky #73bfff, lavender #bd9eff,
         amber #ffc252, pink #ff8cb8), UI floating with deep shadows. SF Pro 800 for lines (88-150 px,
         tracking -0.035 em), SF Pro 700 mint kicker (34 px), SF Pro Rounded 800 for the "Friday" wordmark.
         Motion: expo.out entrances 0.3-0.5 s, captions hard-cut on the beat (0.08 s out), beat punches
         1.0 -> 1.04 -> 1.0, slow push-ins (2-4 %) for depth. Text inside the 80 % title-safe box.
BANNED:  Model or cloud vendor names (the cloud is "Friday Cloud"), invented Friday UI, Math.random,
         Date.now, timers, network fetches, cluttered frames, centred-feature-cards-in-a-row.
```

## Shot list (seconds; every cut on a beat, every scene change on a downbeat or half bar)

| # | Scene | In-Out | Beats | What happens |
|---|---|---|---|---|
| 01 | open | 0.0-4.5 | silence, music in 1.5, bar 2.5 | Dim top of a Mac screen, the island big in the notch, Friday asleep with z's. **1.5**: eyes open on the first hit. 2.5: she looks around; slow push-in. |
| 02 | hero | 4.5-8.5 | 4.5, 5.0, 5.5, 6.5 | Black. Small eyes above the line follow each word: "A second" 4.5 · "pair of" 5.0 · "hands" 5.5 · "for any app." (mint) 6.5. Push and cut on the drop. |
| 03 | talk | 8.5-12.5 | 8.5, 9.5, 10.5, 11.5, 12.0 | Island huge at top: listening (blue dot) -> speaking (amber) -> listening. Right ⌥ keycap taps, then holds. "Tap to talk." · "Hold to talk." · "Just say “Hey Friday.”" · "Talk over her." · "Any language." |
| 04 | see | 12.5-16.5 | 12.5, 13.5, 14.5, 15.5 | Window with a chart; blue lasso drawn (circle & ask), status chips "Searching the web", "Reading Q4 plan.pdf". "Sees your screen." · "Circle and ask." · "Searches the web." · "Reads your files." |
| 05 | teach | 16.5-18.5 | 16.5, 17.0, 17.5, 18.0 | Green ink draws on a graph: ring, arrow, hand note, then a dot animates along the line. "Draws on your screen." · "Replays lessons." · "Animates ideas." |
| 06 | write | 18.5-22.5 | 18.5, 19.5, 20.5, 21.5, 22.0 | Messages reply field with the writer pill and eyes by the caret: drafts from context, then rewrites. "Writes in any app." · "Replies from context." · "Fixes and rewrites." · "Steer her by voice or text." · "Her eyes sit by your text." |
| 07 | do | 22.5-26.5 | 22.5, 23.5, 24.5, 25.5 | Dock click opens Safari tab; her pointer types and clicks while the island spins; your mouse moves and her pointer lets go; drop chat confirms. "Opens apps, links and tabs." · "Clicks and types, with your OK." · "Move the mouse to take back control." · "Or just chat." |
| 08 | remember | 26.5-30.5 | 26.5, 27.5, 28.0, 28.5, 29.5, 29.75, 30.0 | Drop chat answers from memory. "Remembers your people and work." · "An About you profile." · "Edit anything she knows." · "Saved things come back when they matter." · "Timeline." "Diary." "Wiki." |
| 09 | ontrack | 30.5-32.5 | 30.5, 31.0, 31.5, 32.0 | Today panel fills, a row ticks. "Reminders." · "Morning brief." · "Evening wrap." · "Nudges and Google Calendar." |
| 10 | bigjobs | 32.5-35.0 | 32.5, 33.0, 33.5, 34.0, 34.5 | Island acting with a task badge; three sub-agent heads stack on the screen edge. "Hand off big jobs." · "Casual or Complex." · "Little heads show progress." · "Agent Home." · "Works with your coding tools." |
| 11 | iphone | 35.0-37.0 | 35.0, 35.5, 36.0, 36.5 | iPhone slides in with the same eyes and chat. "Same Friday in your pocket." · "Same memory." · "Share sheet, widgets, Shortcuts." · "Your jobs on the go." |
| 12 | feel | 37.0-39.5 | 37.0, 37.5, 38.0, 38.5, 39.0 | Big eyes change avatar and colour on every half beat. "Lives in your notch." · "Hides during video." · "Her face. Your colours." · "Extensions." |
| 13 | privacy | 39.5-48.5 | stop 39.5, 40.5, 42.5, 44.5, 46.5 | Slow. Mint lock draws in the stop. "Stays on your Mac." (never passwords, banking or private windows) · "A locked cloud we can't look into." (your Mac checks Friday Cloud before sending) · "Your own AI key. Or fully offline." · "Open source." |
| 14 | end | 48.5-58.5 | 48.5, 49.5, 50.5, 52.5, 54.5, 56.5 | Pickup: eyes alone in the dark, blink on 49.5. **50.5** return: eyes + "Friday" wordmark; 52.5 "A second pair of hands for any app."; 54.5 friday.vastveit.dev; **56.5** final hit: happy eyes. Small music credit. Hold to 58.5. |

## Music edit (rebuild)

Source `assets/music/path-to-victory-universfield.mp3` (120.00 BPM, first beat 0.2415 s). Segments in source seconds,
joined with 8 ms fades, after 0.2585 s of silence: `0-4.2415`, `14.2415-58.2415`, `64.2415-66.2415`, `90.2415-98.757`;
trimmed to 58.5 s with a 0.6 s fade at the end; `libmp3lame -b:a 256k`.

## QA

`npm run check` (0 errors) · snapshots at every scene midpoint and on the hits (1.6, 6.8, 10.0, 14.0, 17.6, 20.0,
24.0, 28.0, 31.6, 33.8, 36.0, 38.2, 43.0, 49.0, 51.5, 57.0) · render · ffprobe 58.5 s, 60 fps, audio · frames at
beat times either side of each cut.
