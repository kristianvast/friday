import AppKit
import FridayUI
import SwiftUI

@MainActor
enum DashboardSelftest {
    static func selftest() async -> Bool {
        guard Env.home != nil else {
            print("dashboard selftest requires scratch FRIDAY_HOME")
            return false
        }

        await seedScratchState()

        let defaults = UserDefaults.standard
        let savedDefaults = [GlassSettings.styleKey, GlassSettings.clarityKey, FaceSettings.hideDuringVideoKey]
            .map { ($0, defaults.object(forKey: $0)) }
        let savedIgnore = Capture.shared.ignoreList
        defer {
            for (key, value) in savedDefaults {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            Capture.shared.ignoreList = savedIgnore
            DashboardWindow.shared.model.previewConnections = nil
        }

        let model = DashboardModel()
        model.previewConnections = DashboardWindow.shared.model.previewConnections
        let host = NSHostingView(rootView: DashboardRootView(model: model))
        host.frame = NSRect(x: 0, y: 0, width: 920, height: 700)

        for page in DashboardPage.allCases {
            guard !page.title.isEmpty, !page.subtitle.isEmpty, !page.symbol.isEmpty else {
                print("dashboard: missing metadata for page \(page.rawValue)")
                return false
            }
            model.page = page
            host.layoutSubtreeIfNeeded()
            guard model.page == page, host.frame.width > 0, host.frame.height > 0 else {
                print("dashboard: failed to layout page \(page.rawValue)")
                return false
            }
        }
        model.page = .home
        host.layoutSubtreeIfNeeded()

        GlassSettings.style = .clear
        GlassSettings.clarity = 1.5
        guard GlassSettings.style == .clear, abs(GlassSettings.clarity - 1.0) < 0.001 else {
            print("dashboard: glass settings persistence/clamping failed")
            return false
        }
        GlassSettings.style = .solid
        GlassSettings.clarity = -0.2
        guard GlassSettings.style == .solid, abs(GlassSettings.clarity - 0.0) < 0.001 else {
            print("dashboard: glass settings lower clamp failed")
            return false
        }

        let beforeHide = FaceSettings.hidesDuringVideo
        FaceSettings.hidesDuringVideo = !beforeHide
        guard FaceSettings.hidesDuringVideo == !beforeHide else {
            print("dashboard: hide-during-video setting toggle failed")
            return false
        }

        Capture.shared.ignoreList = ["Slack", "1Password"]
        guard Capture.shared.ignoreList == ["Slack", "1Password"] else {
            print("dashboard: ignoreList update failed")
            return false
        }

        print("dashboard: verified \(DashboardPage.allCases.count) pages off-screen + settings state")
        return true
    }

    static func shot(_ args: [String]) async -> Bool {
        guard Env.home != nil else {
            print("dashboard-shot requires scratch FRIDAY_HOME")
            return false
        }

        var page: DashboardPage = .home
        var outputURL: URL?
        var appearanceName: NSAppearance.Name?
        var extensionID: String?
        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--extension", i + 1 < args.count {
                extensionID = args[i + 1]
                i += 2
            } else if arg == "--appearance", i + 1 < args.count {
                switch args[i + 1].lowercased() {
                case "light": appearanceName = .aqua
                case "dark": appearanceName = .darkAqua
                default: appearanceName = nil
                }
                i += 2
            } else if i == 0, let parsed = DashboardPage(rawValue: arg.lowercased()) {
                page = parsed
                i += 1
            } else if i == 0, !arg.hasPrefix("-"), !arg.contains("/"), !arg.hasSuffix(".png") {
                let valid = DashboardPage.allCases.map(\.rawValue).joined(separator: ", ")
                print("dashboard-shot: unknown page '\(arg)'. Valid pages: \(valid)")
                return false
            } else if outputURL == nil {
                outputURL = URL(fileURLWithPath: arg)
                i += 1
            } else {
                i += 1
            }
        }

        let targetURL = outputURL ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("friday-dashboard-\(page.rawValue).png")
        do {
            try FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            print("dashboard-shot: failed to create parent directory: \(error.localizedDescription)")
            return false
        }

        await seedScratchState()
        let previousAppearance = NSApp.appearance
        defer {
            NSApp.appearance = previousAppearance
            DashboardWindow.shared.model.previewConnections = nil
            DashboardWindow.shared.model.extensionPanel = nil
            DashboardWindow.shared.close()
            if extensionID != nil { Plugins.shared.shutdown() }
        }

        if let extensionID {
            await Plugins.shared.start(deliver: { _ in }).value
            if let problem = Plugins.shared.problems[extensionID] { print("dashboard-shot: \(extensionID): \(problem)") }
            DashboardWindow.shared.model.extensionPanel = extensionID
        }
        if let appearanceName {
            NSApp.appearance = NSAppearance(named: appearanceName)
        }
        DashboardWindow.shared.show(page: page, focus: false)
        guard let window = DashboardWindow.shared.window else { return false }
        window.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(appearanceName != nil ? 700 : 350))
        try? FileManager.default.removeItem(at: targetURL)
        let ok = await captureWindow(window, to: targetURL)
        print(ok ? "shot: \(targetURL.path)" : "failed shot: \(targetURL.path)")
        return ok
    }

    private static func seedScratchState() async {
        if Memory.shared.core.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Memory.shared.core = """
            - Based in Bergen, Norway.
            - Prefers concise answers without filler.
            - Uses Zed for Swift and TypeScript work.
            """
        }
        if Memory.shared.recent(limit: 5).isEmpty {
            Memory.shared.add(kind: "preference", text: "Prefers hold-to-talk when other people are nearby.")
            Memory.shared.add(kind: "fact", text: "Uses Google Chrome as the main browser with vertical tabs.")
            Memory.shared.add(kind: "procedure", text: "Run swift build --product Friday before bundling Friday.app.")
        }

        let store = ActivityStore.shared
        if (store.rows("SELECT count(*) AS count FROM snapshots").first?["count"] as? Int ?? 0) == 0 {
            let now = Date()
            let calendar = Calendar.current
            let dayStart = calendar.startOfDay(for: now)
            let samples: [(offset: TimeInterval, duration: TimeInterval, app: String, title: String, url: String, domain: String, content: String)] = [
                (-4200, 1800, "Zed", "DashboardMemoryPages.swift — friday", "", "", "struct TimelinePage: View { // wiring today's summary and recent activity }"),
                (-1900, 1200, "Google Chrome", "GitHub — Friday PR #14", "https://github.com/friday/pull/14", "github.com", "Reviewing memory dashboard layout and MCP server tool names."),
                (-360, 300, "Notes", "Launch checklist", "", "", "Confirm selftests pass and check every dashboard screenshot."),
            ]
            for (idx, sample) in samples.enumerated() {
                let end = max(dayStart.addingTimeInterval(60), now.addingTimeInterval(sample.offset))
                let start = max(dayStart, end.addingTimeInterval(-sample.duration))
                store.record(
                    app: sample.app, title: sample.title, url: sample.url, domain: sample.domain,
                    content: sample.content, focusRole: "", focusName: "",
                    fingerprint: "seed-\(idx)", at: end, since: start, sameContent: false
                )
            }
            _ = store.write(
                "INSERT OR REPLACE INTO chronicle(level,period_key,summary_text,snapshot_ids,is_dirty) VALUES('day',?,?,?,0)",
                [dayStart.timeIntervalSince1970,
                 "Built the new Memory dashboard views in Zed, reviewed Friday PR #14 on GitHub, and updated the launch checklist in Notes.",
                 "1,2,3"]
            )
        }

        Proactive.shared.start(deliver: { _ in })
        if Proactive.shared.reminders.isEmpty {
            Proactive.shared.morningBrief = true
            _ = await Proactive.runTool("set_reminder", ["text": "Send the signed lease to Sara", "in_minutes": 90])
            _ = await Proactive.runTool("set_reminder", ["text": "Review weekly priorities", "in_minutes": 1440, "repeat": "daily"])
            _ = Proactive.shared.nudge("Friday now remembers what you work on locally. Try asking “what was I doing this morning?”")
        }

        if Capture.shared.ignoreList.isEmpty {
            Capture.shared.ignoreList = ["Slack", "mail.google.com"]
        }

        let servers = [
            Connections.Server(name: "filesystem", command: "npx", args: ["-y", "@modelcontextprotocol/server-filesystem", "~/Documents"], enabled: true),
            Connections.Server(name: "github", command: "npx", args: ["-y", "@modelcontextprotocol/server-github"], env: ["GITHUB_TOKEN": "ghp_•••"], enabled: true),
            Connections.Server(name: "postgres", command: "/opt/homebrew/bin/mcp-postgres", args: ["--read-only"], enabled: false),
        ]
        let statuses: [String: Connections.Status] = [
            "filesystem": Connections.Status(phase: .ready, toolCount: 11),
            "github": Connections.Status(phase: .connecting),
            "postgres": Connections.Status(phase: .disabled),
        ]
        DashboardWindow.shared.model.previewConnections = (servers, statuses)

        let regURL = Config.home.appendingPathComponent("mcp-registration.json")
        if !FileManager.default.fileExists(atPath: regURL.path) {
            let home = MCPRegistration.userHome.path
            let sample: JSON = [
                home: [
                    "Claude Code (user)": ["path": "\(home)/.claude.json", "command": "/Applications/Friday.app/Contents/MacOS/Friday"],
                    "Codex": ["path": "\(home)/.codex/config.toml", "command": "/Applications/Friday.app/Contents/MacOS/Friday"],
                    "Cursor": ["path": "\(home)/.cursor/mcp.json", "command": "/Applications/Friday.app/Contents/MacOS/Friday"],
                    ".agents/skills/friday/SKILL.md": ["path": "\(home)/.agents/skills/friday/SKILL.md", "command": "/Applications/Friday.app/Contents/MacOS/Friday"],
                ]
            ]
            try? encodeJSON(sample).write(to: regURL, options: .atomic)
        }
    }

    static func captureWindow(_ window: NSWindow, to url: URL) async -> Bool {
        let windowID = String(window.windowNumber)
        return await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-l", windowID, url.path]
            process.standardError = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0,
                      let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue,
                      size > 1000 else { return false }
                return true
            } catch {
                return false
            }
        }.value
    }
}
