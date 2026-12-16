import AppKit
import CryptoKit

@MainActor
final class Plugins: ObservableObject {
    nonisolated static let shared = Plugins()
    nonisolated static let fridayChatID = "friday-agents"

    nonisolated init() {}

    struct Listing: Codable, Equatable, Identifiable {
        let id: String
        let name: String
        let author: String
        let summary: String
        let version: String
        let url: String
        let sha256: String
        let tools: [String]
        let instructions: String?
        let tick: Bool?
        let source: String?
        let app: String?
        let uses: [String]?
        let permissions: [String]?
        let plugin: String?
        let pluginSha256: String?
    }

    struct Installed: Codable, Equatable {
        var listing: Listing
        var enabled: Bool
    }

    private struct Index: Codable { let extensions: [Listing] }

    typealias Entry = @convention(c) (UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?

    struct Loaded: @unchecked Sendable {
        let id: String
        let name: String
        let version: String
        let sha256: String
        let seat: Int?
        let lease = UUID().uuidString
        let entry: Entry
        let tools: [JSON]
        let instructions: String
        let tick: Double
        let narrated: Set<String>
        let voiceOnly: Set<String>
        let uses: [String]
    }

    struct Setting: Identifiable, Equatable {
        struct Option: Hashable {
            let value: String
            let label: String
        }
        enum Kind: String { case toggle, slider, choice, text, button, status }

        let key: String
        let label: String
        let kind: Kind
        let on: Bool
        let number: Double
        let text: String
        let range: ClosedRange<Double>
        let step: Double
        let unit: String
        let options: [Option]
        let section: String
        let detail: String
        var id: String { key }

        init?(_ json: JSON) {
            guard let key = json["key"] as? String, let kind = (json["type"] as? String).flatMap(Kind.init) else { return nil }
            let amount = { (name: String, fallback: Double) in (json[name] as? NSNumber)?.doubleValue ?? fallback }
            let low = amount("min", 0)
            self.key = key
            self.kind = kind
            label = json["label"] as? String ?? key
            on = json["value"] as? Bool ?? false
            number = amount("value", low)
            text = json["value"] as? String ?? ""
            range = low...max(low, amount("max", 1))
            step = amount("step", 0)
            unit = json["unit"] as? String ?? ""
            options = (json["options"] as? [JSON] ?? []).compactMap { option in
                (option["value"] as? String).map { Option(value: $0, label: option["label"] as? String ?? $0) }
            }
            section = json["section"] as? String ?? ""
            detail = json["detail"] as? String ?? ""
        }
    }

    private final class Snapshot: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Loaded] = []
        func get() -> [Loaded] { lock.lock(); defer { lock.unlock() }; return values }
        func set(_ values: [Loaded]) { lock.lock(); defer { lock.unlock() }; self.values = values }
    }

    @Published private(set) var installed: [Installed] = []
    @Published private(set) var problems: [String: String] = [:]
    @Published private(set) var settings: [String: [Setting]] = [:]
    @Published private(set) var store: [Listing] = []
    @Published private(set) var storeProblem: String?
    @Published private(set) var busy: Set<String> = []

    private nonisolated let snapshot = Snapshot()
    private var deliver: ((String) -> Void)?
    private var timers: [Timer] = []
    private var staged: [Listing] = []
    /// Set at launch while onboarding runs: extensions load only after its permission step, so their own macOS prompts come after Friday's.
    var held = false

    private nonisolated static var folder: URL { Config.home.appendingPathComponent("plugins") }
    private nonisolated static var file: URL { folder.appendingPathComponent("plugins.json") }
    static var indexURL: URL {
        URL(string: UserDefaults.standard.string(forKey: "pluginIndexURL") ?? "")
            ?? URL(string: "https://raw.githubusercontent.com/kristianvast/friday-extensions/main/index.json")!
    }
    nonisolated static var appsFolder: URL {
        URL(fileURLWithPath: UserDefaults.standard.string(forKey: "pluginAppsFolder") ?? "/Applications")
    }

    nonisolated static func installedVersion(_ listing: Listing) -> String? {
        guard let app = listing.app else { return nil }
        return version(at: appsFolder.appendingPathComponent(app))
    }

    nonisolated static func version(at app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    var fridayChatListing: Listing? { store.first { $0.id == Self.fridayChatID } }
    var communityStore: [Listing] { store.filter { $0.id != Self.fridayChatID } }

    func open(_ listing: Listing) {
        guard let app = listing.app else { return }
        NSWorkspace.shared.open(Self.appsFolder.appendingPathComponent(app))
    }

    @discardableResult
    func start(deliver: @escaping (String) -> Void) -> Task<Void, Never> {
        self.deliver = deliver
        let saved = Self.readSaved()
        let legacy = saved.filter { $0.listing.id == Self.fridayChatID && $0.listing.app != nil }
        installed = saved.filter { !($0.listing.id == Self.fridayChatID && $0.listing.app != nil) }
        if !legacy.isEmpty {
            for item in legacy { try? FileManager.default.removeItem(at: Self.library(item.listing)) }
            save()
        }
        for item in installed where !FileManager.default.fileExists(atPath: Self.library(item.listing).path) {
            let unhashed = Self.folder.appendingPathComponent("\(item.listing.id)-\(item.listing.version).dylib")
            try? FileManager.default.moveItem(at: unhashed, to: Self.library(item.listing))
        }
        let fresh = reload()
        return Task { await begin(fresh) }
    }

    func release() {
        guard held else { return }
        held = false
        let fresh = reload()
        Task { await begin(fresh) }
    }

    func refreshSettings(_ id: String) async {
        guard let plugin = snapshot.get().first(where: { $0.id == id }) else { return }
        apply(plugin, await Self.offMain { Self.call(plugin.entry, ["op": "settings"]) })
    }

    @discardableResult
    func set(_ id: String, _ key: String, _ value: Any? = nil) async -> String? {
        guard let plugin = snapshot.get().first(where: { $0.id == id }) else { return nil }
        var request: JSON = ["op": "set", "key": key]
        if let value { request["value"] = value }
        let reply = await Self.offMain { Self.call(plugin.entry, request) }
        apply(plugin, reply)
        return reply["error"] as? String
    }

    private func apply(_ plugin: Loaded, _ reply: JSON) {
        guard snapshot.get().contains(where: { $0.lease == plugin.lease }), let items = reply["settings"] as? [JSON] else { return }
        settings[plugin.id] = items.compactMap(Setting.init)
    }

    private func report(_ id: String, _ problem: String) {
        problems[id] = problem
        Log.write("plugins: \(id): \(problem)")
    }

    nonisolated func declarations(live: Bool = true) -> [JSON] {
        snapshot.get().flatMap { plugin in plugin.tools.filter { live || !plugin.voiceOnly.contains($0["name"] as? String ?? "") } }
    }

    nonisolated func instructionBlock() -> String {
        let lines = snapshot.get().filter { !$0.instructions.isEmpty }.map { "- \($0.name): \($0.instructions)" }
        return lines.isEmpty ? "" : "Extensions:\n" + lines.joined(separator: "\n")
    }

    nonisolated var narrated: Set<String> { snapshot.get().reduce(into: []) { $0.formUnion($1.narrated) } }

    nonisolated func run(_ name: String, _ arguments: JSON, say: ((String) -> Void)? = nil) async -> JSON? {
        guard let plugin = snapshot.get().first(where: { $0.tools.contains { $0["name"] as? String == name } }) else { return nil }
        if say != nil { PluginHost.speaker = say }
        defer { if say != nil { PluginHost.speaker = nil } }
        return await Self.offMain { Self.call(plugin.entry, ["op": "call", "tool": name, "arguments": arguments, "spoken": say != nil]) }
    }

    nonisolated func turn(_ runner: String, _ arguments: [String], folder: String) async -> JSON {
        guard let plugin = snapshot.get().first(where: { $0.id == runner }) else { return ["error": "The extension \(runner) that ran this hand-off is not installed."] }
        return await Self.offMain { Self.call(plugin.entry, ["op": "turn", "arguments": arguments, "folder": folder]) }
    }

    private nonisolated static let talkQueue = DispatchQueue(label: "friday.plugins.talk")

    /// Right Option goes to the extension holding PluginHost.talkLease instead of Friday's voice; false when none holds it.
    func talk(_ event: String) -> Bool {
        guard let lease = PluginHost.talkLease, let plugin = snapshot.get().first(where: { $0.lease == lease }) else { return false }
        Self.talkQueue.async { _ = Self.call(plugin.entry, ["op": "talk", "event": event]) }
        return true
    }

    nonisolated func notifyEvent(_ name: String, payload: JSON = [:]) {
        let targets = snapshot.get()
        guard !targets.isEmpty else { return }
        let request: JSON = ["op": "event", "name": name, "payload": payload]
        DispatchQueue.global(qos: .utility).async {
            for plugin in targets {
                _ = Self.call(plugin.entry, request)
            }
        }
    }

    nonisolated func stop(_ reason: String) async {
        let users = snapshot.get().filter { !$0.uses.isEmpty }
        guard !users.isEmpty else { return }
        PluginHost.cancel()
        for plugin in users {
            _ = await Self.offMain { Self.call(plugin.entry, ["op": "stop", "reason": reason]) }
        }
    }

    func refreshStore() async {
        do {
            let (data, response) = try await URLSession.shared.data(from: Self.indexURL)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw FridayError("The store answered \(http.statusCode).") }
            store = try JSONDecoder().decode(Index.self, from: data).extensions
            storeProblem = nil
        } catch {
            storeProblem = "Could not load the store: \(Self.message(error))"
        }
    }

    @discardableResult
    func install(id: String, open: Bool = false) async -> Bool {
        if !store.contains(where: { $0.id == id }) { await refreshStore() }
        guard let listing = store.first(where: { $0.id == id }) else {
            problems[id] = storeProblem ?? "\(id) is not in the extensions index."
            return false
        }
        await install(listing, open: open)
        return problems[id] == nil && (id != Self.fridayChatID || FridayAgents.installed)
    }

    func install(_ listing: Listing, open: Bool = true) async {
        busy.insert(listing.id)
        defer { busy.remove(listing.id) }
        do {
            let data = try await Self.download(listing.url, listing.sha256)
            if let app = listing.app {
                try await installApp(listing, app, data, to: Self.appsFolder.appendingPathComponent(app), open: open)
                problems[listing.id] = nil
                if listing.id == Self.fridayChatID {
                    try? FileManager.default.removeItem(atPath: FridayAgents.stagedApp)
                    if !(await OmoInstaller.shared.install()) { report(listing.id, OmoInstaller.shared.status) }
                    return
                }
                guard let plugin = listing.plugin else { return }
                try await saveLibrary(listing, try await Self.download(plugin, listing.pluginSha256 ?? ""))
                return
            }
            try await saveLibrary(listing, data)
        } catch {
            report(listing.id, Self.message(error))
        }
    }

    /// Downloads newer installed extensions and Friday Chat without touching what runs; returns whether a new Friday Chat was staged.
    func stageUpdates() async -> Bool {
        await refreshStore()
        for item in installed {
            guard let listing = store.first(where: { $0.id == item.listing.id }), listing.app == nil,
                  listing != item.listing, !staged.contains(listing) else { continue }
            do {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try await Self.download(listing.url, listing.sha256).write(to: Self.library(listing), options: .atomic)
                staged.removeAll { $0.id == listing.id }
                staged.append(listing)
            } catch {
                Log.write("plugins: \(listing.id): update failed: \(Self.message(error))")
            }
        }
        let pending = URL(fileURLWithPath: FridayAgents.stagedApp)
        guard FridayAgents.installed, let chat = fridayChatListing, let app = chat.app,
              Self.version(at: URL(fileURLWithPath: FridayAgents.app)) != chat.version,
              Self.version(at: pending) != chat.version else { return false }
        do {
            try await installApp(chat, app, try await Self.download(chat.url, chat.sha256), to: pending, open: false)
            Log.write("plugins: Friday Chat \(chat.version) staged")
            return true
        } catch {
            Log.write("plugins: Friday Chat update failed: \(Self.message(error))")
            return false
        }
    }

    /// `bun scripts/install.ts` in ../friday-extensions rewrites plugins.json; this Friday loads that only on a restart.
    var changedOnDisk: Bool { Self.readSaved() != installed }

    func applyStagedUpdates() async {
        guard !staged.isEmpty else { return }
        for listing in staged {
            guard let index = installed.firstIndex(where: { $0.listing.id == listing.id }) else {
                try? FileManager.default.removeItem(at: Self.library(listing))
                continue
            }
            let old = installed[index].listing
            if Self.library(old) != Self.library(listing) { try? FileManager.default.removeItem(at: Self.library(old)) }
            installed[index].listing = listing
        }
        Log.write("plugins: updated \(staged.map(\.id).joined(separator: ", "))")
        staged = []
        save()
        await begin(reload())
    }

    private nonisolated static func download(_ address: String, _ sha256: String) async throws -> Data {
        guard let url = URL(string: address) else { throw FridayError("The store listing has no valid download address.") }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw FridayError("The download answered \(http.statusCode).") }
        guard digest(data) == sha256.lowercased() else { throw FridayError("The download does not match the store's checksum, so nothing was installed.") }
        return data
    }

    private nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func team(_ file: URL) -> String? {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    private func saveLibrary(_ listing: Listing, _ data: Data) async throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try data.write(to: Self.library(listing), options: .atomic)
        let old = installed.first { $0.listing.id == listing.id }
        if let old, Self.library(old.listing) != Self.library(listing) { try? FileManager.default.removeItem(at: Self.library(old.listing)) }
        installed.removeAll { $0.listing.id == listing.id }
        installed.append(Installed(listing: listing, enabled: true))
        save()
        await begin(reload())
    }

    func setEnabled(_ id: String, _ enabled: Bool) async {
        guard let index = installed.firstIndex(where: { $0.listing.id == id }) else { return }
        installed[index].enabled = enabled
        save()
        await begin(reload())
    }

    func uninstall(_ id: String) {
        guard let item = installed.first(where: { $0.listing.id == id }) else { return }
        installed.removeAll { $0.listing.id == id }
        try? FileManager.default.removeItem(at: Self.library(item.listing))
        save()
        reload()
    }

    @discardableResult
    private func reload() -> [Loaded] {
        guard !held else { return [] }
        let previous = snapshot.get()
        let enabled = installed.filter(\.enabled)
        let same = { (plugin: Loaded, listing: Listing) in plugin.id == listing.id && plugin.version == listing.version && plugin.sha256 == listing.sha256 }
        for plugin in previous where !enabled.contains(where: { same(plugin, $0.listing) }) { unload(plugin) }
        var loaded: [Loaded] = []
        var fresh: [Loaded] = []
        var problems: [String: String] = [:]
        for item in enabled {
            if let existing = previous.first(where: { same($0, item.listing) }) {
                loaded.append(existing)
                problems[existing.id] = self.problems[existing.id]
                continue
            }
            do {
                let plugin = try Self.load(item.listing)
                loaded.append(plugin)
                fresh.append(plugin)
                if plugin.uses.contains("provider") { PluginHost.providerLeases.insert(plugin.lease) }
            } catch {
                problems[item.listing.id] = Self.message(error)
                Log.write("plugins: \(item.listing.id): \(Self.message(error))")
            }
        }
        snapshot.set(loaded)
        self.problems = problems
        timers.forEach { $0.invalidate() }
        timers = loaded.filter { $0.tick > 0 }.map { plugin in
            let timer = Timer(timeInterval: max(60, plugin.tick), repeats: true) { [weak self] _ in
                Task { await self?.tick(plugin) }
            }
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
        return fresh
    }

    private func begin(_ fresh: [Loaded]) async {
        await withTaskGroup(of: Void.self) { group in
            for plugin in fresh { group.addTask { await self.begin(plugin) } }
        }
    }

    private func begin(_ plugin: Loaded) async {
        let reply = await Self.offMain { Self.call(plugin.entry, ["op": "load", "lease": plugin.lease]) }
        guard snapshot.get().contains(where: { $0.lease == plugin.lease }) else { return }
        if let note = reply["note"] as? String, !note.isEmpty { deliver?(note) }
        if let error = reply["error"] as? String, plugin.uses.contains("provider") || !error.lowercased().hasPrefix("unknown op") {
            report(plugin.id, error)
        }
        await refreshSettings(plugin.id)
    }

    private func unload(_ plugin: Loaded) {
        settings[plugin.id] = nil
        PluginHost.release(plugin.seat)
        PluginHost.providerLeases.remove(plugin.lease)
        Provider.shared.clearEndpoint(owner: plugin.lease)
        PluginHost.clearStatus(owner: plugin.lease)
        PluginHost.clearNotchWidget(owner: plugin.lease)
        _ = Self.call(plugin.entry, ["op": "unload"])
    }

    func shutdown() {
        timers.forEach { $0.invalidate() }
        timers.removeAll()
        snapshot.get().forEach(unload)
        snapshot.set([])
    }

    private func installApp(_ listing: Listing, _ name: String, _ data: Data, to target: URL, open: Bool) async throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let zip = work.appendingPathComponent("download.zip")
        try data.write(to: zip)
        guard await Updater.runProcess("/usr/bin/ditto", ["-x", "-k", zip.path, work.path], timeout: 300).succeeded else {
            throw FridayError("Could not unpack \(listing.name).")
        }
        let staged = work.appendingPathComponent(name)
        if case .failure(let error) = await Updater.verifyAppSignature(at: staged, expectedTeamID: Config.expectedTeamID) { throw error }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        try FileManager.default.moveItem(at: staged, to: target)
        if open { NSWorkspace.shared.open(target) }
    }

    private func tick(_ plugin: Loaded) async {
        let reply = await Self.offMain { Self.call(plugin.entry, ["op": "tick"]) }
        if snapshot.get().contains(where: { $0.lease == plugin.lease }), let note = reply["note"] as? String, !note.isEmpty { deliver?(note) }
    }

    private nonisolated static func library(_ listing: Listing) -> URL {
        folder.appendingPathComponent("\(listing.id)-\(listing.version)-\(listing.sha256.prefix(8)).dylib")
    }

    private nonisolated static func load(_ listing: Listing) throws -> Loaded {
        let file = library(listing)
        guard let data = try? Data(contentsOf: file) else { throw FridayError("\(listing.name)'s file is missing. Install it again.") }
        guard digest(data) == listing.sha256.lowercased() else { throw FridayError("\(listing.name)'s file changed after it was installed. Install it again.") }
        guard let handle = dlopen(file.path, RTLD_NOW | RTLD_LOCAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "unknown error"
            guard team(file) == Config.expectedTeamID else {
                Log.write("plugins: \(listing.id): \(reason)")
                throw FridayError("\(listing.name) is not signed by Friday's team, so macOS will not load it. Install it from the store, or sign a local build with scripts/install.ts in friday-extensions.")
            }
            throw FridayError("Could not load \(listing.name): \(reason)")
        }
        guard let symbol = dlsym(handle, "friday_plugin") else { throw FridayError("\(listing.name) has no friday_plugin entry.") }
        let entry = unsafeBitCast(symbol, to: Entry.self)
        let described = call(entry, ["op": "describe", "friday": 1])
        if let error = described["error"] as? String { throw FridayError("\(listing.name): \(error)") }
        let prefix = listing.id.replacingOccurrences(of: "-", with: "_") + "_"
        let uses = (described["uses"] as? [String] ?? []).sorted()
        guard uses == (listing.uses ?? []).sorted() else { throw FridayError("\(listing.name) uses parts of Friday its store listing does not name.") }
        let register = dlsym(handle, "friday_plugin_host")
        guard uses.isEmpty || register != nil else { throw FridayError("\(listing.name) has no friday_plugin_host entry.") }
        var tools: [JSON] = []
        var narrated = Set<String>()
        var voiceOnly = Set<String>()
        for tool in described["tools"] as? [JSON] ?? [] {
            guard let name = tool["name"] as? String, name.hasPrefix(prefix), listing.tools.contains(name) else {
                throw FridayError("\(listing.name) declares a tool its store listing does not: \(tool["name"] as? String ?? "unnamed").")
            }
            var declaration: JSON = ["name": name, "description": tool["description"] as? String ?? name]
            let schema = Connections.schema(tool["parameters"] as? JSON ?? [:])
            if (schema["properties"] as? JSON)?.isEmpty == false { declaration["parameters"] = schema.merging(["type": "OBJECT"]) { $1 } }
            tools.append(declaration)
            if tool["narrates"] as? Bool == true { narrated.insert(name) }
            if tool["voice"] as? Bool == true { voiceOnly.insert(name) }
        }
        let instructions = described["instructions"] as? String ?? ""
        guard instructions.isEmpty || instructions == listing.instructions else {
            throw FridayError("\(listing.name) adds instructions that differ from its store listing.")
        }
        let tick = (described["tick"] as? NSNumber)?.doubleValue ?? 0
        guard tick == 0 || listing.tick == true else { throw FridayError("\(listing.name) runs in the background, which its store listing does not say.") }
        var seat: Int?
        if let register, !uses.isEmpty {
            seat = PluginHost.seat(uses: Set(uses))
            guard let seat else { throw FridayError("Too many extensions use parts of Friday at once. Turn one off, then try \(listing.name) again.") }
            unsafeBitCast(register, to: PluginHost.Register.self)(PluginHost.callbacks[seat])
        }
        return Loaded(id: listing.id, name: listing.name, version: listing.version, sha256: listing.sha256, seat: seat, entry: entry, tools: tools, instructions: instructions, tick: tick, narrated: narrated, voiceOnly: voiceOnly, uses: uses)
    }

    private nonisolated static func call(_ entry: Entry, _ request: JSON) -> JSON {
        let text = String(decoding: encodeJSON(request), as: UTF8.self)
        guard let reply = text.withCString({ entry($0) }) else { return ["error": "The extension returned nothing."] }
        defer { free(reply) }
        return decodeJSON(Data(String(cString: reply).utf8)) ?? ["error": "The extension returned invalid JSON."]
    }

    private nonisolated static func offMain(_ work: @escaping () -> JSON) async -> JSON {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }

    private nonisolated static func message(_ error: Error) -> String {
        (error as? FridayError)?.message ?? error.localizedDescription
    }

    private nonisolated static func readSaved() -> [Installed] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Installed].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try encoder.encode(installed).write(to: Self.file, options: .atomic)
        } catch {
            Log.write("plugins: could not save plugins.json: \(error.localizedDescription)")
        }
    }

    static func storeSelftest() async -> Bool {
        let plugins = Plugins()
        plugins.start(deliver: { _ in })
        await plugins.refreshStore()
        guard !plugins.store.isEmpty else { print("plugins-store: \(plugins.storeProblem ?? "empty store")"); return false }
        let apps = Config.home.appendingPathComponent("apps")
        try? FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        UserDefaults.standard.set(apps.path, forKey: "pluginAppsFolder")
        defer { UserDefaults.standard.removeObject(forKey: "pluginAppsFolder") }
        var passed = true
        for listing in plugins.store {
            await plugins.install(listing, open: false)
            let problem = plugins.problems[listing.id]
            if listing.app != nil {
                let version = installedVersion(listing)
                print("plugins-store: \(listing.id) app version=\(version ?? "missing") problem=\(problem ?? "none")")
                if version != listing.version { passed = false }
                continue
            }
            let names = plugins.declarations().compactMap { $0["name"] as? String }.filter { listing.tools.contains($0) }
            let result = names.isEmpty ? nil : await plugins.run(names[0], [:])
            print("plugins-store: \(listing.id) tools=\(names) problem=\(problem ?? "none") \(names.first ?? "-") -> \(result.map { String(decoding: encodeJSON($0), as: UTF8.self) } ?? "nil")")
            if Set(names) != Set(listing.tools) || result?["error"] != nil { passed = false }
            plugins.uninstall(listing.id)
        }
        return passed
    }

    static func selftest() async -> Bool {
        guard Env.home != nil else {
            print("plugins: set a scratch FRIDAY_HOME")
            return false
        }
        let work = Config.home.appendingPathComponent("plugin-fixture")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        func buildFixture(_ module: String, _ id: String, _ code: String) -> (url: URL, sha256: String)? {
            let source = work.appendingPathComponent("\(module).swift")
            let dylib = work.appendingPathComponent("\(id).dylib")
            do { try code.write(to: source, atomically: true, encoding: .utf8) } catch { print("plugins: \(error)"); return nil }
            let build = Process()
            build.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            build.arguments = ["swiftc", "-emit-library", "-O", "-module-name", module, "-Xlinker", "-install_name", "-Xlinker", "@rpath/\(id)-1.0.dylib", source.path, "-o", dylib.path]
            do { try build.run(); build.waitUntilExit() } catch { print("plugins: swiftc \(id): \(error)"); return nil }
            guard build.terminationStatus == 0, let data = try? Data(contentsOf: dylib) else { print("plugins: \(id) build failed"); return nil }
            return (dylib, SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        }
        let code = """
            import Foundation
            nonisolated(unsafe) private var loud = false
            @_cdecl("friday_plugin")
            public func fridayPlugin(_ request: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
                let input = (try? JSONSerialization.jsonObject(with: Data(String(cString: request).utf8))) as? [String: Any] ?? [:]
                var reply: [String: Any] = [:]
                switch input["op"] as? String {
                case "settings", "set":
                    loud = input["value"] as? Bool ?? loud
                    reply = ["settings": [["key": "loud", "label": "Loud", "type": "toggle", "value": loud]]]
                case "describe":
                    reply = ["instructions": "Use echo_say to repeat text.", "tick": 60,
                             "tools": [["name": "echo_say", "description": "Repeat text.", "parameters": ["type": "object", "properties": ["text": ["type": "string"]], "required": ["text"]]]]]
                case "call":
                    reply = ["said": ((input["arguments"] as? [String: Any])?["text"] as? String ?? "").uppercased()]
                case "tick": reply = ["note": "Echo ticked"]
                default: reply = ["error": "unknown op"]
                }
                return strdup(String(decoding: try! JSONSerialization.data(withJSONObject: reply), as: UTF8.self))
            }
            """
        guard let echo = buildFixture("Echo", "echo", code) else { return false }
        let dylib = echo.url
        let digest = echo.sha256
        func listing(_ sha: String, instructions: String = "Use echo_say to repeat text.") -> JSON {
            ["id": "echo", "name": "Echo", "author": "Friday", "summary": "Repeats text.", "version": "1.0",
             "url": dylib.absoluteString, "sha256": sha, "tools": ["echo_say"], "instructions": instructions, "tick": true]
        }
        let index = work.appendingPathComponent("index.json")
        func publish(_ entry: JSON) -> Bool { (try? encodeJSON(["extensions": [entry]]).write(to: index)) != nil }
        UserDefaults.standard.set(index.absoluteString, forKey: "pluginIndexURL")
        defer { UserDefaults.standard.removeObject(forKey: "pluginIndexURL") }

        let plugins = Plugins()
        var notes: [String] = []
        plugins.start(deliver: { notes.append($0) })
        var passed = true
        func check(_ ok: Bool, _ label: String) { print("plugins: \(ok ? "ok" : "FAIL") \(label)"); if !ok { passed = false } }

        guard publish(listing(String(repeating: "0", count: 64))) else { return false }
        await plugins.refreshStore()
        check(plugins.store.first?.id == "echo", "store lists the index")
        if let bad = plugins.store.first { await plugins.install(bad) }
        check(plugins.installed.isEmpty && plugins.problems["echo"]?.contains("checksum") == true, "wrong checksum refused")

        guard publish(listing(digest, instructions: "Something else.")) else { return false }
        await plugins.refreshStore()
        if let lying = plugins.store.first { await plugins.install(lying) }
        check(plugins.declarations().isEmpty && plugins.problems["echo"]?.contains("instructions") == true, "listing mismatch refused")
        plugins.uninstall("echo")

        guard publish(listing(digest)) else { return false }
        await plugins.refreshStore()
        guard let good = plugins.store.first else { print("plugins: FAIL store empty"); return false }
        await plugins.install(good)
        check(plugins.declarations().first?["name"] as? String == "echo_say", "tool declared")
        check((plugins.declarations().first?["parameters"] as? JSON)?["type"] as? String == "OBJECT", "schema converted")
        let said = await plugins.run("echo_say", ["text": "hi"])
        check(said?["said"] as? String == "HI", "tool runs")
        check(plugins.instructionBlock().contains("echo_say"), "instructions added")
        check(plugins.problems["echo"] == nil && plugins.settings["echo"]?.first?.on == false, "settings read after load")
        await plugins.set("echo", "loud", true)
        check(plugins.settings["echo"]?.first?.on == true, "setting changed")
        if let loaded = plugins.snapshot.get().first { await plugins.tick(loaded) }
        check(notes == ["Echo ticked"], "tick note delivered")
        check(Plugins.readSaved().first?.enabled == true, "install saved")
        await plugins.setEnabled("echo", false)
        let off = await plugins.run("echo_say", ["text": "hi"])
        check(plugins.declarations().isEmpty && off == nil, "disable removes tools")
        plugins.uninstall("echo")
        check(Plugins.readSaved().isEmpty && !FileManager.default.fileExists(atPath: library(good).path), "uninstall removes files")

        let provCode = """
            import Foundation
            public typealias Host = @convention(c) (UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
            nonisolated(unsafe) private var hostCB: Host?
            @_cdecl("friday_plugin_host")
            public func fridayPluginHost(_ cb: @escaping Host) { hostCB = cb }
            private func callHost(_ req: [String: Any]) -> [String: Any] {
                guard let hostCB, let data = try? JSONSerialization.data(withJSONObject: req),
                      let raw = String(decoding: data, as: UTF8.self).withCString({ hostCB($0) }) else { return [:] }
                defer { free(raw) }
                return (try? JSONSerialization.jsonObject(with: Data(String(cString: raw).utf8))) as? [String: Any] ?? [:]
            }
            @_cdecl("friday_plugin")
            public func fridayPlugin(_ request: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
                let input = (try? JSONSerialization.jsonObject(with: Data(String(cString: request).utf8))) as? [String: Any] ?? [:]
                var reply: [String: Any] = [:]
                switch input["op"] as? String {
                case "describe": reply = ["tools": [], "uses": ["provider"]]
                case "load":
                    if let lease = input["lease"] as? String {
                        reply = callHost(["op": "model", "lease": lease, "url": "http://127.0.0.1:18080/v1", "model": "fixture"])
                    }
                    if callHost(["op": "account"])["error"] == nil { reply = ["error": "account was allowed"] }
                case "unload": reply = [:]
                default: reply = ["error": "unknown op"]
                }
                return strdup(String(decoding: try! JSONSerialization.data(withJSONObject: reply), as: UTF8.self))
            }
            """
        guard let prov = buildFixture("LocalProv", "local-prov", provCode) else { return false }
        let provEntry: JSON = ["id": "local-prov", "name": "LocalProv", "author": "Friday", "summary": "Provider fixture.", "version": "1.0",
                               "url": prov.url.absoluteString, "sha256": prov.sha256, "tools": [], "uses": ["provider"]]
        guard publish(provEntry) else { return false }
        await plugins.refreshStore()
        guard let provListing = plugins.store.first else { return false }
        await plugins.install(provListing)
        check(Provider.shared.usesLocal && Provider.shared.endpoint?.model == "fixture", "provider plugin sets local endpoint on load")
        check(plugins.problems["local-prov"] == nil, "host refuses a call the listing does not name")
        await plugins.setEnabled("local-prov", false)
        check(!Provider.shared.usesLocal, "disable unloads plugin and clears endpoint")
        await plugins.setEnabled("local-prov", true)
        check(Provider.shared.usesLocal, "re-enable restores endpoint")
        plugins.shutdown()
        check(!Provider.shared.usesLocal, "shutdown unloads plugin and clears endpoint")
        plugins.uninstall("local-prov")
        return passed
    }
}
