import AppKit
import Combine
import FridayChat
import FridayUI
import SQLite3

struct FridayAgents: Sendable {
    var command: [String]
    var launch: [String]

    static let checkInterval = Duration.milliseconds(1500)
    static let doneDelay = Duration.seconds(1)
    fileprivate static let ended: Set<String> = ["completed", "failed", "interrupted", "cancelled", "rolled_back"]
    static var primaryApp: String { Plugins.appsFolder.appendingPathComponent("Friday Chat.app").path }
    static var legacyApp: String { Plugins.appsFolder.appendingPathComponent("Friday Agents Chat.app").path }
    static var app: String {
        let fm = FileManager.default
        if fm.fileExists(atPath: primaryApp) { return primaryApp }
        return fm.fileExists(atPath: legacyApp) ? legacyApp : primaryApp
    }
    static var stagedApp: String { Config.home.appendingPathComponent("Pending/Friday Chat.app").path }

    static var installed: Bool { FileManager.default.fileExists(atPath: app) }
    static let bundleID = "com.kristianvastveit.friday.complex"
    static var runningApp: NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundleID }
    }

    @discardableResult
    static func applyStagedUpdateIfNeeded(stagedPath: String = stagedApp, targetPath: String = primaryApp, isRunning: Bool = runningApp != nil) -> Bool {
        guard !isRunning else { return false }
        let fm = FileManager.default
        guard fm.fileExists(atPath: (stagedPath as NSString).appendingPathComponent("Contents/Info.plist")) else { return false }
        let stagedURL = URL(fileURLWithPath: stagedPath)
        let targetURL = URL(fileURLWithPath: targetPath)
        do {
            if fm.fileExists(atPath: targetPath) {
                _ = try fm.replaceItemAt(targetURL, withItemAt: stagedURL)
            } else {
                try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: stagedURL, to: targetURL)
            }
            if targetPath == primaryApp, fm.fileExists(atPath: legacyApp) {
                try? fm.removeItem(atPath: legacyApp)
            }
            Log.write("subagents: installed staged Friday Chat")
            return true
        } catch {
            Log.write("subagents: installing staged Friday Chat failed: \(error.localizedDescription)")
            return false
        }
    }
    // The chat mirrors this file as its Dock menu, so its icon stands in for Friday's while it runs.
    static var menuFile: URL {
        URL(fileURLWithPath: (Config.agentsHome as NSString).expandingTildeInPath).appendingPathComponent("friday-menu.json")
    }
    static func dockPolicy(chatOpen: Bool) -> NSApplication.ActivationPolicy {
        Config.showInDock && !chatOpen ? .regular : .accessory
    }

    // An inherited TMPDIR can be an agent's scratch folder that is deleted later; omo then cannot start.
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        if confstr(_CS_DARWIN_USER_TEMP_DIR, &path, path.count) > 0 { env["TMPDIR"] = String(cString: path) }
        return env
    }
    static var omoBinary: String? {
        if let override = Env.omoBin {
            return FileManager.default.isExecutableFile(atPath: override) ? override : nil
        }
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin/omo", "/opt/homebrew/bin/omo", "/usr/local/bin/omo"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    static var omoInstalled: Bool {
        omoBinary != nil || Env.omoBin == nil && FileManager.default.fileExists(atPath: "\(NSHomeDirectory())/.omo/binary-runtime")
    }
    private static var developerCopy: Bool { UserDefaults.standard.string(forKey: "deskPath") != nil || !installed }
    static var available: Bool {
        installed || FileManager.default.fileExists(atPath: (Config.agentsPath as NSString).expandingTildeInPath + "/apps/server/dist/bin.mjs")
    }

    static var configured: FridayAgents {
        let home = (Config.agentsHome as NSString).expandingTildeInPath
        guard developerCopy else {
            return FridayAgents(
                command: ["/bin/zsh", "-lc", "T3CODE_HOME=\"$1\" ELECTRON_RUN_AS_NODE=1 exec \"$2\" \"$0/Contents/Resources/app.asar/apps/server/dist/bin.mjs\" \"${@:3}\"", app, home, Bundle(path: app)?.executablePath ?? app],
                launch: ["/usr/bin/open", "-a", app]
            )
        }
        let root = (Config.agentsPath as NSString).expandingTildeInPath
        return FridayAgents(
            command: ["/bin/zsh", "-lc", "T3CODE_HOME=\"$1\" exec node \"$0\" \"${@:2}\"", root + "/apps/server/dist/bin.mjs", home],
            launch: ["/bin/zsh", "-lc", "cd \"$0/apps/desktop\" && unset ELECTRON_RUN_AS_NODE VITE_DEV_SERVER_URL && T3CODE_HOME=\"$1\" exec node scripts/start-electron.mjs", root, home]
        )
    }

    static func moveOldHome() {
        guard UserDefaults.standard.string(forKey: "deskHome") == nil else { return }
        let old = NSHomeDirectory() + "/.friday-complex"
        let home = (Config.agentsHome as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: old), !FileManager.default.fileExists(atPath: home) else { return }
        do { try FileManager.default.moveItem(atPath: old, toPath: home) } catch {
            Log.write("subagents: moving \(old) to \(home) failed: \(error.localizedDescription)")
        }
    }

    @MainActor static func openApp() {
        applyStagedUpdateIfNeeded()
        if installed && !developerCopy {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.environment = environment
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app), configuration: config)
            return
        }
        guard available else {
            DashboardWindow.shared.show(page: .store)
            return
        }
        spawn(configured.launch)
    }

    @discardableResult
    private static func spawn(_ launch: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch[0])
        process.arguments = Array(launch.dropFirst())
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch {
            Log.write("subagents: starting Friday Chat failed: \(error.localizedDescription)")
            return false
        }
        return true
    }

    struct Turn: Sendable {
        var threadID = ""
        var status = "failed"
        var reply = ""
        var error = ""
        var requestID = ""
        var approval = false
        var questions: [PromptQuestion] = []

        init(status: String, reply: String = "", error: String = "") {
            self.status = status
            self.reply = reply
            self.error = error
        }

        @MainActor init(json: JSON) {
            threadID = json["threadId"] as? String ?? ""
            status = json["status"] as? String ?? "failed"
            reply = json["reply"] as? String ?? ""
            error = json["error"] as? String ?? ""
            readRequest((json["pendingRequests"] as? [JSON])?.first)
        }

        @MainActor mutating func readRequest(_ request: JSON?) {
            guard let request else { return }
            requestID = request["requestId"] as? String ?? ""
            questions = AgentBridge.parseQuestions(request["questions"] as? [JSON] ?? [])
            if questions.isEmpty {
                approval = true
                questions = [PromptQuestion(id: "decision", header: "Approve", question: request["summary"] as? String ?? "The agent asks for permission.", options: [
                    PromptOption(label: "Approve"), PromptOption(label: "Deny"),
                ])]
            }
        }
    }

    func cli(_ arguments: [String], timeout: Double = 60) async -> ProcessResult {
        await Updater.runProcess(command[0], Array(command.dropFirst()) + arguments, env: FridayAgents.environment, timeout: timeout)
    }

    func thread(_ arguments: [String], timeout: Double = 60) async -> ProcessResult {
        await cli(["thread"] + arguments, timeout: timeout)
    }

    func projects() async -> Result<[DropProject], FridayError> {
        let result = await cli(["project", "list", "--json"], timeout: 30)
        guard result.succeeded, let rows = (try? JSONSerialization.jsonObject(with: Data(result.stdout.utf8))) as? [JSON] else {
            let output = (result.stderr.isEmpty ? result.stdout : result.stderr).trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)
            Log.write("desk: project list failed: \(output)")
            return .failure(FridayError(output.isEmpty ? "t3 project list exited with status \(result.status)." : String(output)))
        }
        return .success(rows.compactMap { row in
            guard let title = row["title"] as? String, let path = row["workspaceRoot"] as? String else { return nil }
            let icon = row["projectIcon"] as? JSON
            let monogram = row["monogram"] as? JSON
            return DropProject(
                title: title,
                path: path,
                iconPath: row["faviconPath"] as? String,
                emoji: icon?["kind"] as? String == "emoji" ? icon?["emoji"] as? String : nil,
                letters: monogram?["text"] as? String,
                color: monogram?["color"] as? String
            )
        })
    }

    private static let linkSegmentAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))

    private static func readStore<T>(_ work: (OpaquePointer, String) -> T?) -> T? {
        let userdata = URL(fileURLWithPath: (Config.agentsHome as NSString).expandingTildeInPath).appendingPathComponent("userdata")
        let dbPath = userdata.appendingPathComponent("statev2.sqlite").path
        guard FileManager.default.fileExists(atPath: dbPath) else { return nil }
        let envID = (try? String(contentsOf: userdata.appendingPathComponent("environment-id"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 1000)
        return work(db, envID)
    }

    private static func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard let cstr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cstr)
    }

    static func readProjectsFast() -> [DropProject]? {
        readStore { db, _ in
            let sql = """
                SELECT title, workspace_root, favicon_path, project_icon_json
                FROM projection_projects
                WHERE deleted_at IS NULL AND archived_at IS NULL
                ORDER BY updated_at DESC
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            var list: [DropProject] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let title = columnText(stmt, 0), let path = columnText(stmt, 1) else { continue }
                let favicon = columnText(stmt, 2).flatMap { $0.isEmpty ? nil : $0 }
                let iconJSON = columnText(stmt, 3).flatMap { decodeJSON(Data($0.utf8)) }
                let kind = iconJSON?["kind"] as? String
                let emoji = kind == "emoji" ? iconJSON?["emoji"] as? String : nil
                let letters = kind == "monogram" ? iconJSON?["text"] as? String : nil
                let color = iconJSON?["color"] as? String
                let resolvedFavicon = favicon.map { $0.hasPrefix("/") ? $0 : (path as NSString).appendingPathComponent($0) }
                list.append(DropProject(title: title, path: path, iconPath: resolvedFavicon, emoji: emoji, letters: letters, color: color))
            }
            return list
        }
    }

    static func readThreadsFast(kind: String) -> (threads: [JSON], links: [String: String])? {
        readStore { db, envID in
            guard !envID.isEmpty else { return nil }
            let encodedEnv = envID.addingPercentEncoding(withAllowedCharacters: linkSegmentAllowed) ?? envID
            let sql = """
                SELECT
                    t.thread_id,
                    t.title,
                    COALESCE(t.provider_instance_id, t.default_provider, ''),
                    t.updated_at,
                    p.title,
                    COALESCE(
                        (SELECT r.status FROM orchestration_v2_projection_runs r WHERE r.thread_id = t.thread_id ORDER BY r.ordinal DESC LIMIT 1),
                        'idle'
                    ),
                    COALESCE(
                        (SELECT group_concat(COALESCE(json_extract(s.payload_json, '$.description'), 'subagent'), char(31))
                         FROM orchestration_v2_projection_subagents s
                         WHERE s.thread_id = t.thread_id AND s.status IN ('queued', 'running', 'waiting')),
                        ''
                    )
                FROM orchestration_v2_projection_threads t
                JOIN projection_projects p ON p.project_id = t.project_id
                WHERE t.deleted_at IS NULL
                  AND t.archived_at IS NULL
                  AND p.deleted_at IS NULL
                  AND COALESCE(json_extract(t.payload_json, '$.lineage.relationshipToParent'), '') != 'subagent'
                ORDER BY t.updated_at DESC
                LIMIT 200
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            var threads: [JSON] = []
            var links: [String: String] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let id = columnText(stmt, 0) else { continue }
                let provider = columnText(stmt, 2) ?? ""
                let agent = provider == "omo" ? "complex" : provider
                guard kind.isEmpty || agent == kind else { continue }
                let encodedID = id.addingPercentEncoding(withAllowedCharacters: linkSegmentAllowed) ?? id
                links[id] = "https://app.t3.codes/threads/\(encodedEnv)/\(encodedID)"
                var thread: JSON = [
                    "id": id,
                    "agent": agent,
                    "title": columnText(stmt, 1) ?? "",
                    "project": columnText(stmt, 4) ?? "",
                    "status": columnText(stmt, 5) ?? "idle",
                    "updated": columnText(stmt, 3) ?? "",
                ]
                let waitingRaw = columnText(stmt, 6) ?? ""
                if !waitingRaw.isEmpty {
                    let waiting = waitingRaw.split(separator: "\u{1f}").map(String.init)
                    if !waiting.isEmpty {
                        thread["status"] = "working"
                        thread["waiting_on"] = waiting
                    }
                }
                threads.append(thread)
                if threads.count >= 25 { break }
            }
            return (threads, links)
        }
    }

    private static func serverDown(_ result: ProcessResult) -> Bool {
        !result.succeeded && (result.stderr + result.stdout).contains("No running")
    }

    func ready() async -> Bool {
        guard FridayAgents.serverDown(await thread(["list", "--json"])) else { return true }
        Log.write("subagents: starting Friday Chat")
        guard FridayAgents.spawn(launch) else { return false }
        for _ in 0..<180 {
            try? await Task.sleep(for: .milliseconds(500))
            if await providers().contains(where: { $0["ready"] as? Bool == true }) { return true }
        }
        return false
    }

    private func providers() async -> [JSON] {
        let result = await thread(["providers", "--json"])
        return (try? JSONSerialization.jsonObject(with: Data(result.stdout.utf8))) as? [JSON] ?? []
    }

    func agents() async -> [String: String] {
        await providers().reduce(into: [:]) { models, row in
            if let id = row["providerInstanceId"] as? String { models[id] = row["defaultModel"] as? String ?? "" }
        }
    }

    struct Launch: Sendable {
        var threadID = ""
        var runID = ""
        var error = ""
    }

    func launch(_ arguments: [String]) async -> Launch {
        var result = await thread(arguments + ["--json"])
        if arguments.first == "start", !result.succeeded, (result.stderr + result.stdout).contains("project matches") {
            _ = await cli(["project", "add", arguments[1]])
            result = await thread(arguments + ["--json"])
        }
        guard result.succeeded, let json = decodeJSON(Data(result.stdout.utf8)) else {
            let error = (result.stderr.isEmpty ? result.stdout : result.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            return Launch(error: error.isEmpty ? "Friday Chat gave no answer." : String(error.prefix(600)))
        }
        return Launch(threadID: json["threadId"] as? String ?? "", runID: json["runId"] as? String ?? "")
    }

    struct Progress {
        var turn: Turn?
        var run = ""
        var output = ""
        var closed = false
    }

    @MainActor func check(_ threadID: String) async -> Progress {
        let result = await thread(["show", threadID, "--messages", "3", "--json"], timeout: 15)
        guard let json = decodeJSON(Data(result.stdout.utf8)), let thread = json["thread"] as? JSON else {
            guard FridayAgents.serverDown(result) else { return Progress() }
            return Progress(turn: Turn(status: "failed", error: "Friday Chat closed while this was running. Open it to see the thread."), closed: true)
        }
        let status = thread["status"] as? String ?? ""
        let run = thread["latestRunId"] as? String ?? ""
        let replies = (json["messages"] as? [JSON] ?? []).filter { $0["role"] as? String == "assistant" }
        let waitingOn = (thread["pendingBackgroundTasks"] as? [JSON] ?? []).compactMap { $0["description"] as? String ?? $0["kind"] as? String }
        var progress = Progress(run: run, output: waitingOn.isEmpty ? replies.last?["text"] as? String ?? "" : "Waiting on " + waitingOn.joined(separator: ", "))
        let request = (json["pendingRequests"] as? [JSON])?.first
        guard request != nil || (FridayAgents.ended.contains(status) && waitingOn.isEmpty) else { return progress }
        let reply = status == "completed" ? replies.last { $0["runId"] as? String == run }?["text"] as? String ?? "" : ""
        var turn = Turn(status: request == nil ? status : "waiting", reply: reply, error: json["error"] as? String ?? "")
        turn.readRequest(request)
        progress.turn = turn
        return progress
    }

    func readState(_ threadID: String) async -> (unread: Bool, archived: Bool)? {
        let result = await thread(["show", threadID, "--messages", "0", "--json"], timeout: 15)
        guard let thread = decodeJSON(Data(result.stdout.utf8))?["thread"] as? JSON, let unread = thread["unread"] as? Bool else { return nil }
        return (unread, thread["archived"] as? Bool ?? false)
    }

    func messages(_ threadID: String, limit: Int) async -> [JSON]? {
        let result = await thread(["show", threadID, "--messages", "\(limit)", "--json"], timeout: 15)
        guard let json = decodeJSON(Data(result.stdout.utf8)), let messages = json["messages"] as? [JSON] else { return nil }
        return messages.compactMap { message in
            guard let role = message["role"] as? String,
                  let text = (message["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return AgentBridge.trimmedTurn(role: role, text: text)
        }
    }
}

@MainActor
final class OmoInstaller: ObservableObject {
    static let shared = OmoInstaller()
    static let installCommand = "curl -fsSL https://get.omo.dev/install.sh | bash"

    @Published private(set) var busy = false
    @Published private(set) var status = ""

    /// Installs omo, or updates the one already here (an old omo breaks Friday Chat's threads), then registers Friday with it.
    @discardableResult
    func install(onProgress: ((String) -> Void)? = nil) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        let update = FridayAgents.omoInstalled
        status = update ? "Updating omo…" : "Downloading omo…"
        onProgress?(status)
        let result = update
            ? await Updater.runProcess("/bin/zsh", ["-lc", "\"$0\" update", FridayAgents.omoBinary ?? "omo"], timeout: 300)
            : await Updater.runProcess("/bin/zsh", ["-lc", Self.installCommand], timeout: 900)
        if update && !result.succeeded {
            Log.write("omo update: failed: \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).suffix(240))")
        }
        if (result.succeeded || update) && FridayAgents.omoInstalled {
            do { try MCPRegistration.registerAll() } catch { Log.write("mcp registration: \(error.localizedDescription)") }
            status = "Installed."
            onProgress?(status)
            return true
        }
        let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).suffix(240)
        status = detail.isEmpty ? "omo install failed." : "omo install failed: \(detail)"
        Log.write("omo install: \(status)")
        onProgress?(status)
        return false
    }
}

@MainActor
final class Subagents {
    static let shared = Subagents(file: Config.home.appendingPathComponent("subagents.json"))

    enum Stage: String, Codable {
        case working, question, result, problem
    }

    struct Job: Codable {
        var id = UUID().uuidString.lowercased()
        var title: String
        var agent: String
        var stage = Stage.working
        var summary = ""
        var questions: [PromptQuestion] = []
        var threadID = ""
        var runID: String?
        var requestID = ""
        var approval = false
        var goal: String
        var folder: String
        var lastAsk: String
        var runner: String?
        var read: Bool?
    }

    private(set) var jobs: [Job] = []
    private var heads: [String: (state: AppState, island: IslandController?)] = [:]
    private var liveProgress: [String: AgentBridge.LiveProgress] = [:]
    private var workingSessions: [AgentBridge.ConnectedSession] = []
    private var managedZooIDs: Set<String> = []
    private var livePollTimer: Timer?
    private var livePollInFlight = false
    private var marking: Set<String> = []
    private var restoring = false
    private var work: [Task<Void, Never>] = []
    private let file: URL
    var desk: FridayAgents?
    private var threadLinks: [String: String] = [:]
    var showsHeads = true
    var fullScreenVideo = false {
        didSet { for head in heads.values where head.state.fullScreenVideo != fullScreenVideo { head.state.fullScreenVideo = fullScreenVideo } }
    }
    var fullScreenScreenIDs: Set<String> = [] {
        didSet { for head in heads.values where head.state.fullScreenScreenIDs != fullScreenScreenIDs { head.state.fullScreenScreenIDs = fullScreenScreenIDs } }
    }
    var fullScreenTransition = FullScreenTransition(screenIDs: [], nonce: 0) {
        didSet { for head in heads.values where head.state.fullScreenTransition != fullScreenTransition { head.state.fullScreenTransition = fullScreenTransition } }
    }
    var zooState: AppState? = .shared
    var zooController: AgentZooController = .shared
    var consent = Subagents.consent(through: .shared)
    var summarizer: (@MainActor (String) async -> String?)?
    var onProblem: (@MainActor (String) -> Void)?
    var projectsRoot = NSHomeDirectory() + "/projects"

    init(file: URL) {
        self.file = file
    }

    static func consent(through bridge: AgentBridge) -> @MainActor (String, String) async -> Bool {
        { question, note in
            let answer = await bridge.askQuestion(questions: [PromptQuestion(
                id: "start", header: "Hand off", question: question,
                options: [PromptOption(label: "Start", description: note), PromptOption(label: "Not now")]
            )])
            let picked = ((answer["answers"] as? JSON)?["start"] as? JSON)?["selected"] as? [String]
            return picked == ["Start"]
        }
    }

    func start() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Job].self, from: data) { jobs = saved }
        for index in jobs.indices where jobs[index].stage == .working {
            if jobs[index].threadID.isEmpty || jobs[index].runner != nil {
                jobs[index].stage = .problem
                jobs[index].summary = "Friday restarted while this was running. Open the thread in Friday Chat to see where it is, or tell it what to do next."
            } else {
                jobs[index].runID = nil
            }
        }
        restoring = true
        jobs.forEach(show)
        restoring = false
        let desk = desk ?? .configured
        for job in jobs {
            if job.stage == .working {
                work.append(Task { [weak self] in await self?.watch(job.id, desk) })
            } else if job.stage == .question {
                follow(job.id, desk)
            }
        }
    }

    func state(for id: String) -> AppState? {
        heads[id]?.state
    }

    func direct(_ text: String, casual: Bool, folder: String?, images: [Data] = [], files: [ChatFile] = [], fromPhone: Bool = false) {
        work.append(Task { [weak self] in
            guard let self else { return }
            if fromPhone, !Config.relayAutomatic {
                guard await consent("Your iPhone asks:\n\(text)", "Runs as a Casual thread in Friday Chat.") else { return }
            }
            let result = await handOff(goal: text, folder: folder ?? NSHomeDirectory(), agent: casual ? "casual" : "", images: images, files: files)
            guard let error = result["error"] as? String else { return }
            Log.write("subagents: direct message not started: \(error)")
            AppState.shared.nudge = error
        })
    }

    func projects() async -> Result<[DropProject], FridayError> {
        guard desk != nil || FridayAgents.available else { return .failure(FridayError("Friday Chat is not installed.")) }
        if desk == nil, let cached = FridayAgents.readProjectsFast() { return .success(cached) }
        return await (desk ?? .configured).projects()
    }

    func agentThreads(kind: String) async -> JSON {
        if desk == nil, let fast = FridayAgents.readThreadsFast(kind: kind) {
            for (id, link) in fast.links { threadLinks[id] = link }
            return fast.threads.isEmpty ? ["threads": [JSON](), "message": "No threads in Friday Chat yet."] : ["threads": fast.threads]
        }
        let desk = desk ?? .configured
        let projects: [DropProject]
        switch await self.projects() {
        case .failure(let error):
            return ["error": "Friday Chat's threads could not be read: \(error.message) If it is not running, open it with open_app."]
        case .success(let list): projects = list
        }
        let rows = await withTaskGroup(of: [JSON].self) { group in
            var all: [JSON] = []
            for (index, project) in projects.enumerated() {
                if index >= 4, let threads = await group.next() { all += threads }
                group.addTask {
                    let result = await desk.thread(["list", "--project", project.path, "--json"], timeout: 30)
                    let threads = (try? JSONSerialization.jsonObject(with: Data(result.stdout.utf8))) as? [JSON] ?? []
                    return threads.map { $0.merging(["project": project.title]) { $1 } }
                }
            }
            for await threads in group { all += threads }
            return all
        }
        let threads = rows.compactMap { row -> JSON? in
            guard let id = row["threadId"] as? String else { return nil }
            let provider = row["providerInstanceId"] as? String ?? ""
            let agent = provider == "omo" ? "complex" : provider
            guard kind.isEmpty || agent == kind else { return nil }
            if let link = row["link"] as? String { threadLinks[id] = link }
            var thread: JSON = ["id": id, "agent": agent, "title": row["title"] ?? "", "project": row["project"] ?? "", "status": row["status"] ?? "", "updated": row["updatedAt"] ?? ""]
            let waitingOn = (row["pendingBackgroundTasks"] as? [JSON] ?? []).compactMap { $0["description"] as? String ?? $0["kind"] as? String }
            if !waitingOn.isEmpty {
                thread["status"] = "working"
                thread["waiting_on"] = waitingOn
            }
            return thread
        }
        .sorted { ($0["updated"] as? String ?? "") > ($1["updated"] as? String ?? "") }
        return threads.isEmpty ? ["threads": [JSON](), "message": "No threads in Friday Chat yet."] : ["threads": Array(threads.prefix(25))]
    }

    func runningAgentThreads() async -> Int {
        guard FridayAgents.runningApp != nil else { return 0 }
        let threads = await agentThreads(kind: "")["threads"] as? [JSON] ?? []
        return threads.filter {
            let status = $0["status"] as? String ?? ""
            return !status.isEmpty && status != "idle" && !FridayAgents.ended.contains(status)
        }.count
    }

    func openAgentThread(_ id: String) async -> JSON {
        guard let link = threadLinks[id] else { return ["error": "Unknown thread id; call list_agent_threads first."] }
        guard FridayAgents.installed else { return ["error": "Friday Chat is not installed."] }
        let result = await Updater.runProcess("/usr/bin/open", ["-a", FridayAgents.app, link], env: FridayAgents.environment, timeout: 15)
        return result.succeeded ? ["ok": true] : ["error": "Could not open the thread: \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"]
    }

    private func openDraft(goal: String, folder: String, agent: String, attachments: [String]) async -> JSON {
        guard FridayAgents.installed else { return ["error": "Friday Chat is not installed."] }
        var link = URLComponents(string: "https://app.t3.codes/new")!
        link.queryItems = [
            URLQueryItem(name: "prompt", value: goal),
            URLQueryItem(name: "project", value: folder),
            URLQueryItem(name: "provider", value: agent.isEmpty ? "omo" : agent),
        ] + attachments.map { URLQueryItem(name: "attach", value: $0) }
        link.percentEncodedQuery = link.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let result = await Updater.runProcess("/usr/bin/open", ["-a", FridayAgents.app, link.url!.absoluteString], env: FridayAgents.environment, timeout: 15)
        guard result.succeeded else {
            return ["error": "Could not open the draft: \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"]
        }
        return ["drafted": true, "message": "The draft is open in Friday Chat for the user to read and send. Nothing runs until they send it."]
    }

    func createProject(named name: String) async -> Result<String, FridayError> {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else {
            return .failure(FridayError("\(name) is not a folder name."))
        }
        let folder = (projectsRoot as NSString).appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: folder) else {
            return .failure(FridayError("\((folder as NSString).abbreviatingWithTildeInPath) already exists."))
        }
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        } catch {
            return .failure(FridayError("Could not create \(folder): \(error.localizedDescription)"))
        }
        let git = await Updater.runProcess("/usr/bin/git", ["init", "-q"], cwd: folder)
        guard git.succeeded else { return .failure(FridayError("git init failed in \(folder): \(git.stderr)")) }
        let added = await (desk ?? .configured).cli(["project", "add", folder])
        guard added.succeeded else { return .failure(FridayError("Friday Chat did not add \(folder): \(added.stderr)")) }
        Log.write("subagents: created project \(folder)")
        return .success(folder)
    }

    func handOff(goal: String, folder: String, agent: String, casual: Bool = false, runner: String? = nil, newProject: String = "", screenshot: Bool = false, images: [Data] = [], files: [ChatFile] = [], paths: [String] = [], finderSelection: Bool = false, draft: Bool = false) async -> JSON {
        var goal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        var folder = (folder.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        let named = agent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let agent = casual || named == "casual" ? "casual" : named == "complex" ? "" : named
        let newProject = newProject.trimmingCharacters(in: .whitespacesAndNewlines)
        if goal.isEmpty, (!images.isEmpty || !files.isEmpty) {
            goal = images.isEmpty ? "See the attached file(s)." : "See the attached image(s)."
        }
        guard !goal.isEmpty else { return ["error": "Say what the job is."] }
        if !newProject.isEmpty {
            guard runner == nil else { return ["error": "A new project can only be started in Friday Chat."] }
            switch await createProject(named: newProject) {
            case .success(let created): folder = created
            case .failure(let error): return ["error": error.message]
            }
        }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else {
            return ["error": "No project folder at \(folder). Ask the user which project this is for."]
        }
        var attached = paths.map { ($0.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath }.filter { !$0.isEmpty }
        if finderSelection {
            guard let picked = await Task.detached(operation: { Computer.shared.finderSelection() }).value else {
                return ["error": "Could not read what is selected in Finder. Friday may need permission to control Finder in System Settings > Privacy & Security > Automation."]
            }
            guard !picked.isEmpty else { return ["error": "Nothing is selected in Finder."] }
            attached += picked
        }
        for path in attached {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return ["error": "No file at \(path)."] }
            guard !isDirectory.boolValue else { return ["error": "\(path) is a folder; attach files, not folders."] }
        }
        if draft, runner == nil {
            let id = UUID().uuidString
            let shot = screenshot ? await Self.screenshotFile(id) : nil
            let staged = (shot.map { [$0] } ?? []) + Self.writeAttachedImages(images, jobID: id) + Self.writeAttachedFiles(files, jobID: id)
            return await openDraft(goal: goal, folder: folder, agent: agent, attachments: staged.map(\.path) + attached)
        }
        guard runner != nil || desk != nil || (FridayAgents.available && FridayAgents.omoInstalled) else {
            return ["error": "omo sub-agents are not installed. The user can install omo in the dashboard under Connections."]
        }
        var choice: [String] = []
        let desk = desk ?? .configured
        if runner != nil {
            if !agent.isEmpty { choice = ["--provider", agent] }
        } else {
            guard await desk.ready() else {
                return ["error": "Friday Chat did not start. Its folder is set in the dashboard under Connections."]
            }
            if !agent.isEmpty {
                let known = await desk.agents()
                guard let model = known[agent] else {
                    return ["error": "No agent named \(agent) in Friday Chat. Available: \(known.keys.sorted().joined(separator: ", "))."]
                }
                guard !model.isEmpty else {
                    return ["error": "\(agent) has no default model in Friday Chat. Leave the agent out to use Friday Chat's own default."]
                }
                choice = ["--provider", agent, "--model", model]
            } else {
                choice = ["--provider", "omo", "--model", "default"]
            }
        }
        let job = Job(title: Self.title(goal), agent: agent.isEmpty ? (runner ?? "Friday Chat") : agent, goal: goal, folder: folder, lastAsk: goal, runner: runner)
        let savedFiles = Self.writeAttachedFiles(files, jobID: job.id)
        let attachedPaths = savedFiles.map(\.path) + attached
        let launchGoal = attachedPaths.isEmpty
            ? goal
            : ([goal] + attachedPaths.map { "[Attached file: \($0)]" }).joined(separator: "\n")
        jobs.append(job)
        save()
        show(job)
        var arguments = ["start", folder, launchGoal, "--title", job.title, "--generate-title"] + choice
        if runner != nil {
            run(job.id, arguments)
        } else {
            let shot = screenshot ? await Self.screenshotFile(job.id) : nil
            let pastedImageFiles = Self.writeAttachedImages(images, jobID: job.id)
            let tempImages = (shot.map { [$0] } ?? []) + pastedImageFiles
            for imageURL in tempImages { arguments += ["--image", imageURL.path] }
            let launched = await desk.launch(arguments)
            for imageURL in tempImages { try? FileManager.default.removeItem(at: imageURL) }
            guard adopt(job.id, launched) else {
                dismiss(job.id)
                return ["error": "Friday Chat did not start the thread: \(launched.error)"]
            }
            work.append(Task { [weak self] in await self?.watch(job.id, desk) })
        }
        return ["started": true, "message": runner != nil
            ? "Running. A second Friday on the screen edge brings its questions and results."
            : "Running in Friday Chat. A second Friday on the screen edge brings its questions and results."]
    }

    private static func writeAttachedImages(_ images: [Data], jobID: String) -> [URL] {
        images.enumerated().compactMap { index, data in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("friday-handoff-\(jobID)-img-\(index).jpg")
            do {
                try data.write(to: url)
                return url
            } catch {
                Log.write("subagents: attached image write failed: \(error.localizedDescription)")
                return nil
            }
        }
    }

    private static func writeAttachedFiles(_ files: [ChatFile], jobID: String) -> [URL] {
        guard !files.isEmpty else { return [] }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("friday-handoff-\(jobID)-files", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return files.compactMap { file in
            guard let data = Data(base64Encoded: file.data) else { return nil }
            let safeName = (file.name as NSString).lastPathComponent
            let url = dir.appendingPathComponent(safeName.isEmpty ? file.id : safeName)
            do {
                try data.write(to: url)
                return url
            } catch {
                Log.write("subagents: attached file write failed: \(error.localizedDescription)")
                return nil
            }
        }
    }

    private static func screenshotFile(_ id: String) async -> URL? {
        do {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("friday-handoff-\(id).jpg")
            try await Screen.capture(maxWidth: 1920, quality: 0.8).write(to: file)
            return file
        } catch {
            Log.write("subagents: screenshot for hand-off failed: \(error.localizedDescription)")
            return nil
        }
    }

    private static func title(_ goal: String) -> String {
        goal.count > 60 ? String(goal.prefix(57)) + "…" : goal
    }

    static func label(_ agent: String) -> String {
        switch agent {
        case "casual": "Casual"
        case "omo", "Friday Agents", "Friday Chat": "Complex"
        default: agent
        }
    }

    func mirror(_ cards: [IslandPromptItem]) {
        let sessions = Dictionary(grouping: cards, by: \.sessionID)
        for id in heads.keys.filter({ $0.hasPrefix("session:") && sessions[String($0.dropFirst(8))] == nil }) {
            let sessionID = String(id.dropFirst(8))
            if let removed = heads.removeValue(forKey: id) {
                if let frame = removed.island?.currentFrame, !frame.isEmpty,
                   workingSessions.contains(where: { $0.sessionID == sessionID }) {
                    zooController.arrive(ids: [sessionID], from: CGPoint(x: frame.midX, y: frame.midY))
                }
                removed.island?.remove()
            }
        }
        for (session, items) in sessions {
            let id = "session:" + session
            let head = heads[id] ?? makeHead(id, outside: true)
            heads[id] = head
            head.state.phase = .idle
            if head.state.prompts != items { head.state.prompts = items }
            place(id)
        }
        syncZoo()
    }

    func reply(_ id: String, answers: [String: PromptAnswer], text: String) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].stage != .working else { return }
        let job = jobs[index]
        var arguments: [String]
        if job.stage == .question, !job.requestID.isEmpty {
            arguments = ["answer", job.threadID, "--request", job.requestID]
            if job.approval {
                let approved = answers["decision"]?.selected.first == "Approve"
                arguments += ["--decision", approved ? "accept" : "decline"]
                if !approved, !text.isEmpty { arguments += ["--feedback", text] }
            } else {
                var encoded: JSON = [:]
                for question in job.questions {
                    let answer = answers[question.id] ?? PromptAnswer()
                    let typed = answer.text.isEmpty ? text : answer.text
                    if answer.selected.isEmpty {
                        encoded[question.id] = typed
                    } else if question.multiSelect {
                        encoded[question.id] = answer.selected
                    } else {
                        encoded[question.id] = answer.selected[0]
                    }
                }
                arguments += ["--answers", String(data: encodeJSON(encoded), encoding: .utf8) ?? "{}"]
            }
        } else {
            guard !text.isEmpty, !job.threadID.isEmpty else { return }
            arguments = ["send", job.threadID, text]
            jobs[index].lastAsk = text
        }
        jobs[index].stage = .working
        jobs[index].questions = []
        jobs[index].summary = ""
        save()
        show(jobs[index])
        run(id, arguments)
    }

    func syncWorkingSessions(_ sessions: [AgentBridge.ConnectedSession]) {
        workingSessions = sessions.filter { $0.state == "working" }
        let activeIDs = Set(workingSessions.map(\.sessionID))
        for session in workingSessions where !session.latestOutput.isEmpty {
            liveProgress[session.sessionID, default: AgentBridge.LiveProgress()].output = session.latestOutput
        }
        for key in liveProgress.keys where !jobs.contains(where: { $0.id == key }) && !activeIDs.contains(key) {
            liveProgress.removeValue(forKey: key)
        }
        syncZoo()
        updateLivePollTimer()
    }

    func updateLiveOutput(id: String, text: String) {
        let cleaned = AgentBridge.stripScaffolding(text)
        guard !cleaned.isEmpty else { return }
        let clipped = cleaned.count > 2000 ? String(cleaned.suffix(2000)) : cleaned
        var progress = liveProgress[id] ?? AgentBridge.LiveProgress()
        progress.output = clipped
        if let parsed = AgentBridge.parseProgressCounts(in: clipped) {
            progress.apply(done: parsed.done, total: parsed.total, now: parsed.now)
        } else if progress.totalSteps == 0 {
            let derived = AgentBridge.deriveStep(from: clipped)
            if !derived.isEmpty { progress.step = derived }
        }
        guard liveProgress[id] != progress else { return }
        liveProgress[id] = progress
        syncZoo()
    }

    private func updateLiveProgress(id: String, progress: AgentBridge.LiveProgress) {
        var next = progress
        if next.output.isEmpty { next.output = liveProgress[id]?.output ?? "" }
        guard liveProgress[id] != next else { return }
        liveProgress[id] = next
        syncZoo()
    }

    func steer(_ id: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if workingSessions.contains(where: { $0.sessionID == id }) {
            AgentBridge.shared.steer(sessionID: id, text: trimmed)
            return
        }
        if let job = jobs.first(where: { $0.id == id && $0.stage == .working }), !job.threadID.isEmpty {
            let desk = desk ?? .configured
            Task { _ = await desk.thread(["send", job.threadID, trimmed]) }
        }
    }

    func serve(_ input: JSON) async -> JSON {
        let id = input["id"] as? String ?? ""
        let job = jobs.first { $0.id == id }
        let op = input["op"] as? String ?? ""
        if op != "tasks", job == nil { return ["error": "No hand-off with id \(id)."] }
        switch op {
        case "tasks":
            return ["tasks": jobs.map { job in
                var row: JSON = ["id": job.id, "title": job.title, "agent": job.agent, "folder": job.folder, "stage": job.stage.rawValue, "asked": job.lastAsk, "summary": job.summary]
                if job.stage == .question {
                    row["questions"] = job.questions.map { ["id": $0.id, "question": $0.question, "options": $0.options.map(\.label), "multiSelect": $0.multiSelect] as JSON }
                }
                return row
            }]
        case "read":
            let limit = max(2, min(20, (input["limit"] as? NSNumber)?.intValue ?? 6))
            guard let job, job.runner == nil, !job.threadID.isEmpty,
                  let messages = await (desk ?? .configured).messages(job.threadID, limit: limit) else { return ["error": "Couldn't read this hand-off's thread."] }
            return ["id": id, "messages": messages]
        case "reply":
            let text = (input["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let job, !text.isEmpty else { return ["error": "Nothing to send."] }
            switch job.stage {
            case .question: return ["error": "It is waiting on a question: answer it first."]
            case .working: steer(id, text: text)
            case .result, .problem: reply(id, answers: [:], text: text)
            }
            return ["sent": true]
        case "answer":
            guard let job, job.stage == .question else { return ["error": "This hand-off has no open question."] }
            var answers: [String: PromptAnswer] = [:]
            for item in input["answers"] as? [JSON] ?? [] {
                let qid = (item["question_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? job.questions.first?.id ?? ""
                answers[qid] = PromptAnswer(selected: item["selected"] as? [String] ?? [], text: item["text"] as? String ?? "")
            }
            guard !answers.isEmpty else { return ["error": "No answer given."] }
            reply(id, answers: answers, text: "")
            return ["answered": true]
        default:
            return ["error": "Friday has no op called \(op)."]
        }
    }

    private func syncZoo() {
        guard let zooState else { return }
        let existingStart = Dictionary(uniqueKeysWithValues: zooState.runningAgents.map { ($0.id, $0.startedAt) })
        var active: [RunningAgentJob] = []
        var nextIDs: Set<String> = []

        for job in jobs where job.stage == .working {
            nextIDs.insert(job.id)
            let prog = liveProgress[job.id]
            let step = (prog?.step.isEmpty == false) ? prog!.step : "Working…"
            active.append(RunningAgentJob(
                id: job.id,
                name: job.title,
                agent: Self.label(job.agent),
                step: step,
                latestOutput: prog?.output ?? "",
                canSteer: !job.threadID.isEmpty,
                stepIndex: prog?.stepIndex ?? 0,
                totalSteps: prog?.totalSteps ?? 0,
                progress: prog?.progress,
                startedAt: existingStart[job.id] ?? Date()
            ))
        }
        for session in workingSessions where heads["session:" + session.sessionID]?.state.prompts.isEmpty != false {
            nextIDs.insert(session.sessionID)
            let name = session.title.isEmpty ? session.agent : session.title
            let prog = liveProgress[session.sessionID]
            let step = !session.step.isEmpty ? session.step : ((prog?.step.isEmpty == false) ? prog!.step : "Working…")
            let totalSteps = session.totalSteps > 0 ? session.totalSteps : (prog?.totalSteps ?? 0)
            let stepIndex = session.totalSteps > 0 ? session.stepIndex : (prog?.stepIndex ?? 0)
            let progress = session.progress ?? prog?.progress
            active.append(RunningAgentJob(
                id: session.sessionID,
                name: name,
                agent: session.agent,
                step: step,
                latestOutput: prog?.output.isEmpty == false ? prog!.output : session.latestOutput,
                canSteer: true,
                stepIndex: stepIndex,
                totalSteps: totalSteps,
                progress: progress,
                startedAt: existingStart[session.sessionID] ?? Date()
            ))
        }

        let removed = managedZooIDs.subtracting(nextIDs)
        for id in removed {
            zooState.removeRunningAgent(id: id)
        }
        for entry in active {
            zooState.upsertRunningAgent(entry)
        }
        managedZooIDs = nextIDs
    }

    private func updateLivePollTimer() {
        if !workingSessions.isEmpty {
            guard livePollTimer == nil else { return }
            livePollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    await self?.pollLiveOutputs()
                }
            }
            Task { [weak self] in await self?.pollLiveOutputs() }
        } else {
            livePollTimer?.invalidate()
            livePollTimer = nil
        }
    }

    private func pollLiveOutputs() async {
        guard !livePollInFlight else { return }
        livePollInFlight = true
        defer { livePollInFlight = false }

        let sessionSnapshots = workingSessions.map { ($0.sessionID, $0.transcriptPath) }
        for (sid, path) in sessionSnapshots where !path.isEmpty {
            let progress = await Task.detached(priority: .utility) {
                AgentBridge.readLiveProgress(path: path)
            }.value
            if !progress.output.isEmpty || !progress.step.isEmpty || progress.progress != nil {
                updateLiveProgress(id: sid, progress: progress)
            }
        }

    }

    func markRead(_ id: String) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].stage == .result,
              jobs[index].runner == nil, !jobs[index].threadID.isEmpty else { return dismiss(id) }
        jobs[index].read = true
        save()
        show(jobs[index])
        let threadID = jobs[index].threadID
        let desk = desk ?? .configured
        marking.insert(id)
        work.append(Task { [weak self] in
            _ = await desk.thread(["read", threadID], timeout: 15)
            self?.marking.remove(id)
        })
    }

    func watchReads() async {
        while true {
            try? await Task.sleep(for: .seconds(10))
            await syncReads()
        }
    }

    func syncReads(thread: String? = nil) async {
        let desk = desk ?? .configured
        for job in jobs where (thread == nil || job.threadID == thread) && job.stage == .result && job.runner == nil && !job.threadID.isEmpty && !marking.contains(job.id) {
            guard let chat = await desk.readState(job.threadID),
                  let index = jobs.firstIndex(where: { $0.id == job.id }), jobs[index].stage == .result,
                  jobs[index].read == job.read, !marking.contains(job.id) else { continue }
            if chat.archived, job.read == true {
                dismiss(job.id)
            } else if chat.unread == (job.read == true) {
                jobs[index].read = !chat.unread
                save()
                show(jobs[index])
            }
        }
    }

    func dismiss(_ id: String) {
        jobs.removeAll { $0.id == id }
        liveProgress.removeValue(forKey: id)
        heads.removeValue(forKey: id)?.island?.remove()
        syncZoo()
        updateLivePollTimer()
        save()
    }

    func idle() async {
        while let task = work.first {
            await task.value
            work.removeFirst()
        }
    }

    private func run(_ id: String, _ arguments: [String]) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        if let runner = job.runner {
            work.append(Task { [weak self] in
                let reply = await Plugins.shared.turn(runner, arguments, folder: job.folder)
                let turn = (reply["turn"] as? JSON).map(FridayAgents.Turn.init(json:)) ?? FridayAgents.Turn(status: "failed", error: reply["error"] as? String ?? "The extension running this hand-off gave no answer.")
                await self?.finish(id, turn)
            })
            return
        }
        let desk = desk ?? .configured
        work.append(Task { [weak self] in
            let launched = await desk.launch(arguments)
            guard let self else { return }
            guard self.adopt(id, launched) else {
                await self.finish(id, FridayAgents.Turn(status: "failed", error: launched.error))
                return
            }
            await self.watch(id, desk)
        })
    }

    private func adopt(_ id: String, _ launched: FridayAgents.Launch) -> Bool {
        guard launched.error.isEmpty, let index = jobs.firstIndex(where: { $0.id == id }) else { return false }
        if !launched.threadID.isEmpty { jobs[index].threadID = launched.threadID }
        jobs[index].runID = launched.runID.isEmpty ? nil : launched.runID
        save()
        syncZoo()
        return true
    }

    private func follow(_ id: String, _ desk: FridayAgents) {
        Task { [weak self] in await self?.watch(id, desk) }
    }

    private func watch(_ id: String, _ desk: FridayAgents) async {
        guard let first = jobs.first(where: { $0.id == id }),
              first.stage == .working || (first.stage == .question && first.runner == nil && !first.requestID.isEmpty) else { return }
        var stage = first.stage
        let request = first.requestID
        var endedAt: ContinuousClock.Instant?
        while let job = jobs.first(where: { $0.id == id }), job.stage == stage, job.requestID == request, !job.threadID.isEmpty {
            let progress = await desk.check(job.threadID)
            guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].stage == stage, jobs[index].requestID == request else { return }
            var turn: FridayAgents.Turn?
            if stage == .question {
                if !progress.closed, !progress.run.isEmpty, progress.turn?.requestID != request {
                    turn = progress.turn
                    if turn == nil {
                        jobs[index].stage = .working
                        jobs[index].questions = []
                        save()
                        show(jobs[index])
                        stage = .working
                    }
                }
            } else if progress.closed {
                turn = progress.turn
            } else {
                if jobs[index].runID == progress.run { jobs[index].runID = nil }
                if jobs[index].runID == nil {
                    if !progress.output.isEmpty { updateLiveOutput(id: id, text: progress.output) }
                    if let next = progress.turn, next.requestID.isEmpty || next.requestID != request {
                        if next.status == "waiting" || endedAt.map({ ContinuousClock.now - $0 >= FridayAgents.doneDelay }) == true {
                            turn = next
                        } else if endedAt == nil {
                            endedAt = .now
                        }
                    } else {
                        endedAt = nil
                    }
                }
            }
            if let turn {
                await finish(id, turn)
                if jobs.first(where: { $0.id == id })?.stage == .question { follow(id, desk) }
                return
            }
            try? await Task.sleep(for: FridayAgents.checkInterval)
        }
    }

    private func finish(_ id: String, _ turn: FridayAgents.Turn) async {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        if !turn.threadID.isEmpty { jobs[index].threadID = turn.threadID }
        jobs[index].runID = nil
        jobs[index].requestID = turn.requestID
        jobs[index].approval = turn.approval
        let job = jobs[index]
        let stage: Stage
        let text: String
        if !turn.questions.isEmpty {
            stage = .question
            text = turn.questions.map(\.question).joined(separator: "\n")
        } else if turn.status == "completed" {
            stage = .result
            text = turn.reply
        } else {
            stage = .problem
            text = turn.error.isEmpty ? "The agent stopped (\(turn.status))." : turn.error
        }
        Log.write("subagents: \(job.title) -> \(stage.rawValue)")
        let plain = stage == .result ? AgentBridge.fallbackSummary(assistant: text, title: job.title) : (stage == .question ? "" : String(text.prefix(360)))
        jobs[index].stage = stage
        jobs[index].questions = turn.questions
        jobs[index].summary = plain
        jobs[index].read = nil
        save()
        show(jobs[index])
        if stage == .problem { onProblem?("The hand-off \"\(job.title)\" failed: \(plain)") }
        guard stage != .question, let summary = await summarize(job, stage: stage, text: text),
              let shown = jobs.firstIndex(where: { $0.id == id }), jobs[shown].stage == stage, jobs[shown].summary == plain else { return }
        jobs[shown].summary = summary
        save()
        show(jobs[shown])
    }

    private func summarize(_ job: Job, stage: Stage, text: String) async -> String? {
        let context = Self.context(folder: job.folder, goal: job.goal)
        let prompt = """
        Kind: \(stage.rawValue)
        The job the user handed off: \(job.goal.prefix(1500))
        The latest instruction to the agent: \(job.lastAsk.prefix(1200))
        Project notes:
        \(context)

        What the agent sent:
        \(text.prefix(6000))
        """
        if let summarizer { return await summarizer(prompt) }
        guard Config.ready else { return nil }
        do {
            let result = try await Vertex.structured(model: Config.subagentModel, instruction: Prompts.subagentSummary, prompt: prompt)
            let summary = (result["summary"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return summary.isEmpty ? nil : summary
        } catch {
            Log.write("subagents: summary failed: \(error.localizedDescription)")
            return nil
        }
    }

    static func context(folder: String, goal: String) -> String {
        let root = URL(fileURLWithPath: folder)
        let words = Set(goal.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 3 }.map(String.init))
        var candidates = ["README.md"]
        let docs = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("docs").path)) ?? []
        candidates += docs.filter { $0.hasSuffix(".md") }.sorted().prefix(200).map { "docs/\($0)" }
        let head = { (path: String, length: Int) in
            String(((try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? "").prefix(length))
        }
        let scored = candidates.compactMap { path -> (path: String, text: String, score: Int)? in
            let text = head(path, 2000)
            let haystack = (path + " " + text).lowercased()
            let score = words.filter { haystack.contains($0) }.count
            return score > 0 ? (path, text, score) : nil
        }
        let picked = scored.sorted { $0.score > $1.score }.prefix(3)
        var sections: [String] = []
        let agents = head("AGENTS.md", 3000)
        if !agents.isEmpty { sections.append("AGENTS.md:\n\(agents)") }
        sections += picked.map { "\($0.path):\n\($0.text.prefix(1500))" }
        return sections.joined(separator: "\n\n")
    }

    private func show(_ job: Job) {
        let head = heads[job.id] ?? makeHead(job.id)
        heads[job.id] = head
        head.state.phase = job.stage == .working ? .thinking : .idle
        defer {
            place(job.id)
            syncZoo()
            updateLivePollTimer()
        }
        guard job.stage != .working, job.read != true else {
            head.state.prompts = []
            return
        }
        liveProgress.removeValue(forKey: job.id)
        let line = job.stage == .question ? (job.questions.first?.question ?? job.summary) : job.summary
        head.state.prompts = [IslandPromptItem(
            id: job.id, kind: job.stage == .question ? .agentQuestion : .agentFinished, agent: Self.label(job.agent),
            sessionID: job.threadID, sessionTitle: job.title, cwd: job.folder, surface: "desktop",
            preview: String(line.prefix(140)), summary: job.summary, questions: job.questions
        )]
    }

    private func makeHead(_ id: String, outside: Bool = false) -> (state: AppState, island: IslandController?) {
        let state = AppState()
        state.fullScreenVideo = fullScreenVideo
        state.fullScreenScreenIDs = fullScreenScreenIDs
        if outside {
            let bridge = AgentBridge.shared
            state.submitPrompt = { bridge.handleSubmission($0) }
            state.dismissPrompt = { bridge.dismiss(id: $0) }
            state.markPromptInteracted = { bridge.markInteracted(id: $0) }
            state.sendChat = { [weak state] text in
                guard let item = state?.prompts.first else { return }
                bridge.handleSubmission(PromptSubmission(itemID: item.id, mode: .direct, text: text))
            }
        } else {
            state.submitPrompt = { [weak self] in self?.reply(id, answers: $0.answers, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
            state.sendChat = { [weak self] in self?.reply(id, answers: [:], text: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            state.dismissPrompt = { [weak self] _ in self?.markRead(id) }
            state.canLeavePromptUnread = true
        }
        return (state, nil)
    }

    private func place(_ id: String) {
        guard showsHeads, var head = heads[id] else { return }
        if head.state.prompts.isEmpty {
            head.island?.remove()
            head.island = nil
        } else if head.island == nil {
            let island = IslandController()
            let zooID = id.hasPrefix("session:") ? String(id.dropFirst(8)) : id
            island.installHead(state: head.state, screenID: zooController.homeScreenID, from: restoring ? nil : zooController.takeDepartureOrigin(for: zooID))
            head.island = island
        }
        heads[id] = head
    }

    private func save() {
        do {
            try JSONEncoder().encode(jobs).write(to: file, options: .atomic)
        } catch {
            Log.write("subagents: save failed: \(error.localizedDescription)")
        }
    }

    static func headsSelftest() -> Bool {
        IslandController.shared.install(state: AppState())
        let friday = IslandController.shared
        let zooState = AppState()
        zooState.runningAgents = [RunningAgentJob(id: "zoo-1", name: "Task A"), RunningAgentJob(id: "zoo-2", name: "Task B")]
        let zoo = AgentZooController.shared
        zoo.install(state: zooState)
        zoo.setPlacement(DropPlacement(edge: friday.placement.edge == .right ? .left : .right, fraction: 0.5, screenID: zoo.homeScreenID), animated: false, persist: false)
        let subagents = Subagents(file: FileManager.default.temporaryDirectory.appendingPathComponent("friday-heads-\(getpid()).json"))
        defer {
            subagents.jobs.map(\.id).forEach(subagents.dismiss)
            try? FileManager.default.removeItem(at: subagents.file)
            zoo.remove()
        }
        let zooDeadline = Date().addingTimeInterval(2)
        while zoo.currentFrame.isEmpty && Date() < zooDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let zooFrame = zoo.currentFrame
        func show(_ count: Int, clearOfZoo: Bool) -> (islands: [IslandController], frames: [CGRect], apart: Bool) {
            for title in (subagents.jobs.count + 1...count).map({ "Task \($0)" }) {
                let job = Job(title: title, agent: "omo", stage: .result, summary: "Done.", goal: title, folder: "/", lastAsk: title)
                subagents.jobs.append(job)
                subagents.show(job)
            }
            let islands = subagents.jobs.compactMap { subagents.heads[$0.id]?.island }
            var frames: [CGRect] = []
            var apart = false
            let deadline = Date().addingTimeInterval(3)
            while !apart && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                frames = islands.map(\.currentFrame) + [friday.currentFrame] + (clearOfZoo ? [zooFrame] : [])
                apart = frames.indices.allSatisfy { a in frames.indices.allSatisfy { b in a == b || !frames[a].intersects(frames[b]) } }
            }
            print("subagents-heads: friday \(friday.placement.edge) \(friday.currentFrame) zoo \(zooFrame) heads \(islands.map { "\($0.placement.edge) \($0.currentFrame)" })")
            return (islands, frames, apart)
        }
        let few = show(3, clearOfZoo: true)
        let all = show(12, clearOfZoo: false)
        return !zooFrame.isEmpty && few.apart && all.islands.count == 12 && all.apart && all.frames.allSatisfy { !$0.isEmpty }
            && all.islands.allSatisfy { $0.placement.edge != friday.placement.edge }
    }

    static func zooSelftest() async -> Bool {
        let savedPlacement = UserDefaults.standard.data(forKey: "friday.agentZoo.placement.v1")
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("friday-zoo-\(getpid())")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let transcript = scratch.appendingPathComponent("session.jsonl")
        let jsonl = """
        {"role":"user","content":"Check tests"}
        {"type":"message","message":{"role":"toolResult","toolName":"todo","content":[{"type":"text","text":"Now: Run integration checks (Verify)\\nOverall: 2/4 done, 2 open."}]}}
        {"type":"message","message":{"role":"assistant","content":[{"type":"toolCall","name":"eval","arguments":{"summary":"Running swift test on AgentZoo"}},{"type":"text","text":"12/12 checks green so far"}]}}
        """
        try? jsonl.write(to: transcript, atomically: true, encoding: .utf8)
        let evalOnlyTranscript = scratch.appendingPathComponent("eval-only.jsonl")
        let evalOnlyJsonl = """
        {"type":"message","message":{"role":"assistant","content":[{"type":"toolCall","name":"eval","arguments":{"summary":"Checking git diff and staging hunks"}}]}}
        """
        try? evalOnlyJsonl.write(to: evalOnlyTranscript, atomically: true, encoding: .utf8)
        let evalOnlyProg = AgentBridge.readLiveProgress(path: evalOnlyTranscript.path)
        guard evalOnlyProg.step == "Checking git diff and staging hunks" else {
            print("subagents-zoo: eval summary was not extracted: \(evalOnlyProg)")
            return false
        }

        let zooState = AppState()
        let zoo = AgentZooController()
        let subagents = Subagents(file: scratch.appendingPathComponent("subagents.json"))
        subagents.zooState = zooState
        subagents.zooController = zoo
        var opened = 0
        zoo.onOpen = { opened += 1 }

        defer {
            subagents.jobs.map(\.id).forEach(subagents.dismiss)
            subagents.syncWorkingSessions([])
            zoo.remove()
            if let savedPlacement {
                UserDefaults.standard.set(savedPlacement, forKey: "friday.agentZoo.placement.v1")
            } else {
                UserDefaults.standard.removeObject(forKey: "friday.agentZoo.placement.v1")
            }
            try? FileManager.default.removeItem(at: scratch)
        }

        zoo.install(state: zooState)
        zoo.setPlacement(DropPlacement(edge: .right, fraction: 0.5), animated: false, persist: true)

        let j1 = Job(title: "Fix scroll perf", agent: "omo", stage: .working, threadID: "t-101", goal: "Fix scroll", folder: "/", lastAsk: "Fix scroll")
        let j2 = Job(title: "Audit auth flow", agent: "pi", stage: .working, goal: "Audit auth", folder: "/", lastAsk: "Audit auth")
        subagents.jobs.append(contentsOf: [j1, j2])
        subagents.show(j1)
        subagents.show(j2)
        subagents.updateLiveOutput(id: j1.id, text: "Profiling ScrollView layout pass...\nFrame time dropped from 18ms to 4ms")

        let outside = AgentBridge.ConnectedSession(
            connID: 99,
            agent: "omo",
            sessionID: "ext-term-1",
            title: "Terminal QA",
            cwd: "/",
            surface: "tui",
            pid: 42,
            tty: "",
            paneID: "",
            transcriptPath: transcript.path,
            state: "working",
            latestOutput: "",
            capabilities: ["prompt", "question"]
        )
        subagents.syncWorkingSessions([outside])
        await subagents.pollLiveOutputs()
        try? await Task.sleep(for: .milliseconds(120))

        let restFrame = zoo.currentFrame
        let rawRead = AgentBridge.readLiveProgress(path: transcript.path).output
        let extJob = zooState.activeRunningAgents.first(where: { $0.id == "ext-term-1" })
        guard zooState.activeRunningAgents.count == 3, !restFrame.isEmpty,
              rawRead.contains("12/12 checks green so far"),
              zooState.activeRunningAgents.first(where: { $0.id == j1.id })?.latestOutput.contains("Frame time dropped") == true,
              zooState.activeRunningAgents.first(where: { $0.id == j1.id })?.step.contains("Frame time dropped") == true,
              extJob?.latestOutput.contains("12/12 checks green") == true,
              extJob?.totalSteps == 4, extJob?.progress == 0.5, extJob?.step == "Run integration checks" else {
            print("subagents-zoo: grouping or live progress failed: count=\(zooState.activeRunningAgents.count) frame=\(restFrame) ext=\(String(describing: extJob))")
            return false
        }

        zoo.setForcedHover(true)
        let hoverFrame = zoo.currentFrame
        let slots = zoo.slotFrames()
        let slotList = Array(slots.values)
        let splitApart = slotList.count == 3 && slotList.indices.allSatisfy { a in
            slotList.indices.allSatisfy { b in a == b || !slotList[a].intersects(slotList[b]) }
        }
        guard zoo.isExpanded, hoverFrame.height > restFrame.height, splitApart else {
            print("subagents-zoo: hover split failed: rest=\(restFrame) hover=\(hoverFrame) slots=\(slots)")
            return false
        }

        for targetID in [j1.id, j2.id, "ext-term-1"] {
            guard let slot = slots[targetID] else {
                print("subagents-zoo: missing slot for \(targetID)")
                return false
            }
            let before = opened
            zoo.clickForTest(at: CGPoint(x: slot.midX, y: slot.midY))
            guard opened == before + 1 else {
                print("subagents-zoo: clicking slot \(targetID) did not open Agent Home (opened=\(opened))")
                return false
            }
        }

        zoo.setForcedHover(false)
        zoo.setPlacement(DropPlacement(edge: .bottom, fraction: 0.45, screenID: zoo.placement.screenID), animated: false, persist: true)
        let bottomFrame = zoo.currentFrame
        guard zoo.placement.edge == .bottom, bottomFrame.width > bottomFrame.height,
              UserDefaults.standard.data(forKey: "friday.agentZoo.placement.v1") != nil else {
            print("subagents-zoo: re-docking to bottom failed: placement=\(zoo.placement) frame=\(bottomFrame)")
            return false
        }

        func settled(within seconds: Double, _ condition: () -> Bool) async -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while !condition() && Date() < deadline { try? await Task.sleep(for: .milliseconds(30)) }
            return condition()
        }

        if let idx = subagents.jobs.firstIndex(where: { $0.id == j1.id }) {
            subagents.jobs[idx].stage = .result
            subagents.jobs[idx].summary = "Scroll fixed."
            subagents.show(subagents.jobs[idx])
        }
        let detachedIsland = subagents.heads[j1.id]?.island
        let startedGlide = detachedIsland?.isTraveling == true
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            guard startedGlide, await settled(within: 3, { detachedIsland?.isTraveling == false }) else {
                print("subagents-zoo: finished agent did not glide along the edge: started=\(startedGlide) stillTraveling=\(String(describing: detachedIsland?.isTraveling))")
                return false
            }
        } else {
            try? await Task.sleep(for: .milliseconds(120))
        }
        let detachedPrompt = subagents.state(for: j1.id)?.prompts.first
        guard zooState.activeRunningAgents.count == 2,
              !zooState.activeRunningAgents.contains(where: { $0.id == j1.id }),
              detachedIsland != nil,
              detachedPrompt?.kind == .agentFinished else {
            print("subagents-zoo: detach on finish failed: remaining=\(zooState.activeRunningAgents.map(\.id)) island=\(detachedIsland != nil) prompt=\(String(describing: detachedPrompt?.kind))")
            return false
        }

        let outsideQuestion = IslandPromptItem(
            id: "req-ext-q", kind: .agentQuestion, agent: "omo",
            sessionID: "ext-term-1", sessionTitle: "Terminal QA", cwd: "/", surface: "tui",
            preview: "Pick one?", summary: "", questions: [
                PromptQuestion(id: "q1", header: "Choice", question: "Pick one?", options: [PromptOption(label: "A")])
            ]
        )
        subagents.mirror([outsideQuestion])
        guard !zooState.activeRunningAgents.contains(where: { $0.id == "ext-term-1" }) else {
            print("subagents-zoo: session with open question stayed in the zoo: \(zooState.activeRunningAgents.map(\.id))")
            return false
        }
        let qIsland = subagents.heads["session:ext-term-1"]?.island
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            guard qIsland?.isTraveling == true, await settled(within: 3, { qIsland?.isTraveling == false }) else {
                print("subagents-zoo: question head did not glide from the zoo")
                return false
            }
        }
        subagents.mirror([])
        guard zooState.activeRunningAgents.contains(where: { $0.id == "ext-term-1" }) else {
            print("subagents-zoo: session did not return to the zoo after question resolved")
            return false
        }

        // Outside session: leaves working sessions BEFORE mirror() arrives, should still glide from cached zoo origin.
        subagents.syncWorkingSessions([])
        try? await Task.sleep(for: .milliseconds(80))
        let outsideFinished = IslandPromptItem(
            id: "req-ext-fin", kind: .agentFinished, agent: "omo",
            sessionID: "ext-term-1", sessionTitle: "Terminal QA", cwd: "/", surface: "tui",
            preview: "Done.", summary: "All checks green."
        )
        subagents.mirror([outsideFinished])
        let extIsland = subagents.heads["session:ext-term-1"]?.island
        let extStartedGlide = extIsland?.isTraveling == true
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            guard extStartedGlide, await settled(within: 3, { extIsland?.isTraveling == false }) else {
                print("subagents-zoo: outside finished session did not glide from cached zoo origin: started=\(extStartedGlide)")
                return false
            }
        }
        subagents.mirror([])

        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let j3 = Job(title: "Write tests", agent: "omo", stage: .working, goal: "Tests", folder: "/", lastAsk: "Tests")
            let origin = CGPoint(x: bottomFrame.minX - 300, y: bottomFrame.midY)
            var arrivedID = ""
            zoo.arrivalObserver = { arrivedID = $0 }
            zoo.arrive(ids: [j3.id], from: origin)
            subagents.jobs.append(j3)
            subagents.show(j3)
            guard await settled(within: 3, { arrivedID == j3.id }), zoo.slotFrames()[j3.id] != nil else {
                print("subagents-zoo: new agent did not glide into the zoo: arrived=\(arrivedID) slots=\(zoo.slotFrames().keys.sorted())")
                return false
            }
        }

        let savedFollow = UserDefaults.standard.object(forKey: AgentZooLayout.followsScreenKey)
        defer {
            if let savedFollow { UserDefaults.standard.set(savedFollow, forKey: AgentZooLayout.followsScreenKey) }
            else { UserDefaults.standard.removeObject(forKey: AgentZooLayout.followsScreenKey) }
        }
        let zooCenter = CGPoint(x: zoo.currentFrame.midX, y: zoo.currentFrame.midY)
        if let home = NSScreen.screens.first(where: { $0.frame.contains(zooCenter) }),
           let other = NSScreen.screens.first(where: { $0 != home }) {
            UserDefaults.standard.set(false, forKey: AgentZooLayout.followsScreenKey)
            zoo.followPointer(to: CGPoint(x: other.frame.midX, y: other.frame.midY))
            guard !other.frame.intersects(zoo.currentFrame) else {
                print("subagents-zoo: the zoo followed the pointer with following off")
                return false
            }
            UserDefaults.standard.set(true, forKey: AgentZooLayout.followsScreenKey)
            zoo.followPointer(to: CGPoint(x: other.frame.midX, y: other.frame.midY))
            guard await settled(within: 3, { other.frame.contains(zoo.currentFrame) }), zoo.placement.edge == .bottom else {
                print("subagents-zoo: the zoo did not move to the pointer's screen: frame=\(zoo.currentFrame) other=\(other.frame)")
                return false
            }
            UserDefaults.standard.set(false, forKey: AgentZooLayout.followsScreenKey)
            guard await settled(within: 3, { home.frame.contains(zoo.currentFrame) }) else {
                print("subagents-zoo: turning following off did not bring the zoo back: frame=\(zoo.currentFrame) home=\(home.frame)")
                return false
            }
            print("subagents-zoo: followed to \(other.frame) and returned to \(home.frame)")
        } else {
            print("subagents-zoo: one screen only, skipped the follow check")
        }

        print("subagents-zoo: rest=\(restFrame.size) hover=\(hoverFrame.size) bottom=\(bottomFrame.size)")
        return true
    }

    static func liveSelftest(folder: String?) async -> Bool {
        guard let folder else {
            print("subagents-live: pass a scratch project folder")
            return false
        }
        let subagents = Subagents(file: Config.home.appendingPathComponent("subagents.json"))
        subagents.consent = { _, _ in true }
        let started = await subagents.handOff(goal: "Reply with the single word READY. Do not read or change any file.", folder: folder, agent: "")
        print("subagents-live: \(started)")
        await subagents.idle()
        guard let job = subagents.jobs.first, let card = subagents.state(for: job.id)?.prompts.first else { return false }
        print("subagents-live: thread=\(job.threadID) stage=\(job.stage.rawValue) summary=\(card.summary)")
        subagents.dismiss(job.id)
        _ = await FridayAgents.configured.cli(["project", "remove", "--force", folder])
        return job.stage == .result
    }

    static func selftest() async -> Bool {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("friday-subagents-\(getpid())")
        let project = folder.appendingPathComponent("project")
        let picked = folder.appendingPathComponent("picked")
        try? FileManager.default.createDirectory(at: project.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stub = folder.appendingPathComponent("desk.sh")
        let calls = folder.appendingPathComponent("calls.log")
        let down = folder.appendingPathComponent("down")
        let script = """
        #!/bin/zsh
        dir=${0:h}
        if [[ $1 == launch ]]; then print launch >> $dir/calls.log; rm -f $dir/down; exit 0; fi
        if [[ $1 == project && $2 == list ]]; then print -r -- '[{"id":"p1","title":"Picked","workspaceRoot":"\(picked.path)","faviconPath":null,"projectIcon":null,"monogram":{"text":"PI","color":"teal"}}]'; exit 0; fi
        if [[ $1 == project ]]; then print -r -- "$@" >> $dir/calls.log; touch $dir/added; exit 0; fi
        if [[ -e $dir/down ]]; then print -u2 "No running T3 Code server uses /tmp/home. Start T3 Code, then retry."; exit 1; fi
        print -r -- "$@" >> $dir/calls.log
        case $2 in
          list) print '[]' ;;
          providers) print '[{"providerInstanceId":"omo","defaultModel":null,"ready":true},{"providerInstanceId":"pi","defaultModel":"auto","ready":false},{"providerInstanceId":"casual","defaultModel":"default","ready":true}]' ;;
          start) [[ -e $dir/added ]] || { print -u2 "No T3 Code project matches '$3'. Pass a project id or a path inside a project."; exit 1; }
            print asked > $dir/state; print '{"threadId":"t1","runId":"r1"}' ;;
          answer) print answering > $dir/state; print '{"threadId":"t1","requestId":"req-1","runId":null}' ;;
          send) print failed > $dir/state; print '{"runId":"r3","delivery":"sent"}' ;;
          show) state=$(<$dir/state); [[ $state == answering ]] && print answered > $dir/state
            case $state in
              asked|answering) print '{"thread":{"threadId":"t1","status":"waiting","latestRunId":"r1","pendingRequestCount":1},"messages":[],"error":null,"pendingRequests":[{"requestId":"req-1","kind":"user_input","questions":[{"id":"q1","header":"Fix","question":"Which fix?","multiSelect":false,"options":[{"label":"Visible only","description":"a"},{"label":"Cache","description":"b"}]}]}]}' ;;
              answered) print '{"thread":{"threadId":"t1","status":"completed","latestRunId":"r2","pendingRequestCount":0},"messages":[{"role":"user","runId":"r2","text":"Cache"},{"role":"assistant","runId":"r2","text":"Fixed the scroll. Tests pass."}],"error":null,"pendingRequests":[]}' ;;
              running) print '{"thread":{"threadId":"t1","status":"running","latestRunId":"r2","pendingRequestCount":0},"messages":[],"error":null,"pendingRequests":[]}' ;;
              unread) print '{"thread":{"threadId":"t1","status":"completed","latestRunId":"r2","pendingRequestCount":0,"unread":true,"archived":false},"messages":[],"error":null,"pendingRequests":[]}' ;;
              failed) print '{"thread":{"threadId":"t1","status":"failed","latestRunId":"r3","pendingRequestCount":0},"messages":[],"error":"Provider is signed out.","pendingRequests":[]}' ;;
            esac ;;
        esac
        """
        do {
            try script.write(to: stub, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
            try "Use bun.".write(to: project.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
            try "How chat scroll works.".write(to: project.appendingPathComponent("docs/scroll.md"), atomically: true, encoding: .utf8)
            try "Billing.".write(to: project.appendingPathComponent("docs/billing.md"), atomically: true, encoding: .utf8)
        } catch {
            print("subagents: fixture failed: \(error)")
            return false
        }
        let log = { (try? String(contentsOf: calls, encoding: .utf8)) ?? "" }
        let subagents = Subagents(file: folder.appendingPathComponent("subagents.json"))
        subagents.showsHeads = false
        subagents.desk = FridayAgents(command: [stub.path], launch: [stub.path, "launch"])
        var shownBeforeSummary: [Bool] = []
        subagents.summarizer = { prompt in
            shownBeforeSummary.append(subagents.jobs.contains { subagents.state(for: $0.id)?.prompts.isEmpty == false })
            return "S: " + (prompt.components(separatedBy: "What the agent sent:\n").last ?? "")
        }
        var spoken: [String] = []
        subagents.onProblem = { spoken.append($0) }
        subagents.start()
        var allowed = true
        subagents.consent = { _, _ in allowed }
        let goal = "Fix the slow chat scroll"

        let casual = await subagents.handOff(goal: goal, folder: project.path, agent: "kiro", casual: true)
        await subagents.idle()
        guard casual["started"] as? Bool == true, log().contains("--provider casual --model default"), log().contains(goal),
              let casualJob = subagents.jobs.first, subagents.jobs.count == 1, casualJob.agent == "casual", !casualJob.threadID.isEmpty else {
            print("subagents: casual hand-off did not start a Casual thread: \(casual) | \(log()) | \(subagents.jobs)")
            return false
        }
        subagents.dismiss(casualJob.id)
        try? "".write(to: calls, atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("added"))
        shownBeforeSummary.removeAll()
        let outside = IslandPromptItem(id: "req-9", kind: .agentQuestion, agent: "omo", sessionID: "terminal-1", sessionTitle: "Terminal", cwd: "/tmp", surface: "tui", preview: "Which branch?", summary: "", questions: [])
        subagents.mirror([outside])
        let outsideShown = subagents.state(for: "session:terminal-1")?.prompts.map(\.id) == ["req-9"]
        subagents.mirror([])
        guard outsideShown, subagents.state(for: "session:terminal-1") == nil else {
            print("subagents: an outside session did not get its own head")
            return false
        }
        let unknown = await subagents.handOff(goal: goal, folder: project.path, agent: "nope")
        guard (unknown["error"] as? String ?? "").contains("casual, omo, pi"), !log().contains("start") else {
            print("subagents: unknown agent not refused with the list: \(unknown)")
            return false
        }
        let missing = await subagents.handOff(goal: goal, folder: folder.appendingPathComponent("none").path, agent: "")
        guard missing["error"] != nil else {
            print("subagents: missing folder accepted")
            return false
        }

        FileManager.default.createFile(atPath: down.path, contents: nil)
        try? "".write(to: calls, atomically: true, encoding: .utf8)
        let started = await subagents.handOff(goal: goal, folder: project.path, agent: "")
        guard subagents.jobs.first?.threadID == "t1", subagents.jobs.first?.stage == .working, !log().contains("--wait") else {
            print("subagents: the thread id was not kept as soon as the thread started: \(subagents.jobs) | \(log())")
            return false
        }
        await subagents.idle()
        let afterStart = log()
        guard started["started"] as? Bool == true,
              afterStart.components(separatedBy: "launch\n").count == 2,
              afterStart.contains("thread start \(project.path)"), afterStart.contains("project add \(project.path)\n"), afterStart.contains("thread start \(project.path) \(goal) --title"), afterStart.contains("--provider omo --model default"), afterStart.contains("thread show t1"),
              subagents.jobs.count == 1, let id = subagents.jobs.first?.id, let head = subagents.state(for: id),
              let asked = head.prompts.first, head.prompts.count == 1, asked.kind == .agentQuestion, head.phase == .idle,
              asked.questions.first?.options.map(\.label) == ["Visible only", "Cache"], asked.summary.isEmpty,
              asked.sourceLabel == "Complex · \(goal) · \(project.lastPathComponent)" else {
            print("subagents: start or question card wrong: \(started) | \(afterStart) | \(subagents.jobs)")
            return false
        }

        let tasks = (await subagents.serve(["op": "tasks"]))["tasks"] as? [JSON] ?? []
        let early = await subagents.serve(["op": "reply", "id": id, "text": "Go on"])
        guard tasks.count == 1, tasks[0]["stage"] as? String == "question",
              ((tasks[0]["questions"] as? [JSON])?.first?["options"] as? [String]) == ["Visible only", "Cache"], early["error"] != nil else {
            print("subagents: the extension's task list or early reply is wrong: \(tasks) | \(early)")
            return false
        }

        head.submitPrompt(PromptSubmission(itemID: asked.id, mode: .direct, answers: ["q1": PromptAnswer(selected: ["Cache"])]))
        guard head.phase == .thinking, head.prompts.isEmpty else {
            print("subagents: the head does not look busy while the agent works")
            return false
        }
        await subagents.idle()
        guard log().contains("thread answer t1 --request req-1 --answers {\"q1\":\"Cache\"}"),
              head.prompts.first?.kind == .agentFinished, head.prompts.first?.summary == "S: Fixed the scroll. Tests pass.",
              head.prompts.first?.questions.isEmpty == true else {
            print("subagents: answer or result card wrong: \(log()) | \(head.prompts)")
            return false
        }

        let thread = (await subagents.serve(["op": "read", "id": id]))["messages"] as? [JSON] ?? []
        guard thread.contains(where: { ($0["text"] as? String ?? "").contains("Fixed the scroll") }) else {
            print("subagents: the extension could not read the thread: \(thread)")
            return false
        }

        let sent = await subagents.serve(["op": "reply", "id": id, "text": "Now check the iPhone"])
        await subagents.idle()
        guard sent["sent"] as? Bool == true else {
            print("subagents: the extension's reply was refused: \(sent)")
            return false
        }
        guard log().contains("thread send t1 Now check the iPhone"), subagents.jobs.first?.stage == .problem,
              head.prompts.first?.summary == "S: Provider is signed out.",
              spoken.count == 1, spoken.first?.contains("failed: Provider is signed out.") == true else {
            print("subagents: follow-up or problem card wrong: \(log()) | \(head.prompts) | spoken: \(spoken)")
            return false
        }

        let reloaded = Subagents(file: folder.appendingPathComponent("subagents.json"))
        reloaded.showsHeads = false
        reloaded.start()
        guard reloaded.jobs.map(\.id) == [id], reloaded.state(for: id)?.prompts.first?.summary == "S: Provider is signed out." else {
            print("subagents: tasks did not survive a restart")
            return false
        }
        try? "answered".write(to: folder.appendingPathComponent("state"), atomically: true, encoding: .utf8)
        let running = [
            Job(title: "Running", agent: "Friday Agents", threadID: "t1", runID: "r1", goal: goal, folder: project.path, lastAsk: goal),
            Job(title: "Not started", agent: "Friday Agents", goal: goal, folder: project.path, lastAsk: goal),
        ]
        let runningFile = folder.appendingPathComponent("running.json")
        try? JSONEncoder().encode(running).write(to: runningFile)
        let reattached = Subagents(file: runningFile)
        reattached.showsHeads = false
        reattached.desk = subagents.desk
        reattached.summarizer = { "S: " + ($0.components(separatedBy: "What the agent sent:\n").last ?? "") }
        reattached.start()
        await reattached.idle()
        guard reattached.jobs.map(\.stage) == [.result, .problem], reattached.jobs.first?.summary == "S: Fixed the scroll. Tests pass." else {
            print("subagents: a running task was not picked up again after a restart: \(reattached.jobs)")
            return false
        }
        let finished = reattached.jobs[0].id
        reattached.state(for: finished)?.dismissPrompt(finished)
        await reattached.idle()
        guard reattached.jobs.first?.read == true, reattached.state(for: finished)?.prompts.isEmpty == true, log().contains("thread read t1") else {
            print("subagents: closing a result card did not mark its thread read: \(reattached.jobs) | \(log())")
            return false
        }
        try? "unread".write(to: folder.appendingPathComponent("state"), atomically: true, encoding: .utf8)
        await reattached.syncReads()
        guard reattached.jobs.first?.read == false, reattached.state(for: finished)?.prompts.isEmpty == false else {
            print("subagents: a thread marked unread in Friday Agents Chat did not bring the card back: \(reattached.jobs)")
            return false
        }
        try? "running".write(to: folder.appendingPathComponent("state"), atomically: true, encoding: .utf8)
        let askedFile = folder.appendingPathComponent("asked.json")
        try? JSONEncoder().encode([
            Job(title: "Asked", agent: "Friday Agents", stage: .question, threadID: "t1", requestID: "req-1", goal: goal, folder: project.path, lastAsk: goal),
        ]).write(to: askedFile)
        let followed = Subagents(file: askedFile)
        followed.showsHeads = false
        followed.desk = subagents.desk
        followed.summarizer = { "S: " + ($0.components(separatedBy: "What the agent sent:\n").last ?? "") }
        followed.start()
        func settles(_ condition: () -> Bool) async -> Bool {
            for _ in 0..<40 {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(250))
            }
            return condition()
        }
        guard await settles({ followed.jobs.first?.stage == .working }) else {
            print("subagents: a question answered in Friday Agents Chat did not turn the head back to working: \(followed.jobs)")
            return false
        }
        try? "answered".write(to: folder.appendingPathComponent("state"), atomically: true, encoding: .utf8)
        guard await settles({ followed.jobs.first?.summary == "S: Fixed the scroll. Tests pass." }), followed.jobs.first?.stage == .result else {
            print("subagents: the result after an answer in Friday Agents Chat did not reach the head: \(followed.jobs)")
            return false
        }
        head.dismissPrompt(asked.id)
        guard subagents.jobs.isEmpty, subagents.state(for: id) == nil else {
            print("subagents: dismiss left the task")
            return false
        }

        let unset = await subagents.handOff(goal: goal, folder: project.path, agent: "omo")
        let named = await subagents.handOff(goal: goal, folder: project.path, agent: "pi")
        await subagents.idle()
        guard shownBeforeSummary.count == 2, !shownBeforeSummary.contains(false) else {
            print("subagents: a card waited for its summary: \(shownBeforeSummary)")
            return false
        }
        guard unset["error"] != nil, named["started"] as? Bool == true, subagents.jobs.map(\.agent) == ["pi"],
              log().contains("--provider pi --model auto") else {
            print("subagents: a named agent did not run on its own default model: \(unset) | \(named) | \(log())")
            return false
        }

        _ = await subagents.handOff(goal: goal, folder: project.path, agent: "pi")
        if let first = subagents.jobs.first { subagents.dismiss(first.id) }
        _ = await subagents.handOff(goal: goal, folder: project.path, agent: "pi")
        await subagents.idle()
        guard subagents.jobs.count == 2 else {
            print("subagents: expected two jobs after dismissing one, got \(subagents.jobs.count)")
            return false
        }

        let automatic = Config.relayAutomatic
        defer { Config.relayAutomatic = automatic }
        Config.relayAutomatic = false
        allowed = false
        try? "".write(to: calls, atomically: true, encoding: .utf8)
        let listed = try? await subagents.projects().get()
        guard listed == [DropProject(title: "Picked", path: picked.path, letters: "PI", color: "teal")] else {
            print("subagents: project list not read: \(listed)")
            return false
        }
        let working = subagents.desk
        subagents.desk = FridayAgents(command: ["/bin/sh", "-c", "echo 'Unknown subcommand \"list\" for \"t3 project\"' >&2; exit 1", "t3"], launch: ["/usr/bin/true"])
        let broken = await subagents.projects()
        subagents.desk = working
        guard case .failure(let error) = broken, error.message.contains("Unknown subcommand") else {
            print("subagents: a failing project list was not reported: \(broken)")
            return false
        }
        let dropState = AppState()
        let savedProject = dropState.dropProjectPath
        defer { dropState.dropProjectPath = savedProject }
        var dropSent: [String] = []
        dropState.sendChat = { dropSent.append($0) }
        dropState.dropProjectPath = nil
        dropState.dropChatKind = .casual
        dropState.sendFromDrop("Needs a project")
        let heldForProject = dropSent.isEmpty && dropState.projectPickerOpen
        dropState.pickProject(picked.path)
        guard heldForProject, dropSent == ["Needs a project"], !dropState.projectPickerOpen, dropState.dropProjectPath == picked.path else {
            print("subagents: a Casual message without a project was not held until one was picked: \(dropSent)")
            return false
        }
        subagents.direct("From the phone", casual: true, folder: picked.path, fromPhone: true)
        await subagents.idle()
        let declinedPhone = log()
        subagents.direct("Typed with Casual picked", casual: true, folder: picked.path)
        await subagents.idle()
        let casualCall = log()
        subagents.direct("Typed with Complex picked", casual: false, folder: project.path)
        await subagents.idle()
        allowed = true
        let complexCall = String(log().dropFirst(casualCall.count))
        guard !declinedPhone.contains("thread start"), subagents.jobs.count == 4,
              casualCall.contains("thread start \(picked.path) "), casualCall.contains("Typed with Casual picked"), casualCall.contains("--provider casual --model default"),
              complexCall.contains("thread start \(project.path) "),
              complexCall.contains("Typed with Complex picked"), complexCall.contains("--provider omo --model default") else {
            print("subagents: a direct message went wrong: \(declinedPhone) | \(casualCall) | \(complexCall)")
            return false
        }
        subagents.jobs.suffix(2).forEach { subagents.dismiss($0.id) }

        subagents.projectsRoot = folder.appendingPathComponent("projects").path
        let garden = folder.appendingPathComponent("projects/garden").path
        try? "".write(to: calls, atomically: true, encoding: .utf8)
        let startedNew = await subagents.handOff(goal: goal, folder: "", agent: "", casual: true, newProject: "garden")
        await subagents.idle()
        let clash = await subagents.handOff(goal: goal, folder: "", agent: "", casual: true, newProject: "garden")
        let noFolder = await subagents.handOff(goal: goal, folder: "", agent: "", casual: true)
        guard startedNew["started"] as? Bool == true, FileManager.default.fileExists(atPath: garden + "/.git"),
              log().contains("project add \(garden)\n"), log().contains("thread start \(garden) "), log().contains("--provider casual --model default"),
              clash["error"] != nil, (noFolder["error"] as? String ?? "").contains("Ask the user which project") else {
            print("subagents: new project hand-off wrong: \(startedNew) | \(clash) | \(noFolder) | \(log())")
            return false
        }
        if let job = subagents.jobs.last { subagents.dismiss(job.id) }

        let cardState = AppState()
        let bridge = AgentBridge()
        let socket = "/tmp/friday-sa-\(getpid()).sock"
        let idle = IdleMonitor.shared.inputIdleProvider
        IdleMonitor.shared.inputIdleProvider = { 0 }
        IdleMonitor.shared.setLockedForTest(false)
        bridge.start(state: cardState, customSocketPath: socket)
        defer {
            bridge.stop()
            unlink(socket)
            IdleMonitor.shared.inputIdleProvider = idle
        }
        let ask = Subagents.consent(through: bridge)
        for (label, expected) in [("Start", true), ("Not now", false)] {
            let answer = Task { await ask(goal, "A second Friday watches it and comes to you.") }
            let card = await withTaskGroup(of: IslandPromptItem?.self) { group in
                group.addTask { @MainActor in
                    for await prompts in cardState.$prompts.values {
                        if let card = prompts.first(where: { $0.kind == .fridayQuestion }) { return card }
                    }
                    return nil
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(5))
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
            guard let card, card.questions.first?.options.map(\.label) == ["Start", "Not now"] else {
                print("subagents: the start card did not show")
                return false
            }
            bridge.handleSubmission(PromptSubmission(itemID: card.id, mode: .direct, answers: ["start": PromptAnswer(selected: [label])]))
            guard await answer.value == expected else {
                print("subagents: the start card's answer \(label) was read wrong")
                return false
            }
        }
        return true
    }
}
