import AppKit
import Foundation
import FridayChat
import FridayUI

setbuf(stdout, nil)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

private let options = DemoOptions.parse(arguments: CommandLine.arguments)

if let appearanceName = options.appearance {
    app.appearance = NSAppearance(named: appearanceName)
}
if let style = options.glassStyle {
    GlassSettings.style = style
}
if let clarity = options.clarity {
    GlassSettings.clarity = clarity
}
UserDefaults.standard.set((options.avatar ?? .classic).rawValue, forKey: FaceSettings.avatarKey)
UserDefaults.standard.set((options.eyeColor ?? .white).rawValue, forKey: FaceSettings.colorKey)
UserDefaults.standard.set((options.mood ?? .happy).rawValue, forKey: FaceSettings.moodKey)

MainActor.assumeIsolated {
    let state = AppState.shared

    state.perform = { action in
        print("DEMO_ACTION \(action.rawValue)")
        if action == .chat && !state.nudge.isEmpty {
            state.nudge = ""
        }
    }

    state.sendChat = { text in
        print("DEMO_CHAT_SEND \(text)")
        state.chat.append(ChatLine(fromUser: true, text: text))
        state.chat.append(ChatLine(fromUser: false, text: ""))
        state.chatReplying = true
        state.chatAction = "Checking open windows…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            MainActor.assumeIsolated {
                state.chatReplying = false
                state.chatAction = ""
                state.chat[state.chat.count - 1].message.text = "Got it — I checked your open windows and updated your notes."
            }
        }
    }

    state.sendChatMessage = { text, images, files in
        print("DEMO_CHAT_SEND \(text) images=\(images.count) files=\(files.count)")
        state.chat.append(ChatLine(
            fromUser: true,
            text: text,
            images: images.map { $0.base64EncodedString() },
            files: files
        ))
        state.chat.append(ChatLine(fromUser: false, text: ""))
        state.chatReplying = true
        state.chatAction = "Checking open windows…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            MainActor.assumeIsolated {
                state.chatReplying = false
                state.chatAction = ""
                state.chat[state.chat.count - 1].message.text = "Got it — I checked your open windows and updated your notes."
            }
        }
    }

    state.newChat = {
        print("DEMO_NEW_CHAT")
        state.chat = []
        state.chatReplying = false
        state.chatAction = ""
    }

    state.submitPrompt = { submission in
        print("DEMO_PROMPT_SUBMIT id=\(submission.itemID) mode=\(submission.mode.rawValue) answers=\(submission.answers.count) text=\(submission.text)")
        state.prompts.removeAll { $0.id == submission.itemID }
    }

    state.dismissPrompt = { id in
        print("DEMO_PROMPT_DISMISS id=\(id)")
        state.prompts.removeAll { $0.id == id }
    }

    state.markPromptInteracted = { id in
        print("DEMO_PROMPT_INTERACT id=\(id)")
    }

    if options.fridayOnboarding {
        @MainActor
        func captureFridayScreen(to path: String, label: String) -> Never {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-x", path]
            try? proc.run()
            proc.waitUntilExit()
            let ok = proc.terminationStatus == 0
            print("FRIDAY_SCREEN_SHOT \(ok ? "PASS" : "FAIL") \(label) \(path)")
            FridayOnboardingCoordinator.shared.close()
            exit(ok ? 0 : 1)
        }
        if !options.fridayClean {
            app.setActivationPolicy(.regular)
            IslandController.shared.install(state: state)
        }
        if let dir = options.fridayShotsDir {
            Task { @MainActor in
                let ok = await FridayOnboardingCoordinator.shared.captureAllMatrix(into: URL(fileURLWithPath: dir))
                FridayOnboardingCoordinator.shared.close()
                exit(ok ? 0 : 1)
            }
        } else if let flightAt = options.fridayFlightAt {
            FridayOnboardingCoordinator.shared.show(initialStep: .whatIsFriday, clean: false)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                FridayOnboardingCoordinator.shared.flyMarkToIsland(pausedAt: flightAt)
                if let screenShot = options.fridayScreenShot {
                    try? await Task.sleep(for: .milliseconds(350))
                    captureFridayScreen(to: screenShot, label: "flight")
                }
            }
        } else {
            FridayOnboardingCoordinator.shared.show(initialStep: options.fridayStep, clean: options.fridayClean)
            if let screenShot = options.fridayScreenShot {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(900))
                    captureFridayScreen(to: screenShot, label: options.fridayStep?.rawValue ?? "default")
                }
            } else if let shot = options.fridayShot {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(550))
                    let ok = await FridayOnboardingCoordinator.shared.captureCurrentWindow(to: URL(fileURLWithPath: shot))
                    print("FRIDAY_SHOT \(ok ? "PASS" : "FAIL") \(options.fridayStep?.rawValue ?? "default") \(shot)")
                    FridayOnboardingCoordinator.shared.close()
                    exit(ok ? 0 : 1)
                }
            }
        }
    } else {
        IslandController.shared.install(state: state)
    }

    if let edge = options.edge {
        IslandController.shared.setEdge(edge, fraction: options.fraction, persist: false)
    }

    if options.nudge {
        state.nudge = options.nudgeText ?? "Gate changed to B14 for your 3:20 PM flight."
    }

    if let notchWidgetKind = options.notchWidgetDemo {
        let now = Date().timeIntervalSince1970
        let sampleMedia = NotchWidgetMediaState(
            active: true,
            isPlaying: true,
            trackID: "demo-track-1",
            title: options.track?.title ?? "Emagination (B - Side) (Remastered Edition)",
            cleanTitle: options.track?.title ?? "Emagination (B - Side)",
            artist: options.track?.artist ?? "Miami Horror",
            album: "Illumination",
            appName: "Spotify",
            bundleID: "com.spotify.client",
            duration: 243,
            elapsed: 98,
            elapsedTimestamp: now,
            playbackRate: 1.0,
            isShuffling: true,
            repeatMode: "all",
            isFavorited: true,
            isExplicit: true,
            artworkBase64: ProcessInfo.processInfo.environment["NOTCH_DEMO_ART"].flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)).base64EncodedString() } ?? "",
            artworkColorHex: "#F43F5E",
            artworkSecondaryHex: "#8B5CF6",
            waveform: [0.38, 0.78, 0.94, 0.62, 0.44]
        )
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "yyyy-MM-dd"
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let todayKey = dayFmt.string(from: today)
        let d2 = dayFmt.string(from: cal.date(byAdding: .day, value: 2, to: today) ?? today)
        let d5 = dayFmt.string(from: cal.date(byAdding: .day, value: 5, to: today) ?? today)
        let sampleEvents: [NotchWidgetCalendarEvent] = notchWidgetKind == "weather" ? [] : [
            NotchWidgetCalendarEvent(
                id: "ev-1",
                title: "Design Sync",
                startTime: now + 300,
                endTime: now + 2100,
                calendarTitle: "Work",
                colorHex: "#38BDF8",
                meetingURL: "https://meet.google.com/abc-defg-hij",
                meetingLabel: "Meet"
            ),
            NotchWidgetCalendarEvent(
                id: "ev-2",
                title: "Friday Ship Review",
                startTime: now + 5400,
                endTime: now + 7200,
                calendarTitle: "Product",
                colorHex: "#8DEB92"
            ),
        ]
        let sampleWeather = NotchWidgetWeatherState(
            available: true,
            temperatureC: 14,
            condition: "Partly Cloudy",
            symbol: "cloud.sun.fill",
            precipitationChance: 20,
            locationName: "Finnøy",
            isNight: false
        )
        let assetsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Friday/plugins/friday-notch-assets")
        let airpodsVideo = assetsDir.appendingPathComponent("airpods-pro-2.mp4").path
        var demoNotchWidget = NotchWidgetState(
            enabled: true,
            expanded: notchWidgetKind == "expanded" || notchWidgetKind == "weather",
            expandedMode: notchWidgetKind == "weather" ? .calendar : options.notchWidgetMode,
            hudProgressStyle: notchWidgetKind == "glow" ? "glow" : "stylized",
            calendarAuthorized: true,
            alwaysShowMonthView: true,
            showWeatherOnEmptyDay: true,
            media: sampleMedia,
            battery: NotchWidgetBatteryState(percentage: 86, isCharging: true, isPluggedIn: true, isLowPower: false, hasBattery: true),
            focus: NotchWidgetFocusState(active: notchWidgetKind == "focus", name: "Do Not Disturb", symbol: "moon.fill", colorHex: "#A855F7"),
            weather: sampleWeather,
            events: sampleEvents,
            monthIndicators: [todayKey: ["#38BDF8", "#8DEB92"], d2: ["#FCD34D"], d5: ["#FB7185", "#A855F7"]]
        )
        switch notchWidgetKind {
        case "hud", "volume", "glow":
            demoNotchWidget.hud = NotchWidgetHUDState(active: true, kind: "volume", value: 0.72, muted: false, label: "Sound", icon: "speaker.wave.3.fill", edgeDirection: notchWidgetKind == "glow" ? 1 : 0, edgeStretch: notchWidgetKind == "glow" ? 0.6 : 0, sequence: 1)
        case "brightness":
            demoNotchWidget.hud = NotchWidgetHUDState(active: true, kind: "brightness", value: 0.80, muted: false, label: "Display", icon: "sun.max.fill", sequence: 1)
        case "peek", "airpods":
            demoNotchWidget.peek = NotchWidgetPeekState(active: true, id: "p1", kind: "bluetooth", title: "AirPods Pro", subtitle: "Audio Connected", icon: "airpodspro", colorHex: "#8DEB92", badgeText: "94%", batteryPercent: 94, videoPath: FileManager.default.fileExists(atPath: airpodsVideo) ? airpodsVideo : "", sequence: 1)
        case "unlock", "lock":
            demoNotchWidget.peek = NotchWidgetPeekState(active: true, id: "p3", kind: "lock", title: "Unlocked", subtitle: "Welcome back", icon: "lock.open.fill", colorHex: "#7DD3FC", isUnlocking: true, sequence: 1)
        case "leave":
            demoNotchWidget.peek = NotchWidgetPeekState(active: true, id: "p4", kind: "leave", title: "Time to Leave · Design Studio", subtitle: "14 min drive", icon: "car.fill", colorHex: "#FCD34D", badgeText: "14m", sequence: 1)
        case "event":
            demoNotchWidget.peek = NotchWidgetPeekState(active: true, id: "p2", kind: "calendar", title: "Design Sync", subtitle: "In 5 min", icon: "calendar", colorHex: "#38BDF8", actionLabel: "Meet", actionURL: "https://meet.google.com/abc", sequence: 1)
        default:
            break
        }
        state.phase = .idle
        IslandController.shared.setForcedNotchWidget(demoNotchWidget)
        if notchWidgetKind == "open" {
            var opened = demoNotchWidget
            opened.expanded = true
            let closed = demoNotchWidget
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { IslandController.shared.setForcedNotchWidget(opened) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { IslandController.shared.setForcedNotchWidget(closed) }
        }
    }

    let sampleQuestionItem = IslandPromptItem(
        id: "demo-q-1",
        kind: .agentQuestion,
        agent: "omo",
        sessionID: "sess-friday-ui",
        sessionTitle: "Island prompts",
        cwd: "/Users/kristianvastveit/projects/FRIDAY",
        surface: "mac",
        preview: "Question: Which transport should relay agent events?",
        summary: "Choosing the event channel for live agent prompt updates.",
        questions: [
            PromptQuestion(
                id: "transport",
                header: "Transport",
                question: "Which transport should relay live agent prompts to the island?",
                options: [
                    PromptOption(
                        label: "Local Unix socket",
                        description: "Zero-config IPC in Application Support with sub-millisecond delivery."
                    ),
                    PromptOption(
                        label: "Loopback HTTP + SSE",
                        description: "Easy to inspect with curl and works across sandboxed helper tools."
                    ),
                    PromptOption(
                        label: "Distributed notifications",
                        description: "Lightweight macOS broadcast without maintaining a persistent connection."
                    )
                ],
                multiSelect: false
            ),
            PromptQuestion(
                id: "behaviors",
                header: "Behaviors",
                question: "Which prompt behaviors should be enabled by default?",
                options: [
                    PromptOption(
                        label: "Hover preview expansion",
                        description: "Expand the interactive card smoothly after a brief hover over the bubble."
                    ),
                    PromptOption(
                        label: "Soundless visual dot",
                        description: "Show an amber dot for questions and mint dot when a turn finishes."
                    ),
                    PromptOption(
                        label: "Ask Friday routing",
                        description: "Allow switching from Direct reply to Ask Friday for extra context."
                    )
                ],
                multiSelect: true
            )
        ]
    )

    let sampleFinishedItem = IslandPromptItem(
        id: "demo-fin-1",
        kind: .agentFinished,
        agent: "omo",
        sessionID: "sess-friday-build",
        sessionTitle: options.finished?.title ?? "Release build",
        cwd: "/Users/kristianvastveit/projects/FRIDAY",
        surface: "mac",
        preview: options.finished?.summary ?? "Mac app relaunched, push live, iOS build 266 on TestFlight",
        summary: options.finished?.summary ?? """
        - Mac app is fixed and relaunched with accurate idle detection.
        - Gateway push notifications are live on Cloud Run.
        - iOS build 266 is uploaded to TestFlight with Push enabled.
        """
    )

    let sampleShortFinishedItem = IslandPromptItem(
        id: "demo-fin-short",
        kind: .agentFinished,
        agent: "omo",
        sessionID: "sess-ios-ship",
        sessionTitle: "iOS deploy",
        cwd: "/Users/kristianvastveit/projects/FRIDAY",
        surface: "mac",
        preview: "iOS build 266 is uploaded to TestFlight.",
        summary: "iOS build 266 is uploaded to TestFlight."
    )

    let longQuestionItem = IslandPromptItem(
        id: "demo-long-q-1",
        kind: .agentQuestion,
        agent: "omo",
        sessionID: "sess-long-test",
        sessionTitle: "Refactor auth & offline sync",
        cwd: "/Users/kristianvastveit/projects/FRIDAY",
        surface: "desktop",
        preview: "How should we structure the multi-device session sync and conflict resolution?",
        summary: "When both Mac and iPhone edit the same thread offline before reconnecting, we need a clear conflict policy so messages and tool results are never lost or duplicated.",
        questions: [
            PromptQuestion(
                id: "sync",
                header: "Conflict Policy",
                question: "How should we handle conflicting offline edits across Mac and iPhone when both devices reconnect to Cloud Context after working independently for several hours with interleaved tool calls?",
                options: [
                    PromptOption(
                        label: "Timestamp-ordered merge with per-message UUID deduplication",
                        description: "Preserves every user turn and assistant reply from both devices by merging arrays by stable message UUID and sorting chronologically, while flagging divergent branches cleanly."
                    ),
                    PromptOption(
                        label: "Fork into a second branch chat automatically on 409 conflict",
                        description: "Keeps the primary thread linear and untouched while creating a sibling chat holding the offline device's local turns so nothing is silently overwritten or interleaved out of order."
                    ),
                    PromptOption(
                        label: "Last-writer-wins with local backup snapshot before overwrite",
                        description: "Simplest protocol semantics; saves a recoverable local JSON snapshot of the overwritten draft before accepting the remote version from Cloud Context."
                    ),
                    PromptOption(
                        label: "Prompt the user to pick local vs remote per conflicting thread",
                        description: "Blocks background sync for that specific thread until you explicitly choose which version to keep in the chat header banner."
                    )
                ],
                multiSelect: false
            ),
            PromptQuestion(
                id: "notify",
                header: "Notifications",
                question: "Which events should also notify your phone?",
                options: [
                    PromptOption(label: "Agent questions", description: "Always push when waiting on your choice."),
                    PromptOption(label: "Task finishes", description: "Push when a long turn completes.")
                ],
                multiSelect: true
            )
        ]
    )

    let dockedDemoAgents: [IslandPromptItem] = [
        IslandPromptItem(
            id: "agent-dock-1",
            kind: .agentQuestion,
            agent: "omo",
            sessionID: "sess-auth-review",
            sessionTitle: "Auth review",
            cwd: "/Users/kristianvastveit/projects/FRIDAY",
            surface: "tui",
            preview: "Question: Should token refresh retry on 503?",
            summary: "Deciding retry backoff policy for gateway token refresh.",
            questions: [
                PromptQuestion(
                    id: "retry",
                    header: "Retry",
                    question: "Should token refresh retry automatically on transient 503 responses?",
                    options: [
                        PromptOption(label: "Exponential backoff", description: "Retry up to 3 times with jitter before surfacing an error."),
                        PromptOption(label: "Single immediate retry", description: "Retry once right away, then fall back to offline notice."),
                        PromptOption(label: "Fail fast", description: "Surface the outage immediately without background retries.")
                    ],
                    multiSelect: false
                )
            ],
            createdAt: Date().addingTimeInterval(-10)
        ),
        IslandPromptItem(
            id: "agent-dock-2",
            kind: .agentFinished,
            agent: "omo",
            sessionID: "sess-search-idx",
            sessionTitle: "Search index",
            cwd: "/Users/kristianvastveit/projects/FRIDAY",
            surface: "desktop",
            preview: "Rebuilt BM25 index across 142 notes in 18 ms.",
            summary: """
            - Rebuilt local BM25 recall index across 142 notes in 18 ms.
            - Verified top-5 recall precision on memory fixtures.
            """,
            createdAt: Date().addingTimeInterval(-20)
        ),
        IslandPromptItem(
            id: "agent-dock-3",
            kind: .agentQuestion,
            agent: "omo",
            sessionID: "sess-ui-polish",
            sessionTitle: "Island motion",
            cwd: "/Users/kristianvastveit/projects/FRIDAY",
            surface: "tui",
            preview: "Question: Keep spring bounce on wall dock shift?",
            summary: "Tuning docked eye pod animation when the island widens.",
            questions: [
                PromptQuestion(
                    id: "motion",
                    header: "Motion",
                    question: "How should docked pods move when Friday's island widens?",
                    options: [
                        PromptOption(label: "Crisp ease-out", description: "260 ms smooth glide without overshoot."),
                        PromptOption(label: "Light spring", description: "Match the island's hover spring feel.")
                    ],
                    multiSelect: false
                )
            ],
            createdAt: Date().addingTimeInterval(-30)
        ),
        IslandPromptItem(
            id: "agent-dock-4",
            kind: .agentFinished,
            agent: "Friday",
            sessionID: "sess-ci-watch",
            sessionTitle: "Release build",
            cwd: "/Users/kristianvastveit/projects/FRIDAY",
            surface: "mac",
            preview: "macOS build green and MiniChatTests passed.",
            summary: "macOS build green and all MiniChatTests passed cleanly.",
            createdAt: Date().addingTimeInterval(-40)
        )
    ]

    let runningDemoAgents: [RunningAgentJob] = [
        RunningAgentJob(
            id: "agent-run-tests",
            name: "Test suite",
            step: "Running MiniChatTests and layout checks",
            stepIndex: 1,
            totalSteps: 3,
            progress: 0.62,
            startedAt: Date().addingTimeInterval(-18)
        ),
        RunningAgentJob(
            id: "agent-run-notes",
            name: "Docs sync",
            step: "Updating FridayUI layout notes",
            stepIndex: 0,
            totalSteps: 2,
            progress: 0.35,
            startedAt: Date().addingTimeInterval(-42)
        )
    ]

    if options.zoo {
        let baseZooAgents: [RunningAgentJob] = [
            RunningAgentJob(
                id: "zoo-omo-scroll",
                name: "Fix chat scroll",
                agent: "omo",
                step: "Working…",
                latestOutput: "$ swift test --filter ScrollPerfTests\nRunning 6 tests...\n✓ testBottomAnchorStability (14 ms)\n✓ testHighVelocityWheel (28 ms)\nEditing Sources/FridayUI/DropComposerView.swift (lines 412-438)...",
                canSteer: true,
                startedAt: Date().addingTimeInterval(-35)
            ),
            RunningAgentJob(
                id: "zoo-pi-auth",
                name: "Audit token refresh",
                agent: "pi",
                step: "Working…",
                latestOutput: "Inspecting server/index.ts refresh middleware...\nFound missing 401 retry guard on /v1/turns.",
                canSteer: false,
                startedAt: Date().addingTimeInterval(-20)
            ),
            RunningAgentJob(
                id: "zoo-claude-docs",
                name: "Update release notes",
                agent: "claude",
                step: "Working…",
                latestOutput: "Drafting changelog entries from git log main..HEAD...",
                canSteer: true,
                startedAt: Date().addingTimeInterval(-8)
            ),
        ]
        let zooAgents = (0..<(options.zooCount ?? baseZooAgents.count)).map { i in
            let base = baseZooAgents[i % baseZooAgents.count]
            guard i >= baseZooAgents.count else { return base }
            return RunningAgentJob(
                id: "\(base.id)-\(i)", name: base.name, agent: ["omo", "pi", "claude", "codex", "casual"][i % 5] + "\(i)",
                step: base.step, latestOutput: base.latestOutput, canSteer: base.canSteer, startedAt: base.startedAt
            )
        }
        state.runningAgents = zooAgents
        AgentZooController.shared.install(state: state)
        AgentZooController.shared.setPlacement(DropPlacement(edge: options.edge ?? .right, fraction: options.fraction), animated: false, persist: false)
        if options.zooHover {
            AgentZooController.shared.setForcedHover(true)
        }
        if let pointer = options.zooPointer {
            AgentZooController.shared.setForcedPointer(fraction: pointer)
        }
        if let zooShot = options.zooShot {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                MainActor.assumeIsolated {
                    let zooFrame = AgentZooController.shared.currentFrame
                    let windows = NSApp.windows.filter { $0.isVisible && $0.frame == zooFrame }
                    let union = windows.map(\.frame).reduce(CGRect.null) { $0.union($1) }
                    if !union.isNull, union.width > 1, union.height > 1 {
                        let pad: CGFloat = 18
                        let canvasSize = CGSize(width: ceil(union.width + pad * 2), height: ceil(union.height + pad * 2))
                        let image = NSImage(size: canvasSize)
                        image.lockFocus()
                        NSColor(calibratedWhite: 0.14, alpha: 1.0).setFill()
                        NSBezierPath(rect: CGRect(origin: .zero, size: canvasSize)).fill()
                        for w in windows {
                            guard let view = w.contentView else { continue }
                            view.layoutSubtreeIfNeeded()
                            let b = view.bounds
                            if let rep = view.bitmapImageRepForCachingDisplay(in: b) {
                                view.cacheDisplay(in: b, to: rep)
                                let dest = CGRect(
                                    x: w.frame.minX - union.minX + pad,
                                    y: w.frame.minY - union.minY + pad,
                                    width: w.frame.width,
                                    height: w.frame.height
                                )
                                rep.draw(in: dest)
                            }
                        }
                        image.unlockFocus()
                        if let tiff = image.tiffRepresentation,
                           let bmp = NSBitmapImageRep(data: tiff),
                           let png = bmp.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: zooShot))
                        }
                    }
                    NSApp.terminate(nil)
                }
            }
        }
    } else if options.agentHome {
        AgentEyesController.shared.setStaticMode(true)
        state.runningAgents = runningDemoAgents
        state.prompts = dockedDemoAgents
    } else if options.agentHomeEmpty {
        AgentEyesController.shared.setStaticMode(true)
        state.runningAgents = []
        state.prompts = []
        state.localAgentPrompts = []
    } else if options.agents || options.agentOpen != nil {
        AgentEyesController.shared.setStaticMode(true)
        state.prompts = dockedDemoAgents
    } else if options.agentQuestion {
        AgentEyesController.shared.setStaticMode(true)
        state.prompts = [sampleQuestionItem, sampleFinishedItem]
    } else if options.agentLongQuestion {
        AgentEyesController.shared.setStaticMode(true)
        state.prompts = [longQuestionItem]
    } else if options.agentShortFinished {
        AgentEyesController.shared.setStaticMode(true)
        state.prompts = [sampleShortFinishedItem]
    } else if options.agentFinished {
        AgentEyesController.shared.setStaticMode(true)
        state.prompts = [sampleFinishedItem]
    } else if options.agentNotice {
        AgentEyesController.shared.setStaticMode(true)
        state.prompts = [sampleQuestionItem, sampleFinishedItem]
    }

    if let lines = options.chatLines {
        state.chat = lines.map { ChatLine(fromUser: $0.fromUser, text: $0.text) }
        state.chatReplying = options.replying
        if options.replying {
            state.chat.append(ChatLine(fromUser: false, text: ""))
            state.chatAction = options.actionOverride ?? ""
        }
    } else if (options.compose || options.animateComposeDelay != nil) && !options.emptyChat {
        state.chat = [
            ChatLine(fromUser: true, text: "What’s left on my list before 3 PM?"),
            ChatLine(fromUser: false, text: "Two things: **Review Q2 pricing sheet** and reply to Sara about the Thursday launch notes."),
            ChatLine(fromUser: true, text: "Check if Chrome still has the pricing sheet open.")
        ]
        if options.replying {
            state.chat.append(ChatLine(fromUser: false, text: ""))
            state.chatReplying = true
            state.chatAction = options.actionOverride ?? "Reading Google Chrome"
        } else {
            var answer = ChatLine(fromUser: false, text: "Yes, it’s open in your second Chrome tab.\n\n### To revert the file\n* **Whole file:** press `Space g h R`\n* **One hunk:** press `Space g h r`\n\n```vim\n:e!\n```\n\n---\n\nPress **u** to undo step by step.")
            answer.message.thoughtSeconds = 3
            answer.message.thought = "Checking which Chrome tab holds the pricing sheet."
            answer.message.queries = ["vim revert file to last save"]
            answer.message.sources = [ChatSource(url: "https://vimhelp.org/editing.txt.html", title: "vimhelp.org", site: "vimhelp.org")]
            state.chat.append(answer)
        }
    }

    let stages: [DemoStage] = [
        DemoStage(phase: .idle, duration: 2.2, caption: "", actionText: "", errorText: ""),
        DemoStage(phase: .connecting, duration: 2.6, caption: "", actionText: "", errorText: ""),
        DemoStage(phase: .listening, duration: 3.4, caption: "", actionText: "", errorText: ""),
        DemoStage(phase: .listening, duration: 2.6, caption: "Check my calendar and open Safari for flights to Tokyo", actionText: "", errorText: ""),
        DemoStage(phase: .thinking, duration: 3.0, caption: "", actionText: "", errorText: ""),
        DemoStage(phase: .acting, duration: 2.6, caption: "", actionText: "Opening Safari", errorText: ""),
        DemoStage(phase: .acting, duration: 2.6, caption: "", actionText: "Checking Calendar events", errorText: ""),
        DemoStage(phase: .speaking, duration: 3.4, caption: "On it. Your Tuesday afternoon is clear, and I pulled up three nonstop flights.", actionText: "", errorText: ""),
        DemoStage(phase: .speaking, duration: 2.8, caption: "Want me to hold the 11:20 AM departure on ANA?", actionText: "", errorText: ""),
        DemoStage(phase: .error, duration: 3.2, caption: "", actionText: "", errorText: "Lost connection to voice server")
    ]

    @MainActor
    func applyFixedPhase(_ phase: AgentPhase) {
        state.phase = phase
        state.micClosed = options.micClosed
        state.micLevel = 0
        state.outLevel = 0
        switch phase {
        case .idle:
            state.caption = options.captionOverride ?? ""
            state.actionText = options.actionOverride ?? ""
            state.errorText = options.errorOverride ?? ""
        case .connecting, .listening, .thinking:
            state.caption = options.captionOverride ?? ""
            state.actionText = ""
            state.errorText = ""
        case .speaking:
            state.caption = options.captionOverride ?? "On it. Your Tuesday afternoon is clear."
            state.actionText = ""
            state.errorText = ""
        case .acting:
            state.caption = options.captionOverride ?? ""
            state.actionText = options.actionOverride ?? "Opening Safari"
            state.errorText = ""
        case .error:
            state.caption = ""
            state.actionText = ""
            state.errorText = options.errorOverride ?? "Lost connection to voice server"
        }
    }

    @MainActor
    func applyStage(_ stage: DemoStage) {
        state.phase = stage.phase
        state.caption = stage.caption
        state.actionText = stage.actionText
        state.errorText = stage.errorText
    }

    var stageIndex = 0
    var elapsedInStage: TimeInterval = 0
    var simTime: Double = 0

    if options.holdsStaticState {
        let phase = options.fixedPhase ?? (options.cursor ? .acting : .idle)
        applyFixedPhase(phase)
        if let program = options.ink, let screen = NSScreen.main ?? NSScreen.screens.first {
            let overlay = InkOverlay.shared
            overlay.invisible = options.inkHidden
            overlay.dismissOnInput = options.inkShot == nil
            let shoot = { (delay: TimeInterval) in
                guard let shot = options.inkShot else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    MainActor.assumeIsolated {
                        overlay.snapshot(to: URL(fileURLWithPath: shot)) { saved in
                            print("INK_SHOT \(saved)")
                            exit(saved ? 0 : 1)
                        }
                    }
                }
            }
            overlay.log = { text in
                print("INK_LOG \(text)")
            }
            overlay.dismissed = {
                print("INK_DISMISSED")
            }
            overlay.finished = { errors in
                print("INK_DONE errors=\(errors)")
                if options.inkShotAfter == nil { shoot(0.5) }
            }
            if overlay.begin(on: screen) {
                overlay.feed(program, done: true)
                if let delay = options.inkShotAfter { shoot(delay) }
            } else if options.inkShot != nil {
                exit(3)
            }
        }
        if options.cursor {
            let bounds = NSScreen.screens.first?.frame ?? .zero
            Thread.detachNewThread {
                var point = CGPoint(x: bounds.midX, y: bounds.midY)
                while true {
                    let target = CGPoint(x: .random(in: bounds.width * 0.15...bounds.width * 0.85), y: .random(in: bounds.height * 0.2...bounds.height * 0.85))
                    CursorHalo.glide(from: point, to: target) { _ in }
                    point = target
                    usleep(70_000)
                    CursorHalo.press(at: target)
                    usleep(useconds_t.random(in: 450_000...1_400_000))
                }
            }
        }
        if let delay = options.animateHoverDelay {
            IslandController.shared.triggerAnimatedHover(after: delay, action: options.hoverAction)
            print("DEMO_ARMED")
        } else if let delay = options.animateComposeDelay {
            IslandController.shared.triggerAnimatedCompose(after: delay, draft: options.draftOverride ?? "")
            print("DEMO_ARMED")
        } else if let openIndex = options.agentOpen {
            IslandController.shared.setForcedAgentPromptOpen(index: openIndex - 1)
        } else if options.agentHome || options.agentHomeEmpty {
            IslandController.shared.setForcedAgentHome(true)
        } else if options.agentLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                MainActor.assumeIsolated {
                    print("DEMO_AGENT_LAUNCH_START")
                    AgentEyesController.shared.sendOff(id: "demo-agent-launch", name: options.launch?.name ?? "Research", duration: 1.0)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                MainActor.assumeIsolated {
                    let item = IslandPromptItem(
                        id: "demo-agent-launch",
                        kind: .agentFinished,
                        agent: options.launch?.name ?? "Research",
                        sessionID: "demo-agent-launch",
                        sessionTitle: options.launch?.title ?? "Flight check",
                        preview: options.launch?.summary ?? "Found two nonstop departures tomorrow morning.",
                        summary: options.launch?.summary ?? "Found two nonstop departures tomorrow morning with seats open."
                    )
                    state.upsertLocalAgentPrompt(item)
                    print("DEMO_AGENT_LAUNCH_DOCKED")
                }
            }
        } else if options.agentLaunchNotify {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                MainActor.assumeIsolated {
                    print("DEMO_AGENT_NOTIFY_POST")
                    NotificationCenter.default.post(
                        name: Notification.Name("FridayAgentLaunch"),
                        object: nil,
                        userInfo: [
                            "id": "demo-notify-agent",
                            "name": "Build Check",
                            "prompt": "Verify targets and tests",
                            "steps": ["Compiled Friday and IslandDemo", "Ran MiniChatTests green"],
                            "stepDuration": 1.1
                        ]
                    )
                }
            }
        } else if options.compose {
            IslandController.shared.setForcedCompose(true, draft: options.draftOverride ?? "", focus: false)
            if options.projects {
                let root = FileManager.default.currentDirectoryPath
                state.projects = [
                    DropProject(title: "FRIDAY", path: root, iconPath: root + "/Assets/AppIcon.png"),
                    DropProject(title: "friday-chat", path: NSHomeDirectory() + "/projects/friday-chat", letters: "FC", color: "sky"),
                    DropProject(title: "Harry-website", path: NSHomeDirectory() + "/projects/Harry-website", emoji: "\u{1F332}"),
                    DropProject(title: "musicroom", path: NSHomeDirectory() + "/projects/musicroom", letters: "MM", color: "green"),
                ]
                state.dropProjectPath = root
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { state.projectPickerOpen = true }
            }
        } else if options.agentQuestion || options.agentLongQuestion || options.agentFinished || options.agentShortFinished {
            IslandController.shared.setForcedPromptExpanded(true)
        } else if options.agentNotice {
            IslandController.shared.setForcedPromptExpanded(false)
        } else if options.hover {
            IslandController.shared.setForcedHover(true, action: options.hoverAction ?? .chat, showTooltip: true)
        }
        if options.demoHoop {
            let hoopEdge: DropEdge = options.edge == .left ? .left : .right
            IslandController.shared.showDemoHoop(edge: hoopEdge)
            print("DEMO_HOOP_READY")
            let vis = IslandController.shared.visibleFrame
            let sf = IslandController.shared.screenFrame
            let centerY = min(max(vis.minY + vis.height * 0.58, vis.minY + 130), vis.maxY - 120)
            let rimY = round(centerY - 56) + 28
            let rimCenterX = hoopEdge == .right ? (sf.maxX - 10 - 4 - 41) : (sf.minX + 10 + 4 + 41)
            let shotOrigin = CGPoint(x: rimCenterX + (hoopEdge == .right ? -240 : 240), y: rimY - 30)
            let vx: CGFloat = hoopEdge == .right ? 365 : -365
            let vy: CGFloat = 840

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                MainActor.assumeIsolated {
                    print("DEMO_HOOP_SHOT 1")
                    IslandController.shared.launchDemoThrow(from: shotOrigin, velocity: CGVector(dx: vx, dy: vy), autoDismissHoop: false)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                MainActor.assumeIsolated {
                    print("DEMO_HOOP_STREAK \(IslandController.shared.hoopStreak)")
                    print("DEMO_HOOP_SHOT 2")
                    IslandController.shared.launchDemoThrow(from: shotOrigin, velocity: CGVector(dx: vx, dy: vy), autoDismissHoop: false)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.1) {
                MainActor.assumeIsolated {
                    print("DEMO_HOOP_STREAK \(IslandController.shared.hoopStreak)")
                }
            }
        } else if options.demoThrow {
            let vis = IslandController.shared.visibleFrame
            let start = CGPoint(x: vis.minX + vis.width * 0.16, y: vis.minY + vis.height * 0.65)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                MainActor.assumeIsolated {
                    print("DEMO_THROW_LAUNCH 1")
                    IslandController.shared.launchDemoThrow(from: start, velocity: CGVector(dx: 760, dy: 420), autoDismissHoop: true)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.50) {
                MainActor.assumeIsolated {
                    let catchPt = CGPoint(x: vis.minX + vis.width * 0.34, y: vis.minY + vis.height * 0.68)
                    let wasFlying = IslandController.shared.isFlying
                    IslandController.shared.simulateCatch(at: catchPt)
                    print("DEMO_CATCH wasFlying=\(wasFlying) nowFlying=\(IslandController.shared.isFlying)")
                    IslandController.shared.launchDemoThrow(from: catchPt, velocity: CGVector(dx: 540, dy: 340), autoDismissHoop: true)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                MainActor.assumeIsolated {
                    let p = IslandController.shared.placement
                    print("DEMO_THROW_LANDED edge=\(p.edge.rawValue) fraction=\(String(format: "%.2f", p.fraction)) flying=\(IslandController.shared.isFlying)")
                }
            }
        }
    } else {
        applyStage(stages[0])
    }

    if let screenShotPath = options.screenShotPath, let screen = NSScreen.main {
        DispatchQueue.main.asyncAfter(deadline: .now() + options.shotAfter) {
            MainActor.assumeIsolated {
                let scale = screen.backingScaleFactor * options.shotScale
                let frame = screen.frame
                guard let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(frame.width * scale), pixelsHigh: Int(frame.height * scale),
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
                ) else { NSApp.terminate(nil); return }
                rep.size = frame.size
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                let windows = NSApp.windows
                    .filter { $0.isVisible && $0.frame.intersects(frame) }
                    .sorted { $0.orderedIndex > $1.orderedIndex }
                for w in windows {
                    guard let view = w.contentView else { continue }
                    view.layoutSubtreeIfNeeded()
                    guard let viewRep = NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale), pixelsHigh: Int(view.bounds.height * scale),
                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
                    ) else { continue }
                    viewRep.size = view.bounds.size
                    view.cacheDisplay(in: view.bounds, to: viewRep)
                    viewRep.draw(in: CGRect(x: w.frame.minX - frame.minX, y: w.frame.minY - frame.minY, width: w.frame.width, height: w.frame.height))
                }
                NSGraphicsContext.restoreGraphicsState()
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: screenShotPath))
                }
                NSApp.terminate(nil)
            }
        }
    }

    if let shotPath = options.shotPath {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            MainActor.assumeIsolated {
                if let win = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 10 }),
                   let view = win.contentView {
                    view.layoutSubtreeIfNeeded()
                    let bounds = view.bounds
                    if let rep = view.bitmapImageRepForCachingDisplay(in: bounds) {
                        view.cacheDisplay(in: bounds, to: rep)
                        if let png = rep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: shotPath))
                        }
                    }
                }
                NSApp.terminate(nil)
            }
        }
    }

    Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
        MainActor.assumeIsolated {
            simTime += 0.05

            if !options.holdsStaticState {
                elapsedInStage += 0.05
                if elapsedInStage >= stages[stageIndex].duration {
                    elapsedInStage = 0
                    stageIndex = (stageIndex + 1) % stages.count
                    applyStage(stages[stageIndex])
                }
            }

            switch state.phase {
            case .listening:
                state.micLevel = state.micClosed ? 0 : speechLevel(at: simTime, seed: 0.4)
                state.outLevel = 0
            case .speaking:
                state.micLevel = 0
                state.outLevel = speechLevel(at: simTime, seed: 2.1)
            default:
                state.micLevel = 0
                state.outLevel = 0
            }
        }
    }
}

app.run()
