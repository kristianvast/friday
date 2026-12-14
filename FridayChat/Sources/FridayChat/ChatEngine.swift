import Foundation

@MainActor
public protocol ChatTools {
    func declarations() async -> [[String: Any]]
    func label(_ name: String, _ arguments: [String: Any]) -> String
    func run(_ name: String, _ arguments: [String: Any]) async -> [String: Any]
}

extension ChatMode {
    public var model: String { self == .fast ? ChatEngine.quickModel : ChatEngine.deepModel }
}

extension ChatMessage {
    var answered: Bool { !text.isEmpty || !images.isEmpty }

    var variant: ChatMessage {
        var copy = self
        copy.id = UUID().uuidString.lowercased()
        copy.versions = []
        copy.version = 0
        return copy
    }

    mutating func show(_ variant: ChatMessage) {
        text = variant.text
        actions = variant.actions
        images = variant.images
        thought = variant.thought
        thoughtSeconds = variant.thoughtSeconds
        queries = variant.queries
        sources = variant.sources
        citations = variant.citations
        feedback = variant.feedback
        mode = variant.mode
    }

    mutating func mirror() {
        guard versions.indices.contains(version) else { return }
        let id = versions[version].id
        versions[version] = variant
        versions[version].id = id
    }
}

struct Grounding {
    var queries: [String] = []
    var sources: [ChatSource] = []
    var citations: [ChatCitation] = []

    init(_ meta: [String: Any], offset: Int) {
        queries = meta["webSearchQueries"] as? [String] ?? []
        var position: [Int: Int] = [:]
        for (index, chunk) in (meta["groundingChunks"] as? [[String: Any]] ?? []).enumerated() {
            guard let web = chunk["web"] as? [String: Any], let uri = web["uri"] as? String else { continue }
            let title = web["title"] as? String ?? URL(string: uri)?.host ?? uri
            position[index] = offset + sources.count
            sources.append(ChatSource(url: uri, title: title, site: title))
        }
        citations = (meta["groundingSupports"] as? [[String: Any]] ?? []).compactMap { support in
            guard let text = (support["segment"] as? [String: Any])?["text"] as? String, !text.isEmpty else { return nil }
            let cited = (support["groundingChunkIndices"] as? [Int] ?? []).compactMap { position[$0] }
            return cited.isEmpty ? nil : ChatCitation(text: text, sources: cited)
        }
    }
}

@MainActor
public final class ChatEngine: ObservableObject {
    @Published public private(set) var summaries: [ChatSummary]
    @Published public private(set) var archived: [ChatSummary]
    @Published public private(set) var chat = Chat()
    @Published public private(set) var replying = false
    @Published public private(set) var action = ""
    @Published public private(set) var pendingQuestion: PendingChatQuestion?
    @Published public var failure: String?
    @Published public var mode: ChatMode = ChatMode(rawValue: UserDefaults.standard.string(forKey: "chatMode") ?? "") ?? .thinking {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "chatMode") }
    }
    public var onQuestionPresented: ((PendingChatQuestion) -> Void)?

    static let imageModel = "gemini-3.1-flash-image"
    nonisolated static let quickModel = "gemini-3.5-flash-lite"
    nonisolated static let deepModel = "gemini-4-hydrogen"
    static let thinkingHarder = "Thinking harder"
    static let routing = "You answer first and fast. When a request needs careful multi-step reasoning, math, code, planning or a long analysis, call think_harder before anything else and write nothing; a stronger model then answers. Answer everything else yourself right away."
    static let thinkHarder: [String: Any] = [
        "name": "think_harder",
        "description": "Hand this turn to a stronger reasoning model. Call it first, before any other tool and without writing anything, when the request needs careful reasoning, planning, code, math or a long answer.",
    ]
    static let searching = "Searching the web"
    static let reading = "Reading the page"
    static let creatingImage = "Creating image"
    static let askingQuestion = "Waiting for your answer"
    static let formats = """
    When it helps the answer, you may use a diagram in a ```mermaid block, math as $$...$$ or \\( ... \\), \
    or a chart as a ```chart block holding JSON like {"type":"bar|line|pie","title":"...","x":["..."],\
    "series":[{"name":"...","values":[1,2]}]}. You can search the web, and create_image makes a picture.
    """
    static let createImage: [String: Any] = [
        "name": "create_image",
        "description": "Create a picture from a description and show it to the user. Use it when the user asks for an image, drawing, photo, logo or illustration.",
        "parameters": [
            "type": "OBJECT",
            "properties": ["prompt": ["type": "STRING", "description": "A detailed description of the picture"]],
            "required": ["prompt"],
        ],
    ]
    static let askQuestion: [String: Any] = [
        "name": "ask_question",
        "description": "Ask the user 1 to 4 concise structured questions with clickable options (single or multi-select) plus free-text answer. Pauses until the user answers.",
        "parameters": [
            "type": "OBJECT",
            "properties": [
                "title": ["type": "STRING", "description": "Optional short heading shown above the questions"],
                "questions": [
                    "type": "ARRAY",
                    "description": "1 to 4 structured questions to present to the user",
                    "items": [
                        "type": "OBJECT",
                        "properties": [
                            "id": ["type": "STRING", "description": "Stable identifier for this question"],
                            "header": ["type": "STRING", "description": "Short tab label (1-2 words)"],
                            "question": ["type": "STRING", "description": "The question text"],
                            "multi_select": ["type": "BOOLEAN", "description": "Allow selecting multiple options"],
                            "options": [
                                "type": "ARRAY",
                                "items": [
                                    "type": "OBJECT",
                                    "properties": [
                                        "label": ["type": "STRING", "description": "Short option label"],
                                        "description": ["type": "STRING", "description": "Optional option explanation"],
                                    ],
                                    "required": ["label"],
                                ],
                            ],
                        ],
                        "required": ["id", "question", "options"],
                    ],
                ],
            ],
            "required": ["questions"],
        ],
    ]

    private enum QuestionResolution {
        case answered([String: ChatQuestionAnswer], String)
        case cancelled
    }

    private let turns: TurnTransport
    private let remote: () -> ContextClient?
    private let tools: ChatTools
    private let persona: () -> String
    private let attach: (() async -> [[String: Any]])?
    private let model: String?
    private let previews: PreviewClient?
    private var store: ChatStore
    private var work: Task<Void, Never>?
    private var questionContinuation: CheckedContinuation<QuestionResolution, Never>?
    public private(set) var replyID: String?
    private var pending = ""
    private var pendingThought = ""
    private var thinkingSince: Date?
    private var flushing: Task<Void, Never>?
    private var queued = false
    private var fresh = false
    private var context: ContextClient? { remote() }

    public init(folder: URL, turns: TurnTransport, tools: ChatTools, model: String? = nil, previews: PreviewClient? = nil,
                context: @escaping () -> ContextClient?, attach: (() async -> [[String: Any]])? = nil, persona: @escaping () -> String) {
        self.turns = turns
        remote = context
        self.tools = tools
        self.persona = persona
        self.attach = attach
        self.model = model
        self.previews = previews
        store = ChatStore(folder: folder)
        summaries = store.summaries
        archived = store.archived
    }

    public convenience init(account: ChatAccount, folder: URL, persona: @escaping () -> String) {
        let context = ContextClient(account: account)
        self.init(folder: folder, turns: TurnStream(account: account), tools: ContextTools(context: context),
                  previews: PreviewClient(account: account), context: { context }, persona: persona)
    }

    public func send(_ text: String, images: [Data] = [], files: [ChatFile] = []) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !images.isEmpty || !files.isEmpty else { return }
        chat.messages.append(ChatMessage(role: .user, text: text, images: images.map { $0.base64EncodedString() }, files: files))
        if chat.title.isEmpty { chat.title = String((text.isEmpty ? files.first?.name ?? "Photo" : text).prefix(60)) }
        if replying {
            queued = true
            return
        }
        answer()
    }

    public func regenerate(_ id: String) {
        guard !replying, let index = chat.messages.firstIndex(where: { $0.id == id && $0.role == .friday }) else { return }
        var message = chat.messages[index]
        if message.versions.isEmpty { message.versions = [message.variant] }
        message.show(ChatMessage(role: .friday, text: ""))
        chat.messages = Array(chat.messages[..<index]) + [message]
        start(index)
    }

    public func edit(_ id: String, to text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !replying, let index = chat.messages.firstIndex(where: { $0.id == id && $0.role == .user }) else { return }
        let message = chat.messages[index]
        guard !text.isEmpty || !message.images.isEmpty || !message.files.isEmpty else { return }
        chat.messages[index].text = text
        chat.messages = Array(chat.messages[...index])
        answer()
    }

    public func showVersion(_ id: String, _ index: Int) {
        guard let position = chat.messages.firstIndex(where: { $0.id == id }), chat.messages[position].versions.indices.contains(index),
              !(replying && id == replyID) else { return }
        chat.messages[position].show(chat.messages[position].versions[index])
        chat.messages[position].version = index
        saveCurrent()
    }

    public func rate(_ id: String, _ value: Int) {
        guard let position = chat.messages.firstIndex(where: { $0.id == id && $0.role == .friday }) else { return }
        chat.messages[position].feedback = max(-1, min(1, value))
        chat.messages[position].mirror()
        saveCurrent()
    }

    public func rename(_ id: String, _ title: String) async {
        let title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !title.isEmpty else { return }
        await change(id) { $0.title = title }
    }

    public func pin(_ id: String, _ on: Bool) async {
        await change(id) { $0.pinned = on }
    }

    public func archive(_ id: String, _ on: Bool) async {
        await change(id) { $0.archived = on }
        if on, chat.id == id, !replying { chat = Chat() }
    }

    public func search(_ query: String) -> [ChatSearchHit] {
        store.search(query)
    }

    private func answer() {
        chat.messages.append(ChatMessage(role: .friday, text: ""))
        start(chat.messages.count - 1)
    }

    private func start(_ index: Int) {
        failure = nil
        chat.messages[index].mode = mode
        replyID = chat.messages[index].id
        replying = true
        let history = chat.messages[..<index].map(content).filter { !($0["parts"] as? [Any] ?? []).isEmpty }
        let mode = mode
        work = Task { await self.reply(history, mode) }
    }

    public func stop() {
        queued = false
        cancelQuestion()
        work?.cancel()
    }

    public func newChat() {
        failure = nil
        cancelQuestion()
        if replying {
            fresh = true
            stop()
        } else {
            chat = Chat()
        }
    }

    public func submitQuestionAnswer(_ answers: [String: ChatQuestionAnswer], text: String = "") {
        finishQuestion(.answered(answers, text))
    }

    public func cancelQuestion() {
        finishQuestion(.cancelled)
    }

    private func finishQuestion(_ resolution: QuestionResolution) {
        pendingQuestion = nil
        if let continuation = questionContinuation {
            questionContinuation = nil
            continuation.resume(returning: resolution)
        }
    }

    public func open(_ id: String) async {
        guard !replying, id != chat.id else { return }
        failure = nil
        let local = store.chat(id)
        var opened = local ?? Chat()
        opened.id = id
        if local == nil, let summary = store.entries[id]?.summary {
            opened.title = summary.title
            opened.updated = summary.updated
            opened.pinned = summary.pinned
            opened.archived = summary.archived
        }
        chat = opened
        guard let remote = try? await context?.chat(id), chat.id == id, !replying else { return }
        let entry = store.entries[id]
        if entry?.dirty == true, let local {
            let merged = local.merged(with: remote)
            store.put(merged, base: remote.updated, dirty: true)
            chat = merged
            await push(merged)
        } else if local == nil || remote.updated != entry?.base {
            let adopted = remote.keepingImages(of: local)
            store.put(adopted, base: remote.updated, dirty: false)
            chat = adopted
            relist()
        }
    }

    public func record(_ messages: [ChatMessage], title: String) async {
        guard !messages.isEmpty else { return }
        var recorded = Chat()
        recorded.title = String(title.prefix(60))
        recorded.messages = messages
        recorded.updated = Date().timeIntervalSince1970
        store.put(recorded, base: nil, dirty: true)
        relist()
        if !replying { chat = recorded }
        await push(recorded)
    }

    /// Appends a Friday message to chat `id` without opening it, or starts a new chat when `id` is gone. Returns the chat id.
    public func post(_ text: String, to id: String?, title: String) async -> String {
        let message = ChatMessage(role: .friday, text: text)
        if let id, chat.id == id || store.entries[id] != nil {
            await change(id) { $0.messages.append(message) }
            return id
        }
        var created = Chat()
        created.title = String(title.prefix(60))
        created.messages = [message]
        created.updated = Date().timeIntervalSince1970
        store.put(created, base: nil, dirty: true)
        relist()
        await push(created)
        return created.id
    }

    /// Chat `id` as synced, so replies made on another device are included.
    public func latest(_ id: String) async -> Chat? {
        if let remote = try? await context?.chat(id) { return remote }
        return chat.id == id ? chat : store.chat(id)
    }

    public func delete(_ id: String) async {
        store.delete(id)
        relist()
        if chat.id == id { newChat() }
        try? await context?.delete(id)
    }

    public func refresh() async {
        guard let remote = try? await context?.chats() else { return }
        let listed = Set(remote.map(\.id))
        for summary in remote {
            let entry = store.entries[summary.id]
            if entry == nil || (entry?.dirty == false && entry?.summary != summary) { store.list(summary) }
        }
        for (id, entry) in store.entries where !listed.contains(id) {
            if entry.dirty, let unsent = store.chat(id) {
                await push(unsent)
            } else if id != chat.id {
                store.delete(id)
            }
        }
        for (id, entry) in store.entries where entry.dirty && listed.contains(id) {
            if let unsent = store.chat(id) { await push(unsent) }
        }
        relist()
    }

    private func relist() {
        summaries = store.summaries
        archived = store.archived
    }

    private func saveCurrent() {
        chat.updated = Date().timeIntervalSince1970
        store.put(chat, base: store.entries[chat.id]?.base, dirty: true)
        relist()
        guard !replying else { return }
        let saved = chat
        Task { await push(saved) }
    }

    private func change(_ id: String, _ apply: (inout Chat) -> Void) async {
        var target: Chat
        var base = store.entries[id]?.base
        if chat.id == id {
            target = chat
        } else if let local = store.chat(id) {
            target = local
        } else if let fetched = try? await context?.chat(id) {
            target = fetched
            base = base ?? fetched.updated
        } else {
            return
        }
        if chat.id == id { target = chat }
        apply(&target)
        target.updated = Date().timeIntervalSince1970
        store.put(target, base: base, dirty: true)
        if chat.id == id { chat = target }
        relist()
        if !(replying && chat.id == id) { await push(target) }
    }

    private func content(_ message: ChatMessage) -> [String: Any] {
        var parts: [[String: Any]] = message.images.map { ["inlineData": ["mimeType": "image/jpeg", "data": $0]] }
        parts += message.files.filter { !$0.data.isEmpty }.map { ["inlineData": ["mimeType": $0.mime, "data": $0.data]] }
        if !message.text.isEmpty { parts.append(["text": message.text]) }
        return ["role": message.role == .user ? "user" : "model", "parts": parts]
    }

    private func request(_ instruction: String, _ contents: [[String: Any]], _ declarations: [[String: Any]], model: String, deep: Bool) -> [String: Any] {
        var thinking: [String: Any] = ["thinkingLevel": model == Self.quickModel ? "minimal" : deep ? "high" : "low"]
        if deep { thinking["includeThoughts"] = true }
        return [
            "systemInstruction": ["parts": [["text": instruction]]],
            "contents": contents,
            "generationConfig": ["thinkingConfig": thinking],
            "tools": [["googleSearch": [String: Any]()], ["urlContext": [String: Any]()], ["functionDeclarations": declarations]],
            "toolConfig": ["includeServerSideToolInvocations": true],
        ]
    }

    private func updateReply(_ apply: (inout ChatMessage) -> Void) {
        if let index = chat.messages.lastIndex(where: { $0.id == replyID }) { apply(&chat.messages[index]) }
    }

    private func note(_ label: String) {
        action = label
        updateReply { if $0.actions.last != label { $0.actions.append(label) } }
    }

    private func write(_ piece: String, thought: Bool = false) {
        if thought { pendingThought += piece } else { pending += piece }
        guard flushing == nil else { return }
        flushing = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000)
            self?.flush()
        }
    }

    private func flush() {
        flushing?.cancel()
        flushing = nil
        let text = pending, thought = pendingThought
        pending = ""
        pendingThought = ""
        guard !text.isEmpty || !thought.isEmpty else { return }
        updateReply {
            $0.text += text
            $0.thought += thought
        }
    }

    private func receive(_ part: [String: Any]) {
        if let call = part["toolCall"] as? [String: Any] {
            note(call["toolType"] as? String == "URL_CONTEXT" ? Self.reading : Self.searching)
        }
        guard let piece = part["text"] as? String, !piece.isEmpty else { return }
        if part["thought"] as? Bool == true {
            thinkingSince = thinkingSince ?? Date()
            write(piece, thought: true)
            return
        }
        if let since = thinkingSince {
            updateReply { if $0.thoughtSeconds == nil { $0.thoughtSeconds = Date().timeIntervalSince(since) } }
        }
        action = ""
        write(piece)
    }

    private func ground(_ meta: [String: Any], over base: ChatMessage) {
        let found = Grounding(meta, offset: base.sources.count)
        if !found.queries.isEmpty, chat.messages.last(where: { $0.id == replyID })?.actions.contains(Self.searching) != true {
            note(Self.searching)
        }
        updateReply { message in
            message.queries = base.queries + found.queries.filter { !base.queries.contains($0) }
            let clean = deduplicatedSourcesAndCitations(
                sources: base.sources + found.sources,
                citations: base.citations + found.citations
            )
            message.sources = clean.sources
            message.citations = clean.citations
        }
    }

    private func createImage(_ prompt: String) async throws -> [String: Any] {
        let body: [String: Any] = [
            "contents": [["role": "user", "parts": [["text": prompt]]]],
            "generationConfig": ["responseModalities": ["TEXT", "IMAGE"]],
        ]
        var made: [String] = []
        do {
            for try await event in turns.events(model: Self.imageModel, body: try JSONSerialization.data(withJSONObject: body)) {
                guard let chunk = try JSONSerialization.jsonObject(with: event) as? [String: Any] else { continue }
                if let error = chunk["error"] as? [String: Any] { throw ChatError(error["message"] as? String ?? "The image failed") }
                let parts = ((chunk["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
                made += parts.compactMap { ($0["inlineData"] as? [String: Any])?["data"] as? String }
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            return ["status": "error", "message": error.localizedDescription]
        }
        guard !made.isEmpty else { return ["status": "error", "message": "No image came back. Tell the user and offer to try again."] }
        updateReply { $0.images += made }
        return ["status": "ok", "message": "Created \(made.count) image(s); the user sees them under your reply."]
    }

    private func askQuestion(_ arguments: [String: Any]) async -> [String: Any] {
        let rawQuestions = arguments["questions"] as? [[String: Any]] ?? []
        let parsed: [ChatQuestion] = rawQuestions.enumerated().compactMap { index, item in
            let text = (item["question"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let id = (item["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let header = item["header"] as? String ?? ""
            let multi = (item["multi_select"] as? Bool) ?? (item["multiSelect"] as? Bool) ?? false
            let rawOptions = item["options"] as? [[String: Any]] ?? []
            let options = rawOptions.compactMap { option -> ChatQuestionOption? in
                let label = (option["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty else { return nil }
                return ChatQuestionOption(label: label, description: option["description"] as? String ?? "")
            }
            return ChatQuestion(
                id: id.isEmpty ? "q\(index + 1)" : id,
                header: header,
                question: text,
                options: options,
                multiSelect: multi
            )
        }
        guard !parsed.isEmpty else {
            return ["status": "error", "message": "No valid questions were provided."]
        }
        finishQuestion(.cancelled)
        let pending = PendingChatQuestion(
            title: arguments["title"] as? String ?? "",
            questions: parsed
        )
        let resolution: QuestionResolution = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: .cancelled)
                    return
                }
                self.pendingQuestion = pending
                self.questionContinuation = continuation
                self.onQuestionPresented?(pending)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finishQuestion(.cancelled)
            }
        }
        switch resolution {
        case .cancelled:
            return ["status": "cancelled"]
        case .answered(let answers, let text):
            return [
                "status": "answered",
                "answers": answers.mapValues { ["selected": $0.selected, "text": $0.text] as [String: Any] },
                "text": text,
            ]
        }
    }

    private func reply(_ history: [[String: Any]], _ mode: ChatMode) async {
        var contents = history
        thinkingSince = nil
        do {
            let routes = model == nil && mode == .fast
            var current = model ?? mode.model
            var deep = mode == .thinking
            let declarations = await tools.declarations() + [Self.createImage, Self.askQuestion] + (routes ? [Self.thinkHarder] : [])
            let instruction = persona() + "\n\n" + Self.formats + (routes ? "\n\n" + Self.routing : "")
            if let attach, let last = contents.indices.last, contents[last]["role"] as? String == "user" {
                contents[last]["parts"] = (contents[last]["parts"] as? [[String: Any]] ?? []) + (await attach())
            }
            for _ in 0..<8 {
                let body = try JSONSerialization.data(withJSONObject: request(instruction, contents, declarations, model: current, deep: deep))
                var parts: [[String: Any]] = []
                var grounding: [String: Any] = [:]
                let base = chat.messages.last(where: { $0.id == replyID })
                for try await event in turns.events(model: current, body: body) {
                    guard let chunk = try JSONSerialization.jsonObject(with: event) as? [String: Any] else { continue }
                    if let error = chunk["error"] as? [String: Any] {
                        throw ChatError(error["message"] as? String ?? "The reply failed")
                    }
                    let candidate = (chunk["candidates"] as? [[String: Any]])?.first
                    if let meta = candidate?["groundingMetadata"] as? [String: Any], !meta.isEmpty, let base {
                        grounding.merge(meta) { _, new in new }
                        ground(grounding, over: base)
                    }
                    let new = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
                    parts += new
                    new.forEach(receive)
                }
                flush()
                guard !parts.isEmpty else { throw ChatError("Friday returned no answer") }
                contents.append(["role": "model", "parts": parts])
                let calls = parts.compactMap { $0["functionCall"] as? [String: Any] }
                if calls.isEmpty { break }
                var responses: [[String: Any]] = []
                var images: [[String: Any]] = []
                let runSequentially = calls.count == 1 || calls.contains {
                    let name = $0["name"] as? String ?? ""
                    return name == "ask_question" || (name == "think_harder" && routes)
                }
                if runSequentially {
                    for call in calls {
                        try Task.checkCancellation()
                        let name = call["name"] as? String ?? ""
                        let arguments = call["args"] as? [String: Any] ?? [:]
                        var result: [String: Any]
                        switch name {
                        case "create_image":
                            note(Self.creatingImage)
                            result = try await createImage(arguments["prompt"] as? String ?? "")
                        case "ask_question":
                            note(Self.askingQuestion)
                            result = await askQuestion(arguments)
                        case "think_harder" where routes:
                            note(Self.thinkingHarder)
                            current = Self.deepModel
                            deep = true
                            result = ["status": "ok", "message": "You are the stronger model now. Answer the user's request yourself."]
                        default:
                            note(tools.label(name, arguments))
                            result = await tools.run(name, arguments)
                        }
                        try Task.checkCancellation()
                        if let image = result.removeValue(forKey: "image") as? String {
                            images.append(["inlineData": ["mimeType": "image/jpeg", "data": image]])
                        }
                        var response: [String: Any] = ["name": name, "response": result]
                        if let id = call["id"] { response["id"] = id }
                        responses.append(["functionResponse": response])
                    }
                } else {
                    @MainActor final class Batch {
                        var entries: [([String: Any], [String: Any]?)?]
                        init(count: Int) { entries = Array(repeating: nil, count: count) }
                    }
                    let batch = Batch(count: calls.count)
                    var tasks: [Task<Void, Error>] = []
                    for (index, call) in calls.enumerated() {
                        let name = call["name"] as? String ?? ""
                        let arguments = call["args"] as? [String: Any] ?? [:]
                        let callID = call["id"]
                        note(name == "create_image" ? Self.creatingImage : tools.label(name, arguments))
                        tasks.append(Task { @MainActor in
                            try Task.checkCancellation()
                            var result: [String: Any] = name == "create_image"
                                ? try await self.createImage(arguments["prompt"] as? String ?? "")
                                : await self.tools.run(name, arguments)
                            try Task.checkCancellation()
                            let image = (result.removeValue(forKey: "image") as? String).map {
                                ["inlineData": ["mimeType": "image/jpeg", "data": $0]] as [String: Any]
                            }
                            var response: [String: Any] = ["name": name, "response": result]
                            if let callID { response["id"] = callID }
                            batch.entries[index] = (["functionResponse": response], image)
                        })
                    }
                    try await withTaskCancellationHandler {
                        do {
                            for task in tasks { try await task.value }
                        } catch {
                            tasks.forEach { $0.cancel() }
                            throw error
                        }
                    } onCancel: {
                        tasks.forEach { $0.cancel() }
                    }
                    for entry in batch.entries.compactMap({ $0 }) {
                        responses.append(entry.0)
                        if let image = entry.1 { images.append(image) }
                    }
                }
                contents.append(["role": "user", "parts": responses + images])
                action = ""
                if chat.messages.last(where: { $0.id == replyID })?.text.isEmpty == false { write("\n\n") }
            }
            flush()
            if chat.messages.last(where: { $0.id == replyID })?.answered != true { throw ChatError("Friday returned no answer") }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            failure = error.localizedDescription
        }
        finishQuestion(.cancelled)
        flush()
        let chatID = chat.id
        let messageID = replyID
        if let index = chat.messages.lastIndex(where: { $0.id == replyID }) {
            var message = chat.messages[index]
            if message.answered {
                if !message.versions.isEmpty {
                    message.versions.append(message.variant)
                    message.version = message.versions.count - 1
                }
                chat.messages[index] = message
            } else if message.versions.isEmpty {
                chat.messages.remove(at: index)
            } else {
                message.show(message.versions[message.version])
                if message.versions.count == 1 { message.versions = [] }
                chat.messages[index] = message
            }
        }
        replyID = nil
        action = ""
        replying = false
        chat.updated = Date().timeIntervalSince1970
        store.put(chat, base: store.entries[chat.id]?.base, dirty: true)
        relist()
        if let messageID { await resolve(chatID, messageID) }
        if fresh {
            fresh = false
            queued = false
            let finished = chat
            chat = Chat()
            await push(finished)
        } else if queued {
            queued = false
            answer()
        } else {
            await push(chat)
        }
    }

    private func resolve(_ chatID: String, _ messageID: String) async {
        guard let previews, let sources = (chat.id == chatID ? chat : store.chat(chatID))?
            .messages.first(where: { $0.id == messageID })?.sources, !sources.isEmpty else { return }
        let resolved = await previews.resolve(sources)
        guard var latest = chat.id == chatID ? chat : store.chat(chatID),
              let index = latest.messages.firstIndex(where: { $0.id == messageID }),
              latest.messages[index].sources == sources else { return }
        let clean = deduplicatedSourcesAndCitations(sources: resolved, citations: latest.messages[index].citations)
        guard clean.sources != latest.messages[index].sources || clean.citations != latest.messages[index].citations else { return }
        latest.messages[index].sources = clean.sources
        latest.messages[index].citations = clean.citations
        latest.messages[index].mirror()
        latest.updated = Date().timeIntervalSince1970
        store.put(latest, base: store.entries[chatID]?.base, dirty: true)
        if chat.id == chatID { chat = latest }
        relist()
    }

    private func push(_ unsent: Chat) async {
        guard let context else { return }
        var unsent = unsent
        for _ in 0..<2 {
            do {
                try await context.save(unsent, base: store.entries[unsent.id]?.base)
                if store.chat(unsent.id) == unsent { store.put(unsent, base: unsent.updated, dirty: false) }
                break
            } catch let conflict as ContextClient.Conflict {
                unsent = unsent.merged(with: conflict.stored)
                unsent.updated = Date().timeIntervalSince1970
                store.put(unsent, base: conflict.stored.updated, dirty: true)
                if chat.id == unsent.id, !replying { chat = unsent }
            } catch {
                break
            }
        }
        relist()
    }
}
