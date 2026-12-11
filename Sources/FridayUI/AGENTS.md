# Sources/FridayUI - island, drop and shared glass

Library target (47 Swift files, ~19k lines incl. `FridayOnboarding/`) with the public UI types imported by the app (29 files), `IslandDemo` and `Tests/FridayUITests`. Own file: separate module with a public API (`GlassSettings` ~50 app uses) and its own layout and motion rules. Also covers `Sources/IslandDemo` and `Tests/FridayUITests` (too small for their own files).

## WHERE TO LOOK
| Task | Location | Notes |
|------|----------|-------|
| Agent <-> UI contract | `AppState.swift` | `AgentPhase` (idle, connecting, listening, thinking, speaking, acting, error), published fields, callbacks (`perform`, `sendChat`, ...), `IslandPromptItem`/`PromptQuestion`/`PromptOption` cards, `RunningAgentJob`, `FridayWindows` (own windows kept in screenshots; every other Friday window is left out) |
| Panel, frames, hover/compose/home/drag | `IslandController.swift` (2.6k lines) | `DropPanel`, `IslandModel.canvasMode`, `IslandSurfaceLayout.resolve` (every surface size), `computeFrame`, `animatePanel`; secondary `IslandController()` per sub-agent task (`installHead`), torn down by `remove()` |
| Sub-agent heads | `IslandHeads.swift` | heads stack in arrival order on the edge opposite Friday (8 pt gap, squeezed to fit); the head under the pointer or with an open card stays put while the rest pack around its real height; one card open at a time (`claimHeadCard`), and a card with a draft or answers is not taken over by hover; a finished card open 5 s or more is marked read when another head takes over |
| Content per mode | `IslandView.swift` `IslandRootView` | compact, hover, compose, agentHome, dragging |
| Throw, dock, hoop | `IslandPhysics.swift`, `IslandBallPhysics.swift`, `IslandHoop.swift` | `BallPhysics` (120 Hz, 2 substeps), `DragTracker`, `DockFloor`, `HoopGeometry` |
| Agent surfaces | `AgentHome.swift`, `AgentZoo.swift` (+ `AgentZooLayout.swift`, `AgentZooViews.swift`), `AgentEyes.swift`, `AgentPodWindow.swift`, `AgentTooltipWindow.swift`, `AgentFlightWindow.swift` | Agent Home (running, waiting, finished, quick actions) opens on a click anywhere on the zoo; `AgentZooController` docked pill (`friday.agentZoo.placement.v1`); hovered pill keeps up to 360 pt of spacing and, once crowded, magnifies faces near the pointer Dock-style (`AgentZooLayout.slotLayout`), hover picks the nearest face; `AgentEyesController` pods and flights, anchored only to `IslandController.shared` |
| Tokens | `IslandTheme.swift`, `ScreenMetrics.swift` | `IslandTheme.Colors/Size/Spacing/Radius/Typography/Motion`, `IslandPalette`; `DropEdge`, `DropPlacement`, `ScreenMetrics` in `ScreenMetrics.swift` |
| Glass shared with the dashboard | `GlassSurface.swift` | `GlassSettings` (`friday.glass.style`/`clarity`), `GlassStyle`, `GlassWindowHostView`, `FridayGlassSurface`; native glass behind `#available(macOS 26, *)`, solid/veil fallback on 14-15 and Reduce Transparency |
| Chat blue (drop) | `IslandTheme.swift` `FridayChatColors` | dashboard mint is `FridayStyle` in the app target |
| Face and eyes | `FridayFace.swift` | re-exports `FridayChat` `FaceMood`, `EyeAvatar`, `EyeColor`, `FaceSettings`; `FridayFacePreview`, `AgentEyeLook` |
| Composer and bubbles | `DropComposerBar.swift`, `DropProjectPicker.swift`, `DropBubbleStackView.swift`, `DropPromptBubbleRow.swift`, `MiniChatSupport.swift` | `DropComposerBar` (`Casual | Complex` switch; while one is picked a viewfinder button adds a screenshot of the pointer's screen to the attachment strip via `AppState.captureScreenshot`), `DropProjectPicker`, `DropBubbleStackView`, `DropPromptBubbleRow` (Direct / Ask Friday), `MiniChatSizing` |
| Drop outline, hover icons | `NotchShape.swift`, `DropIcons.swift` | `DockedDropShape`, `DockedDropContourShape` |
| Ink overlay | `Ink.swift`, `InkEngine/` | `InkOverlay`: click-through full-screen `WKWebView` running a drawing program; `InkEngine` loads bundled `engine.js`, `pieces.js`, `solid*.js`, `hand.woff2` via `Bundle.module`, or `FRIDAY_INK_ENGINE=<dir>` |
| Pointer halo | `CursorHalo.swift` | computer-use pointer trail and press halo |
| Onboarding flow | `FridayOnboarding/` | `FridayOnboardingCoordinator` presents the pre-sign-in modal (skip on the first screen, eyes and colour, optional Dock icon, built-in extensions step (`FridayOnboardingInstall`: Friday Chat + omo, Friday Notch, Friday Line from the store index, each on unless unticked, installed in the background by `Onboarding.startBackgroundInstall`), model screen: sign-in, local models or own key), notch permissions (Friday's three, then each `permissions` entry of installed extensions' listings; each button asks macOS for real, and nothing may prompt before sign-in: `Onboarding.beforePermissions` keeps the screen check to a preflight and `Plugins.held` loads extensions only after this step), the welcome tour (each step completes on the real gesture via `Onboarding.noteGesture`; take-over only while a driving extension is installed, `FridayOnboardingState.tutorialSteps`), skip win-back, modal-to-island mark flight; no plans screen. Replay: menu **Run Onboarding** |
| Voice previews | `VoicePreviews/*.m4a` | six bundled samples; the voice picker comes before sign-in, so never generate them live |

## ISLANDDEMO (`swift run IslandDemo ...`)
- Island: `--phase <phase> [--edge left|right|top|bottom|notch] [--fraction f] [--hover] [--hover-action chat|dashboard] [--compose] [--empty-chat] [--projects] [--replying] [--draft t] [--nudge] [--nudge-text t] [--mic-closed] [--hover-after s] [--compose-after s] [--shot out.png]`. `--chat "u:..||f:.."` sets the chat lines, `--finished "Title|Summary"` the finished card, `--track "Title|Artist"` the notch song, and `--screen-shot out.png` writes every visible Friday window onto one transparent full-screen PNG at backing scale (film overlays); `--shot-scale n` renders it n times sharper, `--shot-after s` sets when it is taken, `--launch "Name|Title|Summary"` runs the agent launch with that agent. Pass `-AppleLanguages "(en)" -AppleLocale en_US` for English dates.
- Look: `--appearance light|dark --glass tinted|clear|solid --clarity f --avatar a --eye-color c --mood m [--caption|--action|--error t]`.
- Agents: `--agent-notice|--agent-question|--agent-long-question|--agent-finished|--agent-short-finished|--agents [--agent-open n]|--agent-home|--agent-home-empty|--agent-launch|--agent-launch-notify|--zoo [--zoo-hover] [--zoo-count n] [--zoo-pointer f] [--zoo-shot out.png]`.
- Motion and overlays: `--throw`, `--hoop`, `--cursor`, `--ink [program.js] [--ink-shot out.png] [--ink-shot-after n] [--ink-hidden]`.
- Onboarding: `--friday-onboarding [--friday-step s] [--friday-clean] [--friday-shot out.png] [--friday-shots-dir d] [--friday-flight [t]] [--friday-screen-shot out.png]` (`FRIDAY_RESOURCES_PATH=<dir>`). There is no `--onboarding`, `--lesson` or `--splash`.
- Tests: `swift test` runs `FridayUITests` (`IslandPhysicsTests`, `MiniChatTests`, `InkOverlayTests`; `@testable import FridayUI`).

## CONVENTIONS
- The app uses only `IslandController.shared.install` / `currentFrame` / `openCompose` (plus secondary heads). `setEdge`, `setPlacement`, `setForcedHover`, `setForcedCompose`, `setForcedAgentHome`, `triggerAnimated*` exist for `IslandDemo`.
- Clicking Friday's face (compact or hover) opens the small chat (`openCompose`); on a hardware notch, pressing the Notch artwork, waveform or peek opens it too, and while the chat is empty Friday Notch's expanded cards sit under the composer (`IslandSurfaceLayout.composeNotchWidget`) with a dashboard button right of the camera; clicking the zoo opens Agent Home (`AgentZooController.onOpen`); a sub-agent head's click toggles its own card. Hovering still opens the hover menu. Holding + dragging >= 5 pt keeps the orb drag/throw.
- A nudge (`AppState.nudge`) never floats: the closed island shows a dot, the hover strip and compose show the text, and it clears the first time the island closes after showing it. A quiet nudge (`AppState.quietNudge`, Friday's update notes) shows no dot or hover text, only in the chat a tap opens.
- Hover opens after `Motion.hoverOpenDelay` (0.35 s), closes 0.26 s after the pointer leaves. Placement persists under `friday.drop.placement.v1`, fraction clamped to 0.08...0.92.
- SwiftUI springs live in `IslandTheme.Motion`; panel frame moves use the custom damped spring in `animatePanel` (60 Hz), skipped under reduce motion.
- `IslandRootView` hard-codes `palette: .dark`. `IslandPalette.light` is literal RGB, separate from `Colors`.
- Overlay panels (`DropPanel`, `AgentZooPanel`, `AgentPodWindow`, `InkOverlay`, onboarding) are borderless `.nonactivatingPanel`, and the notch/edge ones return `frameRect` unclipped from `constrainFrameRect`. Only panels Live should see (agent pods, zoo) call `FridayWindows.include`.

## ANTI-PATTERNS
- Changing a size in one place: `IslandSurfaceLayout.resolve` literals must match `IslandView` frames (`Size.hoverWingWidth` 76, drag orb 44 in a 68 panel, face 30/32/34, hover button 24 with step 26).
- An empty trailing wing `.frame(width:)` collapses and slides the right eye behind the camera; keep the `Color.clear` wrapper in `hardwareNotchCompactContent`.
- On the notch the eyes shift left when hover opens; pointer QA must recompute their position after hover.
- The face blinks at ~1.5 s in `IslandDemo`; capture after 2 s or more.
- Esc is handled twice on `DropPanel` (`cancelOperation`, `performKeyEquivalent`); change both.
- `InkOverlay` must not dismiss on its own process's events or momentum / zero-delta scrolls (`InkOverlayTests`).
- A new view for sub-agents: reuse `IslandController`, `AppState`, `IslandPromptItem`.
