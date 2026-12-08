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
        let lease = UUID().uuidString
        let entry: Entry
        let tools: [JSON]
        let instructions: String
        let tick: Double
        let narrated: Set<String>
        let voiceOnly: Set<String>
        let uses: [String]
    }

    private final class Snapshot: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Loaded] = []
        func get() -> [Loaded] { lock.lock(); defer { lock.unlock() }; return values }
        func set(_ values: [Loaded]) { lock.lock(); defer { lock.unlock() }; self.values = values }
    }

    @Published private(set) var installed: [Installed] = []
    @Published private(set) var problems: [String: String] = [:]
    @Published private(set) var store: [Listing] = []
    @Published private(set) var storeProblem: String?
    @Published private(set) var busy: Set<String> = []

    private nonisolated let snapshot = Snapshot()
    private var deliver: ((String) -> Void)?
    private var timers: [Timer] = []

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
        return Bundle(url: appsFolder.appendingPathComponent(app))?.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    var fridayChatListing: Listing? { store.first { $0.id == Self.fridayChatID } }
    var communityStore: [Listing] { store.filter { $0.id != Self.fridayChatID } }

    func open(_ listing: Listing) {
        guard let app = listing.app else { return }
        NSWorkspace.shared.open(Self.appsFolder.appendingPathComponent(app))
    }

    func start(deliver: @escaping (String) -> Void) {
        self.deliver = deliver
        let saved = Self.readSaved()
        let legacy = saved.filter { $0.listing.id == Self.fridayChatID && $0.listing.app != nil }
        installed = saved.filter { !($0.listing.id == Self.fridayChatID && $0.listing.app != nil) }
        if !legacy.isEmpty {
            for item in legacy { try? FileManager.default.removeItem(at: Self.library(item.listing)) }
            save()
        }
        reload()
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

    nonisolated func isLoaded(_ id: String) -> Bool {
        snapshot.get().contains { $0.id == id }
    }

    nonisolated func sendEvent(_ id: String, name: String, payload: JSON = [:]) async -> JSON? {
        guard let plugin = snapshot.get().first(where: { $0.id == id }) else { return nil }
        return await Self.offMain { Self.call(plugin.entry, ["op": "event", "name": name, "payload": payload]) }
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
    func installFridayChat(open: Bool = false) async -> Bool {
        if fridayChatListing == nil { await refreshStore() }
        guard let listing = fridayChatListing else {
            problems[Self.fridayChatID] = storeProblem ?? "Friday Chat is not in the extensions index."
            return false
        }
        await install(listing, open: open)
        return problems[Self.fridayChatID] == nil && FridayAgents.installed
    }

    func install(_ listing: Listing, open: Bool = true) async {
        busy.insert(listing.id)
        defer { busy.remove(listing.id) }
        do {
            let data = try await Self.download(listing.url, listing.sha256)
            if let app = listing.app {
                try await installApp(listing, app, data, open: open)
                problems[listing.id] = nil
                guard listing.id != Self.fridayChatID, let plugin = listing.plugin else { return }
                try saveLibrary(listing, try await Self.download(plugin, listing.pluginSha256 ?? ""))
                return
            }
            try saveLibrary(listing, data)
        } catch {
            problems[listing.id] = Self.message(error)
        }
    }

    private nonisolated static func download(_ address: String, _ sha256: String) async throws -> Data {
        guard let url = URL(string: address) else { throw FridayError("The store listing has no valid download address.") }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw FridayError("The download answered \(http.statusCode).") }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == sha256.lowercased() else { throw FridayError("The download does not match the store's checksum, so nothing was installed.") }
        return data
    }

    private func saveLibrary(_ listing: Listing, _ data: Data) throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try data.write(to: Self.library(listing), options: .atomic)
        let old = installed.first { $0.listing.id == listing.id }
        if let old, old.listing.version != listing.version { try? FileManager.default.removeItem(at: Self.library(old.listing)) }
        installed.removeAll { $0.listing.id == listing.id }
        installed.append(Installed(listing: listing, enabled: true))
        save()
        reload()
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        guard let index = installed.firstIndex(where: { $0.listing.id == id }) else { return }
        installed[index].enabled = enabled
        save()
        reload()
    }

    func uninstall(_ id: String) {
        guard let item = installed.first(where: { $0.listing.id == id }) else { return }
        installed.removeAll { $0.listing.id == id }
        try? FileManager.default.removeItem(at: Self.library(item.listing))
        save()
        reload()
    }

    private func reload() {
        let previous = snapshot.get()
        let enabled = installed.filter(\.enabled)
        for plugin in previous where !enabled.contains(where: { $0.listing.id == plugin.id && $0.listing.version == plugin.version }) { unload(plugin) }
        var loaded: [Loaded] = []
        var problems: [String: String] = [:]
        for item in enabled {
            if let existing = previous.first(where: { $0.id == item.listing.id && $0.version == item.listing.version }) {
                loaded.append(existing); continue
            }
            do { loaded.append(try Self.load(item.listing)) }
            catch { problems[item.listing.id] = Self.message(error) }
        }
        snapshot.set(loaded)
        for plugin in loaded where !previous.contains(where: { $0.lease == plugin.lease }) {
            let isProvider = plugin.uses.contains("provider")
            if isProvider { PluginHost.providerLeases.insert(plugin.lease) }
            let reply = Self.call(plugin.entry, ["op": "load", "lease": plugin.lease])
            if let note = reply["note"] as? String, !note.isEmpty { deliver?(note) }
            if let error = reply["error"] as? String, isProvider || error.lowercased() != "unknown op" {
                problems[plugin.id] = error
            }
        }
        self.problems = problems
        timers.forEach { $0.invalidate() }
        timers = loaded.filter { $0.tick > 0 }.map { plugin in
            let timer = Timer(timeInterval: max(60, plugin.tick), repeats: true) { [weak self] _ in
                Task { await self?.tick(plugin) }
            }
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
    }

    private func unload(_ plugin: Loaded) {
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

    private func installApp(_ listing: Listing, _ name: String, _ data: Data, open: Bool) async throws {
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
        let target = Self.appsFolder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        try FileManager.default.moveItem(at: staged, to: target)
        if open { NSWorkspace.shared.open(target) }
    }

    private func tick(_ plugin: Loaded) async {
        let reply = await Self.offMain { Self.call(plugin.entry, ["op": "tick"]) }
        if snapshot.get().contains(where: { $0.lease == plugin.lease }), let note = reply["note"] as? String, !note.isEmpty { deliver?(note) }
    }

    private nonisolated static func library(_ listing: Listing) -> URL {
        folder.appendingPathComponent("\(listing.id)-\(listing.version).dylib")
    }

    private nonisolated static func load(_ listing: Listing) throws -> Loaded {
        guard let handle = dlopen(library(listing).path, RTLD_NOW | RTLD_LOCAL) else {
            throw FridayError("Could not load \(listing.name): \(dlerror().map { String(cString: $0) } ?? "unknown error")")
        }
        guard let symbol = dlsym(handle, "friday_plugin") else { throw FridayError("\(listing.name) has no friday_plugin entry.") }
        let entry = unsafeBitCast(symbol, to: Entry.self)
        let described = call(entry, ["op": "describe", "friday": 1])
        if let error = described["error"] as? String { throw FridayError("\(listing.name): \(error)") }
        let prefix = listing.id.replacingOccurrences(of: "-", with: "_") + "_"
        let uses = (described["uses"] as? [String] ?? []).sorted()
        guard uses == (listing.uses ?? []).sorted() else { throw FridayError("\(listing.name) uses parts of Friday its store listing does not name.") }
        if !uses.isEmpty {
            guard let register = dlsym(handle, "friday_plugin_host") else { throw FridayError("\(listing.name) has no friday_plugin_host entry.") }
            unsafeBitCast(register, to: PluginHost.Register.self)(PluginHost.callback)
        }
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
        return Loaded(id: listing.id, name: listing.name, version: listing.version, entry: entry, tools: tools, instructions: instructions, tick: tick, narrated: narrated, voiceOnly: voiceOnly, uses: uses)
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
            @_cdecl("friday_plugin")
            public func fridayPlugin(_ request: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
                let input = (try? JSONSerialization.jsonObject(with: Data(String(cString: request).utf8))) as? [String: Any] ?? [:]
                var reply: [String: Any] = [:]
                switch input["op"] as? String {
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
        if let loaded = plugins.snapshot.get().first { await plugins.tick(loaded) }
        check(notes == ["Echo ticked"], "tick note delivered")
        check(Plugins.readSaved().first?.enabled == true, "install saved")
        plugins.setEnabled("echo", false)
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
        plugins.setEnabled("local-prov", false)
        check(!Provider.shared.usesLocal, "disable unloads plugin and clears endpoint")
        plugins.setEnabled("local-prov", true)
        check(Provider.shared.usesLocal, "re-enable restores endpoint")
        plugins.shutdown()
        check(!Provider.shared.usesLocal, "shutdown unloads plugin and clears endpoint")
        plugins.uninstall("local-prov")
        return passed
    }
}
