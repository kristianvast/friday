# FRIDAY demo film - review notes

54 s, 1920x1080, 30 fps. One continuous "screen" scene (`compositions/screen.html`), with voice, SFX and music on the root (`index.html`).

## Creative calls
- Rebuilt as motion, not a recording: Sonoma wallpaper, real macOS app icons (icns from /System/Applications), SF Pro / SF Pro Rounded from /System/Library/Fonts, the macOS 27 pointing-hand cursor, and a drawn arrow cursor.
- The FRIDAY island is rebuilt from `Sources/FridayUI` (IslandTheme colours, sizes x1.27, the same waveform/aurora/spinner/beacon maths). Its waveforms follow the real loudness envelope of each voice line.
- Story: hold-to-talk -> reorder coffee in Safari (orders -> Buy it again -> qty 2 -> cart -> Apple Pay + Touch ID -> confirmation) -> text Maya in Messages (type, send, Delivered, typing dots, reply) -> the notch morphs into the end card.
- The keystroke HUD (control-option-space) is a post-production overlay, like a screencast tool. It shows the user holding the talk key.
- Shop "Northbound Coffee" and every person in it are fictional. Product photos and avatars were generated with ElevenLabs flows (gemini-3-pro-image).

## Audio
- Human: ElevenLabs voice Roger, model eleven_v4. FRIDAY: voice Alice, eleven_v4. Commands are in `assets/voice/commands.log`.
- SFX: eleven_text_to_sound_v2. Music: ElevenLabs music_v2_5, ducked to 0.13 under the dialogue and raised for the end card.
- The audio was measured with `hyperframes audio`, not listened to.

## Warnings kept on purpose
- text_below_floor: real macOS UI is small. Camera punch-ins (1.18x-1.9x) carry the text a viewer needs to read.
- line_unread: background details (menu items, the Apple Pay address) are not meant to be read.
- escaped_container: older Messages history sits above the fold on purpose.

## Weakest shot / next time
- The Safari start page (8.0-10.0 s) is plain. It could show a real Favorites grid.
- Camera moves have no motion blur.
