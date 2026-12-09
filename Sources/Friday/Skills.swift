import Combine
import Foundation
import FridayUI

@MainActor
final class Skills: ObservableObject {
    nonisolated static let shared = Skills()

    enum Availability: String, Equatable, Sendable {
        case ready
        case needsSetup
        case unavailable
    }

    struct Skill {
        let snippet: String
        let chatOnly: Bool
        let check: () -> Availability
        let setupNote: String?
    }

    @Published private(set) var enabledIDs: [String] = Skills.readSaved()

    private final class Snapshot: @unchecked Sendable {
        private let lock = NSLock()
        private var chatBlock = ""
        private var voiceBlock = ""
        func get(chat: Bool) -> String { lock.lock(); defer { lock.unlock() }; return chat ? chatBlock : voiceBlock }
        func set(chat: String, voice: String) { lock.lock(); defer { lock.unlock() }; chatBlock = chat; voiceBlock = voice }
    }

    private nonisolated let snapshot = Snapshot()
    private nonisolated static var file: URL { Config.home.appendingPathComponent("skills.json") }

    private nonisolated static let labels: [String: String] = Dictionary(
        uniqueKeysWithValues: FridayOnboardingCatalog.skills.map { ($0.id, $0.displayName) }
    )

    nonisolated static let catalog: [String: Skill] = [
        "apple-notes": Skill(
            snippet: "Use run_shell with osascript targeting \"Notes\" to list, search, read, create, or update Apple Notes.",
            chatOnly: true,
            check: { .ready },
            setupNote: nil
        ),
        "apple-reminders": Skill(
            snippet: "Use run_shell with osascript targeting \"Reminders\" to list reminder lists and reminders, add items, or mark them completed.",
            chatOnly: true,
            check: { .ready },
            setupNote: nil
        ),
        "obsidian": Skill(
            snippet: "Use run_shell to locate Obsidian vaults from ~/Library/Application Support/obsidian/obsidian.json and read, search, or edit Markdown files directly, or open_url with obsidian:// links.",
            chatOnly: true,
            check: {
                let config = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Application Support/obsidian/obsidian.json").path
                return appInstalled("Obsidian.app") || FileManager.default.fileExists(atPath: config) ? .ready : .needsSetup
            },
            setupNote: "Install Obsidian and open a vault."
        ),
        "claude-code": Skill(
            snippet: "Use run_shell with the claude CLI (e.g. claude -p) for coding tasks, or agent_* tools when a live session is connected.",
            chatOnly: true,
            check: { findExecutable("claude") != nil ? .ready : .needsSetup },
            setupNote: "Install the claude CLI and sign in."
        ),
        "codex": Skill(
            snippet: "Use run_shell with the codex CLI (e.g. codex exec) to delegate coding tasks.",
            chatOnly: true,
            check: { findExecutable("codex") != nil ? .ready : .needsSetup },
            setupNote: "Install the codex CLI and sign in."
        ),
        "github": Skill(
            snippet: "Use run_shell with git and gh: gh pr (create, status, checks, diff, review, merge) for branches, pull requests, reviews and CI; gh issue to triage issues; gh repo and gh release for repositories; gh auth status when sign-in fails. Confirm before posting public comments or reviews.",
            chatOnly: true,
            check: { findExecutable("gh") != nil ? .ready : .needsSetup },
            setupNote: "Install GitHub CLI (gh) and run gh auth login."
        ),
        "blender": Skill(
            snippet: "Use run_shell with blender --background --python to generate or edit 3D scenes, meshes, and renders.",
            chatOnly: true,
            check: {
                findExecutable("blender", extraPaths: [
                    "/Applications/Blender.app/Contents/MacOS",
                    NSHomeDirectory() + "/Applications/Blender.app/Contents/MacOS",
                ]) != nil ? .ready : .needsSetup
            },
            setupNote: "Install Blender and ensure the blender binary is available."
        ),
        "imessage": Skill(
            snippet: "Use run_shell with osascript targeting \"Messages\" to inspect recent chats or prepare a message; never send without explicit user confirmation.",
            chatOnly: true,
            check: { .ready },
            setupNote: nil
        ),
        "maps": Skill(
            snippet: "Use open_url with maps://?q=... or maps://?saddr=...&daddr=... to look up places and directions in Apple Maps.",
            chatOnly: true,
            check: { .ready },
            setupNote: nil
        ),
        "spotify": Skill(
            snippet: "Use run_shell with osascript targeting \"Spotify\" to inspect the current track, play/pause, skip tracks, or play a Spotify URI.",
            chatOnly: true,
            check: { appInstalled("Spotify.app") ? .ready : .needsSetup },
            setupNote: "Install Spotify on this Mac."
        ),
    ]

    private nonisolated init() {
        updateSnapshot(Self.readSaved())
    }

    func reload() {
        let saved = Self.readSaved()
        enabledIDs = saved
        updateSnapshot(saved)
    }

    func availability(_ id: String) -> Availability {
        Self.catalog[id]?.check() ?? .unavailable
    }

    func setupNote(_ id: String) -> String? {
        Self.catalog[id]?.setupNote
    }

    func isEnabled(_ id: String) -> Bool {
        enabledIDs.contains(id)
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        var next = enabledIDs.filter { $0 != id }
        if enabled { next.append(id) }
        setEnabled(next)
    }

    func setEnabled(_ ids: [String]) {
        let normalized = Self.normalize(ids)
        enabledIDs = normalized
        updateSnapshot(normalized)
        save(normalized)
    }

    nonisolated func instructionBlock(chat: Bool) -> String {
        snapshot.get(chat: chat)
    }

    private nonisolated func updateSnapshot(_ ids: [String]) {
        snapshot.set(chat: Self.renderInstruction(ids, chat: true), voice: Self.renderInstruction(ids, chat: false))
    }

    private nonisolated static func readSaved() -> [String] {
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return normalize(saved)
    }

    private nonisolated static func renderInstruction(_ ids: [String], chat: Bool) -> String {
        let lines = ids.compactMap { id -> String? in
            guard let skill = catalog[id], !skill.chatOnly || chat else { return nil }
            return "- \(labels[id] ?? id): \(skill.snippet)"
        }
        guard !lines.isEmpty else { return "" }
        return "Enabled skills:\n" + lines.joined(separator: "\n")
    }

    private nonisolated static func normalize(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.map { $0.hasPrefix("github-") ? "github" : $0 }.filter { catalog[$0] != nil && seen.insert($0).inserted }
    }

    private func save(_ ids: [String]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        do {
            try FileManager.default.createDirectory(at: Config.home, withIntermediateDirectories: true)
            try encoder.encode(ids).write(to: Self.file, options: .atomic)
        } catch {
            Log.write("skills: could not persist skills.json: \(error.localizedDescription)")
        }
    }

    nonisolated static func findExecutable(_ name: String, extraPaths: [String] = []) -> String? {
        let envPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":").map(String.init)
        let defaults = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            NSHomeDirectory() + "/.local/bin",
        ]
        var seen = Set<String>()
        for dir in envPaths + defaults + extraPaths where !dir.isEmpty && seen.insert(dir).inserted {
            for candidate in [name, name.capitalized] {
                let path = URL(fileURLWithPath: dir).appendingPathComponent(candidate).path
                if FileManager.default.isExecutableFile(atPath: path) { return path }
            }
        }
        return nil
    }

    nonisolated static func appInstalled(_ appName: String) -> Bool {
        let roots = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
        return roots.contains { FileManager.default.fileExists(atPath: "\($0)/\(appName)") }
    }

    static func selftest() async -> Bool {
        let env = ProcessInfo.processInfo.environment
        guard env["FRIDAY_HOME"]?.isEmpty == false else {
            print("skills: set a scratch FRIDAY_HOME")
            return false
        }

        let catalogIDs = Set(FridayOnboardingCatalog.skills.map(\.id))
        let classifiedIDs = Set(catalog.keys)
        guard catalogIDs == classifiedIDs else {
            print("skills: catalog mismatch missing=\(catalogIDs.subtracting(classifiedIDs)) extra=\(classifiedIDs.subtracting(catalogIDs))")
            return false
        }

        shared.setEnabled(["apple-reminders", "linear", "spotify", "github-issues", "github-auth", "apple-reminders"])
        let persisted = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: file))) ?? []
        guard persisted == ["apple-reminders", "spotify", "github"], shared.enabledIDs == persisted else {
            print("skills: persistence mismatch persisted=\(persisted) enabled=\(shared.enabledIDs)")
            return false
        }

        shared.reload()
        guard shared.enabledIDs == ["apple-reminders", "spotify", "github"] else {
            print("skills: reload mismatch enabled=\(shared.enabledIDs)")
            return false
        }

        let chatInstruction = Prompts.friday(chat: true)
        let voiceInstruction = Prompts.friday(chat: false)
        let remindersToken = "targeting \"Reminders\""
        guard chatInstruction.contains(remindersToken), !voiceInstruction.contains(remindersToken) else {
            print("skills: chat/voice instruction split failed (chat=\(chatInstruction.contains(remindersToken)), voice=\(voiceInstruction.contains(remindersToken)))")
            return false
        }

        guard Connections.shared.savedServers().isEmpty else {
            print("skills: enabling skills wrote MCP connections: \(Connections.shared.savedServers().map(\.name))")
            return false
        }

        guard Config.ready else {
            print("skills: no signed-in provider in scratch FRIDAY_HOME for end-to-end chat proof")
            return false
        }

        Chat.shared.newChat()
        Chat.shared.send("Using Apple Reminders, list the names of my reminder lists in one short line.")
        for await replying in Chat.shared.engine.$replying.values where !replying { break }
        let reply = Chat.shared.engine.chat.messages.last { $0.role == .friday }
        let answer = reply?.text ?? ""
        let actions = reply?.actions ?? []
        print("skills chat proof: actions=\(actions) answer=\(answer)")
        if let failure = Chat.shared.engine.failure {
            print("skills chat failure: \(failure)")
            return false
        }
        return !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && actions.contains("Running a command")
    }
}
