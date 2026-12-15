import CoreGraphics
import Darwin
import Foundation
import FridayChat
import FridayUI

final class AgentBridgeSocket: @unchecked Sendable {
    private let queue = DispatchQueue(label: "friday.agent-bridge")
    private let path: String
    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var clients: [Int32: DispatchSourceRead] = [:]
    private var buffers: [Int32: Data] = [:]
    private let maxLineBytes = 256 * 1024

    var onMessage: ((Int32, JSON) -> Void)?
    var onDisconnect: ((Int32) -> Void)?

    init(path: String) {
        self.path = path
    }

    func start() throws {
        var result: Error?
        queue.sync {
            do { try startOnQueue() } catch { result = error }
        }
        if let result { throw result }
    }

    func stop() {
        queue.sync {
            acceptSource?.cancel()
            acceptSource = nil
            for (_, source) in clients { source.cancel() }
            clients.removeAll()
            buffers.removeAll()
            if serverFD >= 0 {
                Darwin.close(serverFD)
                serverFD = -1
            }
            unlink(path)
        }
    }

    func send(fd: Int32, payload: JSON) {
        var data = encodeJSON(payload)
        data.append(0x0A)
        queue.async { [weak self] in
            guard let self, self.clients[fd] != nil else { return }
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var written = 0
                while written < data.count {
                    let n = Darwin.write(fd, base.advanced(by: written), data.count - written)
                    if n <= 0 {
                        if errno == EINTR { continue }
                        self.dropClient(fd)
                        return
                    }
                    written += n
                }
            }
        }
    }

    private func startOnQueue() throws {
        if serverFD >= 0 { return }
        unlink(path)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw FridayError("agent bridge: socket() failed (\(errno))") }

        guard var addr = Self.address(path) else {
            Darwin.close(fd)
            throw FridayError("agent bridge: socket path too long")
        }

        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let err = errno
            Darwin.close(fd)
            throw FridayError("agent bridge: bind(\(path)) failed (\(err))")
        }
        chmod(path, 0o600)
        guard Darwin.listen(fd, 32) == 0 else {
            let err = errno
            Darwin.close(fd)
            unlink(path)
            throw FridayError("agent bridge: listen() failed (\(err))")
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        serverFD = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptClients() }
        source.setCancelHandler { [weak self] in
            guard let self else { return }
            if self.serverFD >= 0 {
                Darwin.close(self.serverFD)
                self.serverFD = -1
            }
        }
        acceptSource = source
        source.resume()
    }

    fileprivate static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            dest.copyBytes(from: pathBytes)
            dest[pathBytes.count] = 0
        }
        return addr
    }

    static func relay(path: String) -> Never {
        let hello = FileHandle.standardInput.readDataToEndOfFile()
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, var addr = address(path) else { exit(1) }
        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { exit(1) }
        let sent = hello.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, hello.count) }
        guard sent == hello.count else { exit(1) }
        let parent = getppid()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        var poller = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while getppid() == parent {
            guard poll(&poller, 1, 1000) >= 0 || errno == EINTR else { exit(1) }
            guard poller.revents != 0 else { continue }
            let n = Darwin.read(fd, &buffer, buffer.count)
            guard n > 0 else { exit(0) }
            FileHandle.standardOutput.write(Data(buffer[0..<n]))
        }
        exit(0)
    }

    private func acceptClients() {
        while serverFD >= 0 {
            let clientFD = Darwin.accept(serverFD, nil, nil)
            if clientFD < 0 { break }
            var one: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(clientFD, F_SETFL, fcntl(clientFD, F_GETFL) | O_NONBLOCK)
            buffers[clientFD] = Data()
            let reader = DispatchSource.makeReadSource(fileDescriptor: clientFD, queue: queue)
            reader.setEventHandler { [weak self] in self?.readClient(clientFD) }
            reader.setCancelHandler { Darwin.close(clientFD) }
            clients[clientFD] = reader
            reader.resume()
        }
    }

    private func readClient(_ fd: Int32) {
        var temp = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = Darwin.read(fd, &temp, temp.count)
            if n > 0 {
                buffers[fd, default: Data()].append(contentsOf: temp[0..<n])
                drainLines(fd)
            } else if n == 0 {
                dropClient(fd)
                return
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                if errno == EINTR { continue }
                dropClient(fd)
                return
            }
        }
    }

    private func drainLines(_ fd: Int32) {
        guard var buf = buffers[fd] else { return }
        while let newline = buf.firstIndex(of: 0x0A) {
            let lineData = buf.subdata(in: buf.startIndex..<newline)
            buf.removeSubrange(buf.startIndex...newline)
            if lineData.isEmpty || lineData.count > maxLineBytes { continue }
            if let json = decodeJSON(lineData) {
                onMessage?(fd, json)
            }
        }
        if buf.count > maxLineBytes { buf.removeAll() }
        buffers[fd] = buf
    }

    private func dropClient(_ fd: Int32) {
        buffers.removeValue(forKey: fd)
        if let source = clients.removeValue(forKey: fd) {
            source.cancel()
        }
        onDisconnect?(fd)
    }
}

@MainActor
final class AgentBridge: ObservableObject {
    static let shared = AgentBridge()

    struct LiveProgress: Equatable, Sendable {
        var output: String = ""
        var step: String = ""
        var stepIndex: Int = 0
        var totalSteps: Int = 0
        var progress: Double?

        mutating func apply(done: Int, total: Int, now: String) {
            stepIndex = min(done, max(0, total - 1))
            totalSteps = total
            progress = Double(done) / Double(total)
            if !now.isEmpty && !now.lowercased().hasPrefix("none") { step = now }
        }
    }

    struct ConnectedSession: Identifiable, Equatable {
        let connID: Int32
        let agent: String
        let sessionID: String
        var title: String
        var cwd: String
        let surface: String
        let pid: Int
        let tty: String
        let paneID: String
        var transcriptPath: String
        var state: String
        var latestOutput: String = ""
        var step: String = ""
        var stepIndex: Int = 0
        var totalSteps: Int = 0
        var progress: Double?
        let capabilities: [String]
        var threadID = ""
        var id: String { sessionID }
    }

    @Published private(set) var sessions: [ConnectedSession] = []

    var phoneDispatcher: ((IslandPromptItem) async -> Void)?
    var mirror: (([IslandPromptItem]) -> Void)?
    var summarizer: ((_ sessionPrompt: String, _ lastUser: String, _ assistant: String) async -> String?)?

    private var socket: AgentBridgeSocket?
    private weak var appState: AppState?
    private var connToSession: [Int32: String] = [:]
    private var greetedConns: Set<Int32> = []
    private var pendingByID: [String: IslandPromptItem] = [:]
    private var itemToConn: [String: Int32] = [:]
    private var interactedIDs: Set<String> = []
    private var awayWatch: Task<Void, Never>?
    private var phoneDispatchedIDs: Set<String> = []
    private var fridayQuestionContinuations: [String: CheckedContinuation<JSON, Never>] = [:]
    private var lastContextBySession: [String: (user: String, assistant: String)] = [:]
    private var heldFinishes: [String: (payloads: [JSON], task: Task<Void, Never>)] = [:]

    nonisolated static var socketPath: String {
        let preferred = Config.home.appendingPathComponent("agent-bridge.sock").path
        if preferred.utf8.count < 100 { return preferred }
        return "/tmp/friday-bridge-\(getuid()).sock"
    }

    var hasPhonePendingEvents: Bool {
        !phoneDispatchedIDs.isEmpty
    }

    func start(state: AppState, customSocketPath: String? = nil) {
        self.appState = state
        IdleMonitor.shared.start()
        state.submitPrompt = { [weak self] submission in
            self?.handleSubmission(submission)
        }
        state.dismissPrompt = { [weak self] id in
            self?.dismiss(id: id)
        }
        state.markPromptInteracted = { [weak self] id in
            self?.markInteracted(id: id)
        }

        if let customSocketPath { open(customSocketPath) }
    }

    func listen(_ on: Bool) {
        guard on != (socket != nil) else { return }
        if on { open(Self.socketPath) } else { stop() }
    }

    private func open(_ path: String) {
        let server = AgentBridgeSocket(path: path)
        server.onMessage = { [weak self] fd, payload in
            Task { @MainActor in self?.handleMessage(fd: fd, payload: payload) }
        }
        server.onDisconnect = { [weak self] fd in
            Task { @MainActor in self?.handleDisconnect(fd: fd) }
        }
        do {
            try server.start()
            socket = server
            Log.write("agent bridge: listening on \(path)")
        } catch {
            Log.write("agent bridge: failed to start: \(error.localizedDescription)")
        }
    }

    func stop() {
        socket?.stop()
        socket = nil
        awayWatch?.cancel()
        awayWatch = nil
        for (id, cont) in fridayQuestionContinuations {
            cont.resume(returning: ["status": "cancelled", "message": "Friday stopped"])
            pendingByID.removeValue(forKey: id)
        }
        fridayQuestionContinuations.removeAll()
        heldFinishes.values.forEach { $0.task.cancel() }
        heldFinishes.removeAll()
        sessions.removeAll()
        connToSession.removeAll()
        itemToConn.removeAll()
        phoneDispatchedIDs.removeAll()
        interactedIDs.removeAll()
        syncPrompts()
    }

    func markInteracted(id: String) {
        interactedIDs.insert(id)
    }

    @discardableResult
    private func forget(_ id: String, connection: Bool = true) -> IslandPromptItem? {
        interactedIDs.remove(id)
        if connection { itemToConn.removeValue(forKey: id) }
        if phoneDispatchedIDs.remove(id) != nil { clearRemoteEvent(id) }
        return pendingByID.removeValue(forKey: id)
    }

    func dismiss(id: String) {
        let item = forget(id)
        syncPrompts()
        if item?.kind == .agentFinished, let threadID = sessions.first(where: { $0.sessionID == item?.sessionID })?.threadID, !threadID.isEmpty {
            Task { _ = await (Subagents.shared.desk ?? .configured).thread(["read", threadID], timeout: 15) }
        }
        if let cont = fridayQuestionContinuations.removeValue(forKey: id) {
            cont.resume(returning: ["status": "cancelled", "answers": [:]])
        } else if item?.kind == .fridayQuestion, Chat.shared.engine.pendingQuestion?.id == id {
            Chat.shared.engine.cancelQuestion()
        }
    }

    private func clearSessionPrompts(sessionID: String, onlyFinished: Bool = false) {
        let matchingIDs = pendingByID.values
            .filter { $0.sessionID == sessionID && (!onlyFinished || $0.kind == .agentFinished) }
            .map(\.id)
        guard !matchingIDs.isEmpty else { return }
        matchingIDs.forEach { forget($0) }
        syncPrompts()
    }

    private static func questionCard(_ id: String, _ questions: [PromptQuestion]) -> IslandPromptItem {
        IslandPromptItem(id: id, kind: .fridayQuestion, agent: "Friday", preview: questions[0].question,
                         summary: questions.count > 1 ? "\(questions.count) questions" : "", questions: questions)
    }

    private func sendPrompt(_ fd: Int32, _ text: String, mode: String = "follow_up") {
        socket?.send(fd: fd, payload: ["type": "send_prompt", "request_id": UUID().uuidString.lowercased(), "text": text, "mode": mode])
    }

    private func sendAnswer(_ fd: Int32, _ id: String, _ answers: [String: PromptAnswer], comment: String) {
        socket?.send(fd: fd, payload: ["type": "answer_question", "request_id": id, "answers": encodePromptAnswers(answers), "comment": comment, "cancelled": false])
    }

    func mirrorChatQuestion(_ pending: PendingChatQuestion) {
        let questions = pending.questions.map { q in
            PromptQuestion(
                id: q.id,
                header: q.header,
                question: q.question,
                options: q.options.map { PromptOption(label: $0.label, description: $0.description) },
                multiSelect: q.multiSelect
            )
        }
        guard !questions.isEmpty else { return }
        enqueuePrompt(Self.questionCard(pending.id, questions), connID: nil)
    }

    func clearChatQuestion(id: String) {
        guard pendingByID[id]?.kind == .fridayQuestion, fridayQuestionContinuations[id] == nil else { return }
        forget(id)
        syncPrompts()
    }

    func askQuestion(questions: [PromptQuestion], id: String = "friday-q-\(UUID().uuidString.lowercased())", open: Bool = false) async -> JSON {
        guard !questions.isEmpty else { return ["error": "Provide at least one question."] }
        return await withCheckedContinuation { continuation in
            fridayQuestionContinuations[id] = continuation
            enqueuePrompt(Self.questionCard(id, questions), connID: nil)
            if open { IslandController.shared.openAgentPrompt(itemID: id) }
        }
    }

    func handleSubmission(_ submission: PromptSubmission) {
        let id = submission.itemID
        let conn = itemToConn[id]
        guard let item = forget(id, connection: false) else { return }
        syncPrompts()
        if item.kind == .fridayQuestion || submission.mode != .askFriday { itemToConn.removeValue(forKey: id) }

        if item.kind == .fridayQuestion {
            if let cont = fridayQuestionContinuations.removeValue(forKey: id) {
                cont.resume(returning: ["status": "answered", "answers": encodePromptAnswers(submission.answers), "text": submission.text])
            } else if Chat.shared.engine.pendingQuestion?.id == id {
                let mapped = submission.answers.mapValues { ChatQuestionAnswer(selected: $0.selected, text: $0.text) }
                Chat.shared.engine.submitQuestionAnswer(mapped, text: submission.text)
            }
            return
        }

        if submission.mode == .askFriday {
            openAskFridayChat(for: item, submission: submission)
            return
        }

        switch item.kind {
        case .agentQuestion:
            if let conn { sendAnswer(conn, id, submission.answers, comment: submission.text) }
        case .agentFinished:
            let trimmed = submission.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, let conn { sendPrompt(conn, trimmed) }
        case .fridayQuestion:
            break
        }
    }

    func handleRemoteReply(eventID: String, mode: String, answers: [String: PromptAnswer], text: String, sessionID: String?) {
        Log.write("agent bridge: remote reply for \(eventID) mode=\(mode)")
        if pendingByID[eventID] != nil {
            let replyMode: PromptReplyMode = mode == "ask_friday" ? .askFriday : .direct
            handleSubmission(PromptSubmission(itemID: eventID, mode: replyMode, answers: answers, text: text))
            return
        }
        let targetSession = sessionID.flatMap { sid in sessions.first { $0.sessionID == sid } }
            ?? sessions.first { $0.sessionID == eventID }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let targetSession, !trimmed.isEmpty { sendPrompt(targetSession.connID, trimmed) }
    }

    private func handleMessage(fd connection: Int32, payload: JSON) {
        guard let type = payload["type"] as? String else { return }
        if type == "hello" { greetedConns.insert(connection) }
        let fd = greetedConns.contains(connection) ? connection
            : (payload["session_id"] as? String).flatMap { id in sessions.first { $0.sessionID == id }?.connID } ?? connection
        switch type {
        case "hello":
            handleHello(fd: fd, payload: payload)
        case "session_update":
            if !holdsFinish(fd: fd, payload: payload) { handleSessionUpdate(fd: fd, payload: payload) }
        case "turn_finished":
            if !holdsFinish(fd: fd, payload: payload) { handleTurnFinished(fd: fd, payload: payload) }
        case "question_opened":
            handleQuestionOpened(fd: fd, payload: payload)
        case "question_resolved":
            handleQuestionResolved(payload: payload)
        case "thread_read":
            handleThreadRead(payload: payload)
        case "memory_recall":
            let query = payload["query"] as? String ?? ""
            let project = (payload["project"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            socket?.send(fd: connection, payload: ["type": "memory_recall_result", "id": payload["id"] as? String ?? "",
                                                   "text": Memory.shared.agentRecall(query: query, project: project, first: payload["first"] as? Bool ?? false)])
        case "prompt_ack":
            if (payload["ok"] as? Bool) == false {
                Log.write("agent bridge: prompt failed: \(payload["error"] as? String ?? "unknown")")
            }
        default:
            break
        }
    }

    private func handleHello(fd: Int32, payload: JSON) {
        let interactive = payload["interactive"] as? Bool ?? false
        let surface = (payload["surface"] as? String ?? "").lowercased()
        let allowedSurfaces: Set<String> = ["tui", "desktop", "ide", "custom"]
        guard interactive, allowedSurfaces.contains(surface), Config.agentBridgeEnabled else {
            socket?.send(fd: fd, payload: ["type": "hello_ack", "version": 1, "accepted": false, "reason": "non_interactive"])
            return
        }

        let agent = (payload["agent"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sessionID = (payload["session_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let agent, !agent.isEmpty, let sessionID, !sessionID.isEmpty else {
            socket?.send(fd: fd, payload: ["type": "hello_ack", "version": 1, "accepted": false, "reason": "missing_identity"])
            return
        }
        let threadID = payload["thread_id"] as? String ?? ""
        guard threadID.isEmpty || !Subagents.shared.jobs.contains(where: { $0.threadID == threadID }) else {
            socket?.send(fd: fd, payload: ["type": "hello_ack", "version": 1, "accepted": false, "reason": "friday_handoff"])
            return
        }

        let session = ConnectedSession(
            connID: fd,
            agent: threadID.isEmpty ? agent : Subagents.label(agent),
            sessionID: sessionID,
            title: payload["title"] as? String ?? "",
            cwd: payload["cwd"] as? String ?? "",
            surface: surface,
            pid: payload["pid"] as? Int ?? 0,
            tty: payload["tty"] as? String ?? "",
            paneID: payload["pane_id"] as? String ?? "",
            transcriptPath: payload["transcript_path"] as? String ?? "",
            state: "idle",
            capabilities: payload["capabilities"] as? [String] ?? ["prompt", "question"],
            threadID: threadID
        )
        let staleFDs = connToSession.filter { $0.value == sessionID && $0.key != fd }.map(\.key)
        for oldFD in staleFDs {
            connToSession.removeValue(forKey: oldFD)
        }
        connToSession[fd] = sessionID
        sessions.removeAll { $0.sessionID == sessionID || $0.connID == fd }
        sessions.append(session)
        socket?.send(fd: fd, payload: ["type": "hello_ack", "version": 1, "accepted": true])
        Log.write("agent bridge: connected \(agent) (\(surface)) session=\(sessionID)")
    }

    private func handleSessionUpdate(fd: Int32, payload: JSON) {
        guard let sessionID = connToSession[fd],
              let idx = sessions.firstIndex(where: { $0.sessionID == sessionID && $0.connID == fd }) else { return }
        if let title = payload["title"] as? String { sessions[idx].title = title }
        if let cwd = payload["cwd"] as? String { sessions[idx].cwd = cwd }
        if let state = payload["state"] as? String {
            sessions[idx].state = state
            if state == "working" {
                clearSessionPrompts(sessionID: sessionID)
            }
        }
        if let path = payload["transcript_path"] as? String, !path.isEmpty { sessions[idx].transcriptPath = path }
        if let output = (payload["latest_output"] as? String) ?? (payload["output"] as? String) {
            let cleaned = Self.stripScaffolding(output)
            if !cleaned.isEmpty { sessions[idx].latestOutput = String(cleaned.suffix(2000)) }
        }
        if let step = payload["step"] as? String {
            let trimmed = step.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { sessions[idx].step = trimmed }
        }
        if let stepIndex = payload["step_index"] as? Int { sessions[idx].stepIndex = max(0, stepIndex) }
        if let totalSteps = payload["total_steps"] as? Int { sessions[idx].totalSteps = max(0, totalSteps) }
        if let progress = payload["progress"] as? Double { sessions[idx].progress = min(1, max(0, progress)) }
    }

    // Between turns omo reports idle and finished, then working again: show it as done only if it stays done.
    private func holdsFinish(fd: Int32, payload: JSON) -> Bool {
        guard let sessionID = connToSession[fd] else { return false }
        let state = payload["state"] as? String
        if state == "working" {
            heldFinishes.removeValue(forKey: sessionID)?.task.cancel()
            return false
        }
        if heldFinishes[sessionID] != nil {
            heldFinishes[sessionID]?.payloads.append(payload)
            return true
        }
        let wasWorking = sessions.first { $0.sessionID == sessionID }?.state == "working"
        guard payload["type"] as? String == "turn_finished" || (state == "idle" && wasWorking) else { return false }
        let task = Task { [weak self] in
            try? await Task.sleep(for: FridayAgents.doneDelay)
            guard !Task.isCancelled, let self, let held = self.heldFinishes.removeValue(forKey: sessionID) else { return }
            for payload in held.payloads {
                if payload["type"] as? String == "turn_finished" {
                    self.handleTurnFinished(fd: fd, payload: payload)
                } else {
                    self.handleSessionUpdate(fd: fd, payload: payload)
                }
            }
        }
        heldFinishes[sessionID] = ([payload], task)
        return true
    }

    @discardableResult
    func steer(sessionID: String, text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let session = sessions.first(where: { $0.sessionID == sessionID }) else { return false }
        sendPrompt(session.connID, trimmed, mode: "steer")
        return true
    }

    private func handleTurnFinished(fd: Int32, payload: JSON) {
        guard Config.agentBridgeEnabled,
              let sessionID = connToSession[fd],
              let session = sessions.first(where: { $0.sessionID == sessionID && $0.connID == fd }) else { return }
        clearSessionPrompts(sessionID: sessionID, onlyFinished: true)

        let eventID = (payload["event_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString.lowercased()
        let title = (payload["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? session.title
        let cwd = (payload["cwd"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? session.cwd
        let rawSessionPrompt = payload["session_prompt"] as? String ?? ""
        let rawLastUser = payload["last_user_message"] as? String ?? ""
        let transcriptPath = (payload["transcript_path"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? session.transcriptPath
        let cleanedSessionPrompt = Self.stripScaffolding(rawSessionPrompt)
        let sessionPrompt = cleanedSessionPrompt.isEmpty
            ? Self.readFirstUserPrompt(path: transcriptPath)
            : cleanedSessionPrompt
        let cleanedLastUser = Self.stripScaffolding(rawLastUser)
        let lastUser = cleanedLastUser.isEmpty ? sessionPrompt : cleanedLastUser
        let lastAssistant = payload["last_assistant_message"] as? String ?? ""
        lastContextBySession[sessionID] = (lastUser, lastAssistant)

        let quickSummary = Self.fallbackSummary(assistant: lastAssistant, title: title)
        let preview = Self.compactPreview(prefix: "Finished", text: quickSummary)

        let item = IslandPromptItem(
            id: eventID,
            kind: .agentFinished,
            agent: session.agent,
            sessionID: sessionID,
            sessionTitle: title,
            cwd: cwd,
            surface: session.surface,
            preview: preview,
            summary: quickSummary
        )
        enqueuePrompt(item, connID: fd)

        if !lastAssistant.isEmpty {
            Task { [weak self] in
                guard let self else { return }
                if let better = await self.summarizeFinish(
                    agent: session.agent,
                    title: title,
                    sessionPrompt: sessionPrompt,
                    user: lastUser,
                    assistant: lastAssistant
                ),
                   let current = self.pendingByID[eventID] {
                    let updated = IslandPromptItem(
                        id: current.id,
                        kind: current.kind,
                        agent: current.agent,
                        sessionID: current.sessionID,
                        sessionTitle: current.sessionTitle,
                        cwd: current.cwd,
                        surface: current.surface,
                        preview: Self.compactPreview(prefix: "Finished", text: better),
                        summary: better,
                        questions: current.questions,
                        createdAt: current.createdAt
                    )
                    self.pendingByID[eventID] = updated
                    self.syncPrompts()
                    if self.phoneDispatchedIDs.contains(eventID) {
                        await self.publishRemoteEventOnly(updated)
                    }
                }
            }
        }
    }

    private func handleQuestionOpened(fd: Int32, payload: JSON) {
        guard Config.agentBridgeEnabled,
              let sessionID = connToSession[fd],
              let session = sessions.first(where: { $0.sessionID == sessionID && $0.connID == fd }) else { return }
        guard let requestID = payload["request_id"] as? String, !requestID.isEmpty else { return }
        clearSessionPrompts(sessionID: sessionID, onlyFinished: true)
        let rawQuestions = payload["questions"] as? [JSON] ?? []
        let questions = Self.parseQuestions(rawQuestions)
        guard !questions.isEmpty else { return }

        let title = (payload["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? session.title
        let cwd = (payload["cwd"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? session.cwd
        let excerpt = (payload["context_excerpt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = Self.compactPreview(prefix: "Question", text: questions[0].question)

        let item = IslandPromptItem(
            id: requestID,
            kind: .agentQuestion,
            agent: session.agent,
            sessionID: sessionID,
            sessionTitle: title,
            cwd: cwd,
            surface: session.surface,
            preview: preview,
            summary: excerpt,
            questions: questions
        )
        enqueuePrompt(item, connID: fd)
    }

    private func handleQuestionResolved(payload: JSON) {
        guard let requestID = payload["request_id"] as? String, !requestID.isEmpty else { return }
        forget(requestID)
        syncPrompts()
    }

    private func handleThreadRead(payload: JSON) {
        guard let threadID = payload["thread_id"] as? String, !threadID.isEmpty else { return }
        if payload["read"] as? Bool != false {
            for session in sessions where session.threadID == threadID {
                clearSessionPrompts(sessionID: session.sessionID, onlyFinished: true)
            }
        }
        Task { await Subagents.shared.syncReads(thread: threadID) }
    }

    private func handleDisconnect(fd: Int32) {
        greetedConns.remove(fd)
        guard let sessionID = connToSession.removeValue(forKey: fd) else { return }
        heldFinishes.removeValue(forKey: sessionID)?.task.cancel()
        sessions.removeAll { $0.connID == fd }
        let staleIDs = itemToConn.filter { $0.value == fd }.map(\.key)
        staleIDs.forEach { forget($0) }
        if !staleIDs.isEmpty { syncPrompts() }
        Log.write("agent bridge: disconnected session=\(sessionID)")
    }

    private func enqueuePrompt(_ item: IslandPromptItem, connID: Int32?) {
        pendingByID[item.id] = item
        if let connID { itemToConn[item.id] = connID }
        syncPrompts()
        dispatchWhenAway()
    }

    private func dispatchWhenAway() {
        let waiting = pendingByID.values.filter { !phoneDispatchedIDs.contains($0.id) && !interactedIDs.contains($0.id) }
        if waiting.isEmpty || IdleMonitor.shared.isUserAway {
            waiting.forEach(dispatchToPhone)
            awayWatch?.cancel()
            awayWatch = nil
            return
        }
        guard awayWatch == nil else { return }
        awayWatch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.awayWatch = nil
            self.dispatchWhenAway()
        }
    }

    private func dispatchToPhone(_ item: IslandPromptItem) {
        guard !phoneDispatchedIDs.contains(item.id) else { return }
        phoneDispatchedIDs.insert(item.id)
        CloudContext.shared.refreshInboxCadence()
        Task { [weak self] in
            guard let self else { return }
            if let custom = self.phoneDispatcher {
                await custom(item)
                return
            }
            await self.publishRemoteEventOnly(item)
            await self.sendAPNs(for: item)
        }
    }

    private func publishRemoteEventOnly(_ item: IslandPromptItem) async {
        guard CloudContext.shared.enabled, let account = MacAccount.current else { return }
        let event = AgentEventItem(
            id: item.id,
            kind: Self.eventKind(item),
            agent: item.agent,
            sessionId: item.sessionID,
            sessionTitle: item.sessionTitle,
            cwd: item.cwd,
            surface: item.surface,
            preview: item.preview,
            summary: item.summary,
            questions: item.questions.map { q in
                ChatQuestion(
                    id: q.id,
                    header: q.header,
                    question: q.question,
                    options: q.options.map { ChatQuestionOption(label: $0.label, description: $0.description) },
                    multiSelect: q.multiSelect
                )
            },
            createdAt: item.createdAt.timeIntervalSince1970
        )
        do {
            try await ContextClient(account: account).postEvent(event)
        } catch {
            Log.write("agent bridge: publish event failed: \(error.localizedDescription)")
        }
    }

    private func sendAPNs(for item: IslandPromptItem) async {
        guard let account = MacAccount.current else { return }
        let title = item.isQuestion ? "\(item.sourceLabel) has a question" : "\(item.sourceLabel) finished"
        let body = item.summary.isEmpty ? item.preview : item.summary
        do {
            try await ContextClient(account: account).sendPush(
                title: title,
                body: body,
                eventID: item.id,
                kind: Self.eventKind(item),
                agent: item.agent,
                sessionID: item.sessionID
            )
        } catch {
            Log.write("agent bridge: push failed: \(error.localizedDescription)")
        }
    }

    private static func eventKind(_ item: IslandPromptItem) -> String {
        switch item.kind {
        case .agentQuestion: return "agent_question"
        case .agentFinished: return "agent_finished"
        case .fridayQuestion: return "friday_question"
        }
    }

    private func clearRemoteEvent(_ id: String) {
        CloudContext.shared.refreshInboxCadence()
        Task {
            guard CloudContext.shared.enabled, let account = MacAccount.current else { return }
            try? await ContextClient(account: account).deleteEvent(id)
        }
    }

    private func syncPrompts() {
        let ordered = pendingByID.values.sorted { $0.createdAt > $1.createdAt }
        let fromAgents: (IslandPromptItem) -> Bool = { $0.kind == .agentQuestion || $0.kind == .agentFinished }
        let own = mirror == nil ? ordered : ordered.filter { !fromAgents($0) }
        if appState?.prompts != own {
            appState?.prompts = own
        }
        mirror?(ordered.filter(fromAgents))
    }

    private func openAskFridayChat(for item: IslandPromptItem, submission: PromptSubmission) {
        var lines: [String] = []
        if item.kind == .agentQuestion {
            lines.append("My \(item.sourceLabel) session (\(item.sessionID), request \(item.id)) asked:")
            for q in item.questions {
                let opts = q.options.map(\.label).joined(separator: ", ")
                lines.append("- [\(q.id)] \(q.question)\(opts.isEmpty ? "" : " (\(opts))")")
            }
            if !submission.text.isEmpty { lines.append("My note: \(submission.text)") }
            lines.append("Help me decide, then answer it with agent_answer_question after my yes, or right away if my note already says what to pick (use agent_read_context only if needed).")
        } else {
            lines.append("My \(item.sourceLabel) session (\(item.sessionID)) finished:")
            lines.append(item.summary)
            if !submission.text.isEmpty {
                lines.append("Next: \(submission.text)")
                lines.append("Send the follow-up with agent_send_prompt (use agent_read_context only if needed).")
            } else {
                lines.append("Tell me plainly what matters here and what to ask it next (use agent_read_context only if needed).")
            }
        }
        Chat.shared.newChat()
        IslandController.shared.openCompose(animated: true, focus: true)
        Chat.shared.send(lines.joined(separator: "\n"), fromIsland: true)
    }

    static func runTool(_ name: String, _ arguments: JSON) async -> JSON? {
        switch name {
        case "ask_question":
            let raw = arguments["questions"] as? [JSON] ?? []
            let questions = parseQuestions(raw)
            return await shared.askQuestion(questions: questions)
        case "agent_list_sessions":
            return shared.toolListSessions()
        case "agent_read_context":
            return await shared.toolReadContext(arguments)
        case "agent_send_prompt":
            return shared.toolSendPrompt(arguments)
        case "agent_answer_question":
            return shared.toolAnswerQuestion(arguments)
        case "agent_stop":
            return await shared.toolStop(arguments)
        default:
            return nil
        }
    }

    private func toolListSessions() -> JSON {
        let rows: [JSON] = sessions.map { s in
            [
                "agent": s.agent,
                "session_id": s.sessionID,
                "title": s.title,
                "cwd": s.cwd,
                "surface": s.surface,
                "state": s.state,
                "pane_id": s.paneID,
            ]
        }
        let subagents: [JSON] = Subagents.shared.jobs.filter { !$0.threadID.isEmpty && $0.runner == nil }.map { job in
            ["agent": job.agent, "session_id": job.threadID, "title": job.title, "cwd": job.folder, "surface": "friday-subagent", "state": job.stage.rawValue]
        }
        return ["sessions": rows + subagents]
    }

    private func toolReadContext(_ arguments: JSON) async -> JSON {
        let sid = (arguments["session_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let maxMessages = max(2, min(20, (arguments["max_messages"] as? Int) ?? 6))
        if let job = Subagents.shared.jobs.first(where: { $0.threadID == sid }) {
            guard let messages = await (Subagents.shared.desk ?? .configured).messages(sid, limit: maxMessages) else {
                return ["error": "Couldn't read this sub-agent's thread from Friday Chat."]
            }
            guard !messages.isEmpty else { return ["error": "This sub-agent's thread has no messages yet."] }
            return ["session_id": sid, "agent": job.agent, "title": job.title, "cwd": job.folder, "messages": messages]
        }
        guard let session = sessions.first(where: { $0.sessionID == sid }) else {
            return ["error": "No live connected session with id \(sid)."]
        }
        let path = session.transcriptPath
        let messages = await Task.detached(priority: .userInitiated) { Self.readTranscriptMessages(path: path, limit: maxMessages) }.value
        if !messages.isEmpty {
            return ["session_id": sid, "agent": session.agent, "title": session.title, "cwd": session.cwd, "messages": messages]
        }
        if let cached = lastContextBySession[sid] {
            return [
                "session_id": sid,
                "agent": session.agent,
                "title": session.title,
                "cwd": session.cwd,
                "messages": [
                    ["role": "user", "text": cached.user],
                    ["role": "assistant", "text": cached.assistant],
                ],
            ]
        }
        return ["error": path.isEmpty
            ? "This session did not share its transcript, so its conversation can't be read."
            : "No readable conversation was found in this session's transcript."]
    }

    private func toolSendPrompt(_ arguments: JSON) -> JSON {
        let sid = (arguments["session_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (arguments["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let mode = (arguments["mode"] as? String) == "steer" ? "steer" : "follow_up"
        guard !text.isEmpty else { return ["error": "Prompt text is empty."] }
        guard let session = sessions.first(where: { $0.sessionID == sid }) else {
            return ["error": "No live connected session with id \(sid)."]
        }
        sendPrompt(session.connID, text, mode: mode)
        return ["sent": true, "session_id": sid]
    }

    private func toolStop(_ arguments: JSON) async -> JSON {
        let sid = (arguments["session_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let session = sessions.first { $0.sessionID == sid }
        let threadID = Subagents.shared.jobs.contains { $0.threadID == sid } ? sid : session?.threadID ?? ""
        guard !threadID.isEmpty else {
            return ["error": session == nil
                ? "No live connected session with id \(sid)."
                : "This session runs outside Friday Chat, so Friday can't stop it. Tell the user to stop it where it runs."]
        }
        let result = await (Subagents.shared.desk ?? .configured).thread(["stop", threadID, "--json"], timeout: 15)
        guard result.status == 0, let stopped = decodeJSON(Data(result.stdout.utf8)) else {
            return ["error": "Couldn't stop it: \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))"]
        }
        return ["session_id": sid, "stopped": stopped["status"] as? String != "no_active_run", "status": stopped["status"] as? String ?? ""]
    }

    private func toolAnswerQuestion(_ arguments: JSON) -> JSON {
        let reqID = (arguments["request_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reqID.isEmpty, let conn = itemToConn[reqID] else {
            return ["error": "No open question with request_id \(reqID)."]
        }
        let qid = (arguments["question_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "q1"
        let selected = arguments["selected"] as? [String] ?? []
        let text = (arguments["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var answers: [String: PromptAnswer] = [:]
        if !selected.isEmpty || !text.isEmpty {
            answers[qid] = PromptAnswer(selected: selected, text: text)
        }
        forget(reqID)
        syncPrompts()
        sendAnswer(conn, reqID, answers, comment: text)
        return ["answered": true, "request_id": reqID]
    }

    private func summarizeFinish(
        agent: String,
        title: String,
        sessionPrompt: String,
        user: String,
        assistant: String
    ) async -> String? {
        if let custom = summarizer {
            return await custom(sessionPrompt, user, assistant)
        }
        guard Config.ready else { return nil }
        var sections: [String] = ["Agent: \(agent)"]
        if !title.isEmpty { sections.append("Session: \(title)") }
        if !sessionPrompt.isEmpty && sessionPrompt != user {
            sections.append("Original session ask: \(sessionPrompt.prefix(900))")
        }
        if !user.isEmpty {
            sections.append("Latest user ask: \(user.prefix(1200))")
        }
        sections.append("Agent output: \(assistant.prefix(4500))")
        let prompt = sections.joined(separator: "\n\n")
        do {
            let result = try await Vertex.structured(
                model: Config.memoryModel,
                instruction: Prompts.agentFinished,
                prompt: prompt
            )
            if let text = result["summary"] as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        } catch {
            Log.write("agent bridge: summary fallback: \(error.localizedDescription)")
        }
        return nil
    }

    nonisolated static func stripScaffolding(_ text: String) -> String {
        var s = text
        let patterns = [
            #"(?is)<ultrawork-mode>.*?</ultrawork-mode>"#,
            #"(?is)<system-reminder>.*?</system-reminder>"#,
            #"(?is)<recalled-memory[^>]*>.*?</recalled-memory>"#,
            #"(?is)<environment_context>.*?</environment_context>"#,
            #"(?is)\[Restored context after compaction.*$"#,
        ]
        for pattern in patterns {
            s = s.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        s = s.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func readFirstUserPrompt(path: String) -> String {
        guard !path.isEmpty, let fh = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? fh.close() }
        let data = fh.readData(ofLength: 32_768)
        guard let text = String(data: data, encoding: .utf8) else { return "" }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let obj = decodeJSON(Data(raw.utf8)) else { continue }
            let msg = (obj["message"] as? JSON) ?? obj
            guard (msg["role"] as? String) == "user" else { continue }
            let cleaned = stripScaffolding(messageBody(msg) { ($0["type"] as? String) == "text" ? ($0["text"] as? String) : nil })
            if !cleaned.isEmpty { return String(cleaned.prefix(1200)) }
        }
        return ""
    }

    static func parseQuestions(_ raw: [JSON]) -> [PromptQuestion] {
        raw.enumerated().compactMap { idx, item in
            let question = (item["question"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !question.isEmpty else { return nil }
            let id = (item["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "q\(idx + 1)"
            let header = (item["header"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Question \(idx + 1)"
            let multi = (item["multi_select"] as? Bool) ?? (item["multiSelect"] as? Bool) ?? false
            let options: [PromptOption] = (item["options"] as? [JSON] ?? []).compactMap { opt in
                let label = (opt["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty else { return nil }
                return PromptOption(label: label, description: (opt["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return PromptQuestion(id: id, header: header, question: question, options: options, multiSelect: multi)
        }
    }

    private func encodePromptAnswers(_ answers: [String: PromptAnswer]) -> JSON {
        answers.mapValues { ["selected": $0.selected, "text": $0.text] }
    }

    static func fallbackSummary(assistant: String, title: String) -> String {
        var body = stripScaffolding(assistant).replacingOccurrences(of: "\r", with: "")
        if let range = body.range(of: #"(?im)^For you:\s*"#, options: .regularExpression) {
            body = String(body[range.upperBound...])
            if let stop = body.range(of: #"(?im)^(Now|Next):"#, options: .regularExpression) {
                body = String(body[..<stop.lowerBound])
            }
        }
        let cleaned = body
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                !line.isEmpty
                    && !line.hasPrefix("```")
                    && !line.hasPrefix("Ask:")
                    && !line.hasPrefix("Now:")
                    && !line.hasPrefix("Next:")
            }
            .prefix(4)
            .joined(separator: "\n")
        if !cleaned.isEmpty {
            return cleaned.count > 360 ? String(cleaned.prefix(357)) + "…" : cleaned
        }
        return title.isEmpty ? "Finished its current turn." : "Finished: \(title)"
    }

    private static func compactPreview(prefix: String, text: String) -> String {
        let single = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = single.count > 72 ? String(single.prefix(69)) + "…" : single
        return clipped.isEmpty ? prefix : clipped
    }

    nonisolated private static func messageBody(_ msg: JSON, part: (JSON) -> String?) -> String {
        if let text = msg["content"] as? String { return text }
        if let parts = msg["content"] as? [JSON] { return parts.compactMap(part).joined(separator: "\n") }
        return msg["text"] as? String ?? ""
    }

    nonisolated static func trimmedTurn(role: String, text: String) -> JSON {
        ["role": role, "text": text.count > 500 ? String(text.prefix(499)) + "…" : text]
    }

    nonisolated static func readTranscriptMessages(path: String, limit: Int) -> [JSON] {
        guard !path.isEmpty, let fh = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? fh.close() }
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? UInt64) ?? 0
        var tailBytes: UInt64 = 256 * 1024
        while true {
            let partial = fileSize > tailBytes
            try? fh.seek(toOffset: partial ? fileSize - tailBytes : 0)
            let text = String(decoding: fh.readDataToEndOfFile(), as: UTF8.self)
            var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
            if partial, !lines.isEmpty { lines.removeFirst() }
            let turns = lines.compactMap(transcriptTurn)
            if turns.count >= limit || !partial || tailBytes >= 16 * 1024 * 1024 {
                return Array(turns.suffix(limit))
            }
            tailBytes *= 4
        }
    }

    nonisolated private static func transcriptTurn(_ raw: Substring) -> JSON? {
        guard let obj = decodeJSON(Data(raw.utf8)) else { return nil }
        let msg = (obj["message"] as? JSON) ?? obj
        guard let role = msg["role"] as? String, role == "user" || role == "assistant" else { return nil }
        let body = messageBody(msg) { part in
            let type = part["type"] as? String ?? ""
            if type == "text" { return part["text"] as? String }
            guard type == "tool_use" || type == "toolCall",
                  let args = (part["arguments"] as? JSON) ?? (part["input"] as? JSON),
                  let questions = args["questions"] as? [JSON] else { return nil }
            let asked = questions.compactMap { $0["question"] as? String }.joined(separator: " ")
            return asked.isEmpty ? nil : "Asked: \(asked)"
        }
        let cleaned = stripScaffolding(body)
        return cleaned.isEmpty ? nil : trimmedTurn(role: role, text: cleaned)
    }

    nonisolated static func deriveStep(from text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let last = lines.last else { return "" }
        if last.hasPrefix("[") && last.hasSuffix("]") && last.count > 2 {
            let tool = String(last.dropFirst().dropLast())
            return "Running \(tool)…"
        }
        return last.count > 72 ? String(last.prefix(71)) + "…" : last
    }

    nonisolated private static let overallProgressRegex = try! NSRegularExpression(pattern: #"Overall:\s*(\d+)/(\d+)\s*done"#)
    nonisolated private static let nowProgressRegex = try! NSRegularExpression(pattern: #"(?m)^Now:\s*(.+?)(?:\s*\([^)]+\))?\s*$"#)

    nonisolated static func parseProgressCounts(in text: String) -> (done: Int, total: Int, now: String)? {
        guard let match = overallProgressRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let doneRange = Range(match.range(at: 1), in: text),
              let totalRange = Range(match.range(at: 2), in: text),
              let done = Int(text[doneRange]),
              let total = Int(text[totalRange]),
              total > 0 else { return nil }
        var now = ""
        if let nowMatch = nowProgressRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let nowRange = Range(nowMatch.range(at: 1), in: text) {
            now = String(text[nowRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (done, total, now)
    }

    nonisolated private static func describeToolCall(name: String, args: JSON?) -> String {
        if let args {
            for key in ["summary", "task_summary", "description"] {
                if let text = args[key] as? String {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
            if let path = args["path"] as? String {
                let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    let file = (trimmed as NSString).lastPathComponent
                    switch name {
                    case "read": return "Reading \(file)"
                    case "edit": return "Editing \(file)"
                    case "write": return "Writing \(file)"
                    default: return "\(name) \(file)"
                    }
                }
            }
            if let cmd = args["command"] as? String {
                let first = cmd.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
                let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed.count > 64 ? String(trimmed.prefix(63)) + "…" : trimmed
                }
            }
        }
        return "[\(name)]"
    }

    nonisolated static func readLiveProgress(path: String) -> LiveProgress {
        guard !path.isEmpty, let fh = FileHandle(forReadingAtPath: path) else { return LiveProgress() }
        defer { try? fh.close() }
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? UInt64) ?? 0
        let tailBytes: UInt64 = 64 * 1024
        if fileSize > tailBytes {
            try? fh.seek(toOffset: fileSize - tailBytes)
        }
        let data = fh.readDataToEndOfFile()
        guard let text = String(data: data, encoding: .utf8) else { return LiveProgress() }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        if fileSize > tailBytes, !lines.isEmpty { lines.removeFirst() }

        var result = LiveProgress()
        var foundTodo = false
        func apply(done: Int, total: Int, now: String) {
            result.apply(done: done, total: total, now: now)
            foundTodo = true
        }
        for raw in lines.reversed() {
            guard let obj = decodeJSON(Data(raw.utf8)) else { continue }
            let msg = (obj["message"] as? JSON) ?? obj
            let role = msg["role"] as? String ?? ""

            if !foundTodo {
                if let output = (msg["output"] as? String) ?? (obj["output"] as? String),
                   let parsed = parseProgressCounts(in: output) {
                    apply(done: parsed.done, total: parsed.total, now: parsed.now)
                } else if let parts = msg["content"] as? [JSON] {
                    for part in parts.reversed() {
                        let type = part["type"] as? String ?? ""
                        let toolText: String? =
                            (type == "tool_result" ? (part["content"] as? String) : nil) ??
                            (role == "toolResult" && type == "text" ? (part["text"] as? String) : nil)
                        if let toolText, let parsed = parseProgressCounts(in: toolText) {
                            apply(done: parsed.done, total: parsed.total, now: parsed.now)
                            break
                        }
                        if (type == "tool_use" || type == "toolCall"),
                           (part["name"] as? String) == "TodoWrite",
                           let input = (part["input"] as? JSON) ?? (part["arguments"] as? JSON),
                           let todos = input["todos"] as? [JSON], !todos.isEmpty {
                            let done = todos.filter { ($0["status"] as? String) == "completed" }.count
                            let active = todos.first { ($0["status"] as? String) == "in_progress" }
                            let label = (active?["activeForm"] as? String) ?? (active?["content"] as? String) ?? ""
                            result.stepIndex = min(done, max(0, todos.count - 1))
                            result.totalSteps = todos.count
                            result.progress = Double(done) / Double(todos.count)
                            if !label.isEmpty { result.step = label }
                            foundTodo = true
                            break
                        }
                    }
                }
            }

            if result.output.isEmpty && role == "assistant" {
                let body = messageBody(msg) { part in
                    let type = part["type"] as? String ?? ""
                    if type == "text" { return part["text"] as? String }
                    guard type == "tool_use" || type == "toolCall", let name = part["name"] as? String else { return nil }
                    return describeToolCall(name: name, args: (part["arguments"] as? JSON) ?? (part["input"] as? JSON))
                }
                let cleaned = stripScaffolding(body)
                if !cleaned.isEmpty {
                    result.output = cleaned.count > 2000 ? String(cleaned.suffix(2000)) : cleaned
                }
            }

            if foundTodo && !result.output.isEmpty { break }
        }

        if result.step.isEmpty && !result.output.isEmpty {
            result.step = deriveStep(from: result.output)
        }
        return result
    }

    static func selftest() async -> Bool {
        let state = AppState()
        let testSock = "/tmp/friday-ab-test-\(getpid()).sock"
        let bridge = AgentBridge()
        var pushedIDs: [String] = []
        var capturedSummarize: (sessionPrompt: String, lastUser: String, assistant: String)?
        bridge.phoneDispatcher = { item in pushedIDs.append(item.id) }
        bridge.summarizer = { sessionPrompt, lastUser, text in
            capturedSummarize = (sessionPrompt, lastUser, text)
            return "Summary: \(text)"
        }
        let chatCountBefore = Chat.shared.engine.chat.messages.count
        let stripped = AgentBridge.stripScaffolding("<ultrawork-mode>NOISE</ultrawork-mode><system-reminder>x</system-reminder>Ship build 266")
        guard stripped == "Ship build 266" else {
            print("agent-bridge: stripScaffolding failed: \(stripped)")
            return false
        }
        let transcript = FileManager.default.temporaryDirectory.appendingPathComponent("friday-ab-transcript-\(getpid()).jsonl")
        defer { try? FileManager.default.removeItem(at: transcript) }
        let turnLines = [
            ["type": "message", "message": ["role": "user", "content": [["type": "text", "text": "<system-reminder>x</system-reminder>Pick a lane"]]]],
            ["type": "message", "message": ["role": "assistant", "content": [["type": "text", "text": String(repeating: "a", count: 900)]]]],
            ["type": "message", "message": ["role": "assistant", "content": [["type": "thinking", "thinking": "hm"], ["type": "toolCall", "name": "ask_user_question", "arguments": ["questions": [["question": "Which lane?"]]]]]]],
        ].map { String(decoding: encodeJSON($0), as: UTF8.self) }
        let padding = Array(repeating: #"{"type":"custom","customType":"work-custody","data":"\#(String(repeating: "x", count: 1000))"}"#, count: 400)
        try? (turnLines + padding).joined(separator: "\n").write(to: transcript, atomically: true, encoding: .utf8)
        let turns = AgentBridge.readTranscriptMessages(path: transcript.path, limit: 6)
        guard turns.count == 3, turns[0]["text"] as? String == "Pick a lane", (turns[1]["text"] as? String)?.count == 500,
              turns[2]["text"] as? String == "Asked: Which lane?" else {
            print("agent-bridge: transcript turns not read back: \(turns)")
            return false
        }
        let handoffFallback = AgentBridge.fallbackSummary(
            assistant: "Ask: deploy ios - wanted: build on TestFlight.\nFor you: Build 266 uploaded to TestFlight with Push enabled.\nNow: No task remains.\nNext: No task remains.",
            title: "iOS"
        )
        guard handoffFallback == "Build 266 uploaded to TestFlight with Push enabled." else {
            print("agent-bridge: fallbackSummary did not extract For you facts: \(handoffFallback)")
            return false
        }
        let realIdle = IdleMonitor.shared.secondsIdle
        guard realIdle >= 0 && realIdle < 3600 * 24 else {
            print("agent-bridge: IdleMonitor returned bogus idle seconds: \(realIdle)")
            return false
        }
        IdleMonitor.shared.inputIdleProvider = { 0 }
        IdleMonitor.shared.setLockedForTest(false)
        bridge.start(state: state, customSocketPath: testSock)
        defer {
            bridge.stop()
            unlink(testSock)
            IdleMonitor.shared.inputIdleProvider = {
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            }
        }

        func connectClient() -> Int32 {
            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0, var addr = AgentBridgeSocket.address(testSock) else {
                if fd >= 0 { Darwin.close(fd) }
                return -1
            }
            let rc = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if rc != 0 { Darwin.close(fd); return -1 }
            return fd
        }

        func sendLine(_ fd: Int32, _ obj: JSON) {
            var data = encodeJSON(obj)
            data.append(0x0A)
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                _ = Darwin.write(fd, base, data.count)
            }
        }

        func readLine(_ fd: Int32) async -> JSON? {
            await Task.detached {
                var buf = Data()
                var byte: UInt8 = 0
                var tv = timeval(tv_sec: 2, tv_usec: 0)
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                while true {
                    let n = Darwin.read(fd, &byte, 1)
                    if n <= 0 { break }
                    if byte == 0x0A { break }
                    buf.append(byte)
                }
                return decodeJSON(buf)
            }.value
        }

        let headlessFD = connectClient()
        guard headlessFD >= 0 else { print("agent-bridge: failed to connect headless"); return false }
        sendLine(headlessFD, [
            "type": "hello", "version": 1, "agent": "omo", "session_id": "headless-1",
            "surface": "rpc", "interactive": false, "pid": 999,
        ])
        let headlessAck = await readLine(headlessFD)
        guard (headlessAck?["accepted"] as? Bool) == false else {
            print("agent-bridge: headless session was wrongly accepted")
            Darwin.close(headlessFD)
            return false
        }
        sendLine(headlessFD, [
            "type": "question_opened", "request_id": "q-headless", "session_id": "headless-1",
            "questions": [["id": "q1", "header": "H", "question": "Should not appear?", "options": [["label": "No"]]]],
        ])
        try? await Task.sleep(nanoseconds: 120_000_000)
        guard state.prompts.isEmpty else {
            print("agent-bridge: headless prompt leaked into UI")
            Darwin.close(headlessFD)
            return false
        }
        Darwin.close(headlessFD)

        let tuiFD = connectClient()
        guard tuiFD >= 0 else { print("agent-bridge: failed to connect tui"); return false }
        defer { Darwin.close(tuiFD) }
        sendLine(tuiFD, [
            "type": "hello", "version": 1, "agent": "omo", "session_id": "tui-1",
            "title": "FRIDAY", "cwd": "/tmp/FRIDAY", "surface": "tui", "interactive": true, "pid": 1234,
        ])
        let tuiAck = await readLine(tuiFD)
        guard (tuiAck?["accepted"] as? Bool) == true else { print("agent-bridge: tui rejected"); return false }

        sendLine(tuiFD, [
            "type": "question_opened", "request_id": "req-1", "session_id": "tui-1",
            "questions": [[
                "id": "q1", "header": "Mode", "question": "Pick a mode?",
                "options": [["label": "Fast"], ["label": "Safe"]], "multi_select": false,
            ]],
        ])
        for _ in 0..<20 where state.prompts.isEmpty { try? await Task.sleep(nanoseconds: 50_000_000) }
        guard state.prompts.first?.id == "req-1", state.prompts.first?.kind == .agentQuestion else {
            print("agent-bridge: question did not appear")
            return false
        }
        bridge.handleSubmission(PromptSubmission(itemID: "req-1", mode: .direct, answers: ["q1": PromptAnswer(selected: ["Safe"])]))
        let reply = await readLine(tuiFD)
        guard reply?["type"] as? String == "answer_question",
              reply?["request_id"] as? String == "req-1",
              ((reply?["answers"] as? JSON)?["q1"] as? JSON)?["selected"] as? [String] == ["Safe"] else {
            print("agent-bridge: bad answer_question payload: \(String(describing: reply))")
            return false
        }

        sendLine(tuiFD, [
            "type": "question_opened", "request_id": "req-2", "session_id": "tui-1",
            "questions": [["id": "q1", "header": "Mode", "question": "Still there?", "options": [["label": "Yes"]]]],
        ])
        for _ in 0..<20 where !state.prompts.contains(where: { $0.id == "req-2" }) { try? await Task.sleep(nanoseconds: 50_000_000) }
        guard state.prompts.contains(where: { $0.id == "req-2" }), pushedIDs.isEmpty else {
            print("agent-bridge: a question reached the phone while the user was at the Mac: \(pushedIDs)")
            return false
        }

        IdleMonitor.shared.setLockedForTest(true)
        sendLine(tuiFD, [
            "type": "turn_finished", "event_id": "fin-1", "session_id": "tui-1",
            "session_prompt": "<ultrawork-mode>x</ultrawork-mode>Build the release",
            "last_user_message": "<system-reminder>y</system-reminder>Build it",
            "last_assistant_message": "All builds pass.",
        ])
        for _ in 0..<40 where !pushedIDs.contains("fin-1") || capturedSummarize == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        guard pushedIDs.contains("fin-1"), pushedIDs.contains("req-2") else {
            print("agent-bridge: locked Mac did not dispatch open items to phone: \(pushedIDs)")
            return false
        }
        bridge.dismiss(id: "req-2")
        guard capturedSummarize?.sessionPrompt == "Build the release",
              capturedSummarize?.lastUser == "Build it",
              capturedSummarize?.assistant == "All builds pass." else {
            print("agent-bridge: summarizer did not receive cleaned prompts: \(String(describing: capturedSummarize))")
            return false
        }

        bridge.handleRemoteReply(eventID: "fin-1", mode: "direct", answers: [:], text: "Now run tests", sessionID: "tui-1")
        let promptMsg = await readLine(tuiFD)
        guard promptMsg?["type"] as? String == "send_prompt", promptMsg?["text"] as? String == "Now run tests" else {
            print("agent-bridge: bad send_prompt payload: \(String(describing: promptMsg))")
            return false
        }

        IdleMonitor.shared.setLockedForTest(false)
        let qTask = Task {
            await bridge.askQuestion(questions: [
                PromptQuestion(id: "fq1", header: "Color", question: "Pick color?", options: [PromptOption(label: "Mint")]),
            ])
        }
        for _ in 0..<20 where state.prompts.first?.kind != .fridayQuestion { try? await Task.sleep(nanoseconds: 50_000_000) }
        guard let fq = state.prompts.first, fq.kind == .fridayQuestion else {
            print("agent-bridge: friday ask_question did not surface")
            return false
        }
        bridge.handleSubmission(PromptSubmission(itemID: fq.id, mode: .direct, answers: ["fq1": PromptAnswer(selected: ["Mint"])]))
        let fqResult = await qTask.value
        guard fqResult["status"] as? String == "answered" else {
            print("agent-bridge: friday ask_question did not resolve: \(fqResult)")
            return false
        }

        sendLine(tuiFD, [
            "type": "turn_finished", "event_id": "fin-terminal-resumed", "session_id": "tui-1",
            "last_user_message": "Check", "last_assistant_message": "Done.",
        ])
        for _ in 0..<40 where !state.prompts.contains(where: { $0.id == "fin-terminal-resumed" }) {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard state.prompts.contains(where: { $0.id == "fin-terminal-resumed" }) else {
            print("agent-bridge: fin-terminal-resumed did not appear")
            return false
        }
        sendLine(tuiFD, [
            "type": "session_update", "session_id": "tui-1", "state": "working",
        ])
        for _ in 0..<20 where state.prompts.contains(where: { $0.id == "fin-terminal-resumed" }) {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard !state.prompts.contains(where: { $0.id == "fin-terminal-resumed" }) else {
            print("agent-bridge: working state did not clear stale prompt")
            return false
        }
        sendLine(tuiFD, [
            "type": "turn_finished", "event_id": "fin-between-turns", "session_id": "tui-1",
            "last_user_message": "Go on", "last_assistant_message": "Next step.",
        ])
        sendLine(tuiFD, ["type": "session_update", "session_id": "tui-1", "state": "working"])
        try? await Task.sleep(for: FridayAgents.doneDelay + .milliseconds(300))
        guard !state.prompts.contains(where: { $0.id == "fin-between-turns" }) else {
            print("agent-bridge: a finish followed at once by working still showed as done")
            return false
        }

        let tuiFD2 = connectClient()
        guard tuiFD2 >= 0 else { print("agent-bridge: failed to connect replacement tui"); return false }
        defer { Darwin.close(tuiFD2) }
        sendLine(tuiFD2, [
            "type": "hello", "version": 1, "agent": "omo", "session_id": "tui-1",
            "title": "FRIDAY-2", "cwd": "/tmp/FRIDAY", "surface": "tui", "interactive": true, "pid": 1235,
        ])
        let tuiAck2 = await readLine(tuiFD2)
        guard (tuiAck2?["accepted"] as? Bool) == true else { print("agent-bridge: replacement tui rejected"); return false }
        sendLine(tuiFD, [
            "type": "turn_finished", "event_id": "fin-from-stale-fd", "session_id": "tui-1",
            "last_user_message": "Old", "last_assistant_message": "Stale.",
        ])
        try? await Task.sleep(nanoseconds: 120_000_000)
        guard !state.prompts.contains(where: { $0.id == "fin-from-stale-fd" }) else {
            print("agent-bridge: stale replaced connection injected a prompt")
            return false
        }
        guard Chat.shared.engine.chat.messages.count == chatCountBefore else {
            print("agent-bridge: omo prompts/direct replies bloated Chat.shared")
            return false
        }
        return true
    }
}
