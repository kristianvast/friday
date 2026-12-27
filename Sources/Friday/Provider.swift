import Combine
import Foundation

@MainActor
final class Provider: ObservableObject {
    static let shared = Provider()

    enum Backend: String, Codable, CaseIterable, Identifiable, Sendable {
        case cloud
        case gemini
        case openai
        case omoChatGPT
        case openrouter
        case anthropic
        case omoClaude
        case custom

        var id: String { rawValue }

        var title: String {
            switch self {
            case .cloud: return "Friday Cloud"
            case .gemini: return "Gemini API"
            case .openai: return "OpenAI"
            case .omoChatGPT: return "ChatGPT (from omo)"
            case .openrouter: return "OpenRouter"
            case .anthropic: return "Anthropic"
            case .omoClaude: return "Claude (from omo)"
            case .custom: return "Custom API"
            }
        }

        var defaultChatModel: String {
            switch self {
            case .cloud, .gemini: return Config.workerModel
            case .openai: return "gpt-4.1"
            case .omoChatGPT: return Config.omoChatGPTModel
            case .openrouter: return "google/gemini-2.5-pro"
            case .anthropic: return "claude-sonnet-4-5"
            case .omoClaude: return Config.omoClaudeModel
            case .custom: return ""
            }
        }

        var defaultFastModel: String {
            switch self {
            case .cloud, .gemini: return Config.memoryModel
            case .openai: return "gpt-4.1-mini"
            case .omoChatGPT: return Config.omoChatGPTFastModel
            case .openrouter: return "google/gemini-2.5-flash"
            case .anthropic: return "claude-haiku-4-5"
            case .omoClaude: return Config.omoClaudeFastModel
            case .custom: return ""
            }
        }

        var keyPlaceholder: String {
            switch self {
            case .cloud, .omoChatGPT, .omoClaude: return ""
            case .gemini: return "AIza..."
            case .openai: return "sk-..."
            case .openrouter: return "sk-or-..."
            case .anthropic: return "sk-ant-..."
            case .custom: return "API key (optional for localhost)"
            }
        }

        var keyHint: String {
            switch self {
            case .cloud: return ""
            case .gemini: return "Google AI Studio key — supports voice, chat, screen control, and writing."
            case .openai: return "OpenAI API key — powers voice, chat, writing, memory, web search, and screen control."
            case .omoChatGPT: return "Uses your ChatGPT sign-in from omo. Voice uses on-device speech unless a Gemini key is set."
            case .openrouter: return "OpenRouter API key — powers chat, writing, and memory across models. Voice uses on-device speech."
            case .anthropic: return "Anthropic API key — powers chat, writing, and memory. Voice uses on-device speech."
            case .omoClaude: return "Uses your Claude sign-in from omo. Text only; function calling isn’t available. Voice uses on-device speech unless a Gemini key is set."
            case .custom: return "Any OpenAI-compatible endpoint (Ollama, LiteLLM, vLLM, etc.). Voice uses on-device speech."
            }
        }

        var usesOmoSignIn: Bool { self == .omoChatGPT || self == .omoClaude }

        var isAvailable: Bool {
            switch self {
            case .omoChatGPT: return OmoAuth.chatGPT != nil
            case .omoClaude: return OmoAuth.claudeConfig != nil
            default: return true
            }
        }
    }

    struct Settings: Codable, Equatable, Sendable {
        var backend: Backend = .cloud
        var geminiKey: String = ""
        var textKey: String = ""
        var baseURL: String = ""
        var chatModel: String = ""
        var fastModel: String = ""
        var liveModel: String = ""
    }

    struct Snapshot: Sendable {
        let backend: Backend
        let geminiKey: String
        let textKey: String
        let baseURL: String
        let chatModel: String
        let fastModel: String
        let liveModel: String
        let geminiBase: String
        let geminiLiveBase: String
        let openaiBase: String
        let openrouterBase: String
        let anthropicBase: String
        var endpoint: Endpoint?
    }

    @Published var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            save()
        }
    }

    private let file: URL
    private let env: [String: String]
    private let omoGoogleKey: String
    struct Endpoint: Sendable {
        let owner: String
        let url: URL
        let model: String
        let visionURL: URL?
        let visionModel: String?
    }

    @Published private(set) var endpoint: Endpoint?

    func clearEndpoint(owner: String) {
        if endpoint?.owner == owner { endpoint = nil }
    }

    func setEndpoint(_ input: JSON, owner: String) -> JSON {
        guard endpoint == nil || endpoint?.owner == owner else { return ["error": "Another extension owns the model endpoint."] }
        if Set(input.keys).isSubset(of: ["op", "lease"]) { clearEndpoint(owner: owner); return [:] }
        func address(_ key: String) -> URL? {
            guard let raw = input[key] as? String, let url = Self.normalizedChatURL(raw), Self.isLoopback(url),
                  url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
            return url
        }
        let vision = address("visionURL"), visionModel = input["visionModel"] as? String
        guard let url = address("url"), let model = input["model"] as? String, !model.isEmpty,
              input["visionURL"] == nil || vision != nil,
              input["visionModel"] == nil || (vision != nil && visionModel?.isEmpty == false) else {
            return ["error": "Supply a model and HTTP loopback endpoint (and optionally a vision endpoint)."]
        }
        endpoint = Endpoint(owner: owner, url: url, model: model, visionURL: vision, visionModel: visionModel)
        return [:]
    }
    var geminiBase = "https://generativelanguage.googleapis.com"
    var geminiLiveBase = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
    var openaiBase = "https://api.openai.com/v1"
    var openrouterBase = "https://openrouter.ai/api/v1"
    var anthropicBase = "https://api.anthropic.com/v1"

    init(file: URL = Config.home.appendingPathComponent("provider.json"),
         env: [String: String] = ProcessInfo.processInfo.environment, omoGoogleKey: String? = OmoAuth.googleKey) {
        self.file = file
        self.env = env
        self.omoGoogleKey = omoGoogleKey ?? ""
        if let data = try? Data(contentsOf: file),
           let decoded = try? JSONDecoder().decode(Settings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = Self.defaultFromEnv(env, omoGoogleKey: omoGoogleKey)
        }
    }

    private static func defaultFromEnv(_ env: [String: String], omoGoogleKey: String?) -> Settings {
        guard !Account.shared.isSignedIn else { return Settings() }
        if omoGoogleKey != nil { return Settings(backend: .gemini) }
        let candidates: [(String, Backend)] = [
            ("GEMINI_API_KEY", .gemini),
            ("OPENROUTER_API_KEY", .openrouter),
            ("OPENAI_API_KEY", .openai),
            ("ANTHROPIC_API_KEY", .anthropic),
        ]
        for (envKey, backend) in candidates {
            if let key = env[envKey]?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
                return Settings(backend: backend)
            }
        }
        return Settings()
    }

    var backend: Backend { settings.backend }
    var usesLocal: Bool { endpoint != nil }
    var usesSpeechSession: Bool {
        usesLocal || (effectiveGeminiKey.isEmpty && (backend.usesOmoSignIn || [.custom, .openrouter, .anthropic].contains(backend)))
    }
    var usesCloud: Bool { !usesLocal && settings.backend == .cloud }

    var effectiveGeminiKey: String {
        let saved = settings.geminiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !saved.isEmpty { return saved }
        let fromEnv = env["GEMINI_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return fromEnv.isEmpty ? omoGoogleKey : fromEnv
    }

    var effectiveTextKey: String {
        if backend.usesOmoSignIn { return "" }
        let saved = settings.textKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !saved.isEmpty { return saved }
        let envKey: String
        switch settings.backend {
        case .openai, .custom: envKey = "OPENAI_API_KEY"
        case .openrouter: envKey = "OPENROUTER_API_KEY"
        case .anthropic: envKey = "ANTHROPIC_API_KEY"
        case .cloud, .gemini, .omoChatGPT, .omoClaude: return ""
        }
        return env[envKey]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var liveModelName: String {
        let custom = settings.liveModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? Config.liveModel : custom
    }

    var usesOwnKeyReady: Bool {
        switch settings.backend {
        case .cloud:
            return false
        case .gemini:
            return !effectiveGeminiKey.isEmpty
        case .omoChatGPT, .omoClaude:
            return backend.isAvailable
        case .openai, .openrouter, .anthropic:
            return !effectiveTextKey.isEmpty
        case .custom:
            guard let url = Self.normalizedChatURL(settings.baseURL),
                  !settings.chatModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return Self.isLoopback(url) || !effectiveTextKey.isEmpty
        }
    }

    var isReady: Bool {
        if usesLocal { return true }
        if usesCloud { return Config.signedIn && !Account.shared.waitlisted }
        return usesOwnKeyReady
    }

    var canTalk: Bool {
        if usesLocal { return true }
        if usesCloud { return Config.signedIn && !Account.shared.waitlisted }
        if usesOpenAIVoice { return true }
        if usesSpeechSession { return usesOwnKeyReady }
        return !effectiveGeminiKey.isEmpty
    }

    var usesOpenAIVoice: Bool {
        !usesLocal && settings.backend == .openai && !effectiveTextKey.isEmpty && effectiveGeminiKey.isEmpty
    }

    var canUseComputerUse: Bool { !usesLocal && (usesCloud ? isReady : usesOpenAIDrive || !effectiveGeminiKey.isEmpty) }

    var usesOpenAIDrive: Bool { usesOpenAIVoice }

    nonisolated static let openAIDriveModel = "gpt-5.4-mini"

    nonisolated static let openAISearchModel = "gpt-5-nano"

    nonisolated static func webSearch(_ query: String, snapshot: Snapshot, session: URLSession = .shared) async throws -> JSON {
        guard snapshot.backend == .openai, !snapshot.textKey.isEmpty else { throw FridayError("Web search needs your OpenAI API key in Account settings.") }
        guard let url = URL(string: snapshot.openaiBase + "/responses") else { throw FridayError("Invalid OpenAI URL") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(snapshot.textKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = encodeJSON([
            "model": openAISearchModel,
            "reasoning": ["effort": "low"],
            "tools": [["type": "web_search"]],
            "instructions": Prompts.webSearch,
            "input": query,
        ])
        let (data, response) = try await session.data(for: request)
        try checkHTTP(response, data, service: "OpenAI")
        guard let reply = decodeJSON(data) else {
            throw FridayError("OpenAI returned an unreadable search reply")
        }
        var answer = ""
        var sources: [String] = []
        for item in (reply["output"] as? [JSON]) ?? [] where (item["type"] as? String) == "message" {
            for content in (item["content"] as? [JSON]) ?? [] {
                answer += (content["text"] as? String) ?? ""
                for note in (content["annotations"] as? [JSON]) ?? [] {
                    if let link = note["url"] as? String, !sources.contains(link) { sources.append(link) }
                }
            }
        }
        answer = answer.replacingOccurrences(of: #"\s*\(\[[^\]]*\]\([^)]*\)\)"#, with: "", options: .regularExpression)
        guard !answer.isEmpty else { throw FridayError("The web search found nothing.") }
        return ["ok": true, "answer": answer, "sources": Array(sources.prefix(5))]
    }

    var statusTitle: String {
        if usesLocal { return "Local (Incognito)" }
        if settings.backend == .cloud {
            guard Config.signedIn else { return "Not Signed In" }
            return Config.usingCustomGateway ? "Custom Gateway" : "Friday Account"
        }
        return settings.backend.title
    }

    var statusSubtitle: String {
        if let endpoint { return "\(endpoint.model) at \(endpoint.url.absoluteString)" }
        switch settings.backend {
        case .cloud:
            if Config.signedIn {
                if Account.shared.waitlisted { return "On the Friday Cloud waitlist — or add your own API key in Account." }
                return Account.shared.email ?? "Signed in to Friday Cloud"
            }
            return "Sign in to Friday Cloud or add your own API key."
        case .gemini:
            return usesOwnKeyReady ? "Using your Gemini API key directly" : "Add your Gemini API key in Account."
        case .openai, .openrouter, .anthropic, .custom, .omoChatGPT, .omoClaude:
            if !usesOwnKeyReady {
                return backend.usesOmoSignIn ? "Sign in with omo to use \(backend.title)." : "Finish \(backend.title) setup in Account."
            }
            let model = Self.resolveModel(Config.workerModel, snapshot: snapshot())
            if usesOpenAIVoice { return "\(model) · Voice via \(RealtimeSession.modelName(settings.liveModel))" }
            if usesSpeechSession { return "\(model) · On-device speech" }
            return "\(model) · Voice via Gemini key"
        }
    }

    func snapshot() -> Snapshot {
        Snapshot(
            backend: usesLocal ? .custom : settings.backend,
            geminiKey: usesLocal ? "" : effectiveGeminiKey,
            textKey: usesLocal ? "" : effectiveTextKey,
            baseURL: endpoint?.url.absoluteString ?? settings.baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            chatModel: endpoint?.model ?? settings.chatModel.trimmingCharacters(in: .whitespacesAndNewlines),
            fastModel: endpoint?.model ?? settings.fastModel.trimmingCharacters(in: .whitespacesAndNewlines),
            liveModel: liveModelName,
            geminiBase: geminiBase,
            geminiLiveBase: geminiLiveBase,
            openaiBase: openaiBase,
            openrouterBase: openrouterBase,
            anthropicBase: anthropicBase,
            endpoint: endpoint
        )
    }

    func liveRequest() async throws -> URLRequest {
        if usesCloud { return try await Account.shared.liveRequest() }
        let key = effectiveGeminiKey
        guard !key.isEmpty else {
            throw FridayError("Voice needs Friday Cloud or a Gemini API key in Account settings.")
        }
        guard var components = URLComponents(string: geminiLiveBase) else {
            throw FridayError("Invalid Gemini Live endpoint")
        }
        components.queryItems = [URLQueryItem(name: "key", value: key)]
        guard let url = components.url else { throw FridayError("Invalid Gemini Live endpoint") }
        return URLRequest(url: url)
    }

    func realtimeRequest(model: String) throws -> URLRequest {
        let key = effectiveTextKey
        guard !key.isEmpty else { throw FridayError("Voice needs your OpenAI API key in Account settings.") }
        var components = URLComponents(string: openaiBase.replacingOccurrences(of: "https://", with: "wss://") + "/realtime")
        components?.queryItems = [URLQueryItem(name: "model", value: model)]
        guard let url = components?.url else { throw FridayError("Invalid OpenAI Realtime endpoint") }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    func testConnection() async throws -> String {
        let snap = snapshot()
        if snap.backend == .cloud {
            _ = try await Account.shared.idToken()
            let data = try await Account.shared.request("access", timeout: 20)
            let access = decodeJSON(data)?["access"] as? String ?? "unknown"
            return access == "approved" ? "Connected to \(Config.gatewayURL?.host ?? "gateway")" : "Signed in (waitlisted)"
        }
        let body: JSON = [
            "contents": [["role": "user", "parts": [["text": "Reply with OK"]]]],
            "generationConfig": ["maxOutputTokens": 16],
        ]
        let reply = try await Self.generate(snapshot: snap, model: Config.memoryModel, body: body, timeout: 30)
        let text = Vertex.text(of: Vertex.content(of: reply)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw FridayError("Connected, but received an empty reply.") }
        return "Connected (\(Self.resolveModel(Config.memoryModel, snapshot: snap)))"
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(settings)
            if !FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) {
                Log.write("provider: could not write \(file.lastPathComponent)")
            }
        } catch {
            Log.write("provider: save failed: \(error.localizedDescription)")
        }
    }

    private nonisolated static func isLoopback(_ url: URL) -> Bool {
        url.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(url.host ?? "")
    }

    nonisolated static func isFastModel(_ logical: String) -> Bool {
        logical == Config.memoryModel || logical == Config.writerModel
    }

    nonisolated static func resolveModel(_ logical: String, snapshot: Snapshot) -> String {
        switch snapshot.backend {
        case .cloud, .gemini:
            if isFastModel(logical) { return snapshot.fastModel.isEmpty ? logical : snapshot.fastModel }
            if logical == "gemini-nano-banana-3" { return logical }
            return snapshot.chatModel.isEmpty ? logical : snapshot.chatModel
        case .openai, .openrouter, .anthropic, .omoChatGPT, .omoClaude:
            if snapshot.backend == .openai, logical == openAIDriveModel { return logical }
            if isFastModel(logical) {
                return snapshot.fastModel.isEmpty ? snapshot.backend.defaultFastModel : snapshot.fastModel
            }
            return snapshot.chatModel.isEmpty ? snapshot.backend.defaultChatModel : snapshot.chatModel
        case .custom:
            if isFastModel(logical), !snapshot.fastModel.isEmpty { return snapshot.fastModel }
            return snapshot.chatModel
        }
    }

    nonisolated static func needsGeminiOnly(_ logical: String, body: JSON) -> Bool {
        if logical == "gemini-nano-banana-3" { return true }
        if let tools = body["tools"] as? [JSON], tools.contains(where: { $0["computerUse"] != nil }) { return true }
        return false
    }

    nonisolated static func normalizedChatURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = Config.validServiceURL(trimmed) else { return nil }
        var text = url.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix("/chat/completions") { return URL(string: text) }
        return URL(string: text + "/chat/completions")
    }

    nonisolated static func generate(snapshot: Snapshot, model: String, body: JSON, timeout: Double = 120,
                                     session: URLSession = .shared) async throws -> JSON {
        if snapshot.endpoint != nil, needsGeminiOnly(model, body: body) {
            throw FridayError("This feature is not available in local mode.")
        }
        if needsGeminiOnly(model, body: body), snapshot.backend != .cloud, snapshot.backend != .gemini {
            guard !snapshot.geminiKey.isEmpty else {
                throw FridayError("This feature requires Friday Cloud or a Gemini API key in Account settings.")
            }
            return try await geminiGenerate(snapshot: snapshot, model: model, body: body, timeout: timeout, session: session)
        }
        switch snapshot.backend {
        case .cloud:
            let data = try await Account.shared.request("generate", body: encodeJSON(["model": model, "body": body]), timeout: timeout)
            guard let reply = decodeJSON(data) else { throw FridayError("Friday gateway returned an unreadable reply") }
            return reply
        case .gemini:
            return try await geminiGenerate(snapshot: snapshot, model: model, body: body, timeout: timeout, session: session)
        case .openai, .openrouter, .custom:
            return try await openAIGenerate(snapshot: snapshot, model: model, body: body, timeout: timeout, session: session)
        case .anthropic:
            return try await anthropicGenerate(snapshot: snapshot, model: model, body: body, timeout: timeout, session: session)
        case .omoClaude:
            return try await OmoClaude.generate(model: resolveModel(model, snapshot: snapshot), body: body, timeout: timeout)
        case .omoChatGPT:
            var parts: [JSON] = []
            var usage: JSON?
            for try await data in omoChatGPTStream(snapshot: snapshot, model: model, body: body, timeout: timeout, session: session) {
                guard let chunk = decodeJSON(data) else { continue }
                for part in Vertex.content(of: chunk)?["parts"] as? [JSON] ?? [] {
                    if let text = part["text"] as? String, let previous = parts.last?["text"] as? String {
                        parts[parts.count - 1]["text"] = previous + text
                    } else { parts.append(part) }
                }
                if let counts = chunk["usageMetadata"] as? JSON { usage = counts }
            }
            var reply = OmoChatGPT.Events.reply(parts)
            reply["usageMetadata"] = usage
            return reply
        }
    }

    nonisolated static func streamEvents(snapshot: Snapshot, model: String, body: JSON, timeout: Double = 120,
                                         session: URLSession = .shared) -> AsyncThrowingStream<Data, Error> {
        if snapshot.endpoint != nil, needsGeminiOnly(model, body: body) {
            return failingStream(FridayError("This feature is not available in local mode."))
        }
        if needsGeminiOnly(model, body: body), snapshot.backend != .cloud, snapshot.backend != .gemini {
            if snapshot.geminiKey.isEmpty {
                return failingStream(FridayError("This feature requires Friday Cloud or a Gemini API key in Account settings."))
            }
            return geminiStream(snapshot: snapshot, model: model, body: body, timeout: timeout, session: session)
        }
        switch snapshot.backend {
        case .cloud:
            return failingStream(FridayError("Use Account/TurnStream for Friday Cloud"))
        case .gemini:
            return geminiStream(snapshot: snapshot, model: model, body: body, timeout: timeout, session: session)
        case .openai, .openrouter, .custom:
            return openAIStream(snapshot: snapshot, model: model, body: body, timeout: timeout, session: session)
        case .anthropic:
            return anthropicStream(snapshot: snapshot, model: model, body: body, timeout: timeout, session: session)
        case .omoChatGPT:
            return omoChatGPTStream(snapshot: snapshot, model: model, body: body, timeout: timeout, session: session)
        case .omoClaude:
            return AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        let reply = try await OmoClaude.generate(model: resolveModel(model, snapshot: snapshot), body: body, timeout: timeout)
                        continuation.yield(encodeJSON(reply))
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }

    private nonisolated static func failingStream(_ error: Error) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { $0.finish(throwing: error) }
    }

    private nonisolated static func omoChatGPTStream(snapshot: Snapshot, model: String, body: JSON, timeout: Double,
                                                    session: URLSession) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let auth = try await OmoAuth.chatGPTCredentials()
                    var request = URLRequest(url: Config.omoChatGPTURL)
                    request.httpMethod = "POST"
                    request.timeoutInterval = timeout
                    request.setValue("Bearer \(auth.access)", forHTTPHeaderField: "Authorization")
                    request.setValue(auth.accountID, forHTTPHeaderField: "chatgpt-account-id")
                    request.setValue("responses=experimental", forHTTPHeaderField: "OpenAI-Beta")
                    request.setValue("codex_cli_rs", forHTTPHeaderField: "originator")
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.httpBody = encodeJSON(OmoChatGPT.requestBody(model: resolveModel(model, snapshot: snapshot), gemini: body))
                    let (bytes, response) = try await session.bytes(for: request)
                    try await checkStreamHTTP(response, bytes, service: snapshot.backend.title)
                    var events = OmoChatGPT.Events()
                    for try await line in bytes.lines {
                        if let chunk = try events.parse(line) { continuation.yield(encodeJSON(chunk)) }
                        if events.completed { break }
                    }
                    guard events.completed else { throw FridayError("ChatGPT stream ended before completion.") }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private nonisolated static func geminiRequest(snapshot: Snapshot, model: String, method: String, body: JSON,
                                                  timeout: Double) throws -> URLRequest {
        guard !snapshot.geminiKey.isEmpty else { throw FridayError("Add a Gemini API key in Account settings.") }
        let resolved = resolveModel(model, snapshot: snapshot)
        guard let url = URL(string: "\(snapshot.geminiBase)/v1beta/models/\(resolved):\(method)") else {
            throw FridayError("Invalid Gemini endpoint")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue(snapshot.geminiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = encodeJSON(body)
        return request
    }

    private nonisolated static func geminiGenerate(snapshot: Snapshot, model: String, body: JSON, timeout: Double,
                                                   session: URLSession) async throws -> JSON {
        let request = try geminiRequest(snapshot: snapshot, model: model, method: "generateContent", body: body, timeout: timeout)
        let (data, response) = try await session.data(for: request)
        try checkHTTP(response, data, service: "Gemini")
        guard let reply = decodeJSON(data) else { throw FridayError("Gemini returned an unreadable reply") }
        if let err = reply["error"] as? JSON {
            throw FridayError(err["message"] as? String ?? "Gemini request failed")
        }
        return reply
    }

    private nonisolated static func geminiStream(snapshot: Snapshot, model: String, body: JSON, timeout: Double,
                                                 session: URLSession) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try geminiRequest(snapshot: snapshot, model: model, method: "streamGenerateContent?alt=sse",
                                                    body: body, timeout: timeout)
                    let (bytes, response) = try await session.bytes(for: request)
                    try await checkStreamHTTP(response, bytes, service: "Gemini")
                    for try await line in bytes.lines where line.hasPrefix("data:") {
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if !payload.isEmpty { continuation.yield(Data(payload.utf8)) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    nonisolated static func normalizeSchema(_ value: Any) -> Any {
        if let dict = value as? JSON {
            var out: JSON = [:]
            for (k, v) in dict {
                if k == "type", let s = v as? String {
                    out[k] = s.lowercased()
                } else {
                    out[k] = normalizeSchema(v)
                }
            }
            return out
        }
        if let array = value as? [Any] {
            return array.map(normalizeSchema)
        }
        return value
    }

    nonisolated static func openAIRequestBody(model: String, gemini: JSON, stream: Bool) -> JSON {
        var messages: [JSON] = []
        if let sysParts = (gemini["systemInstruction"] as? JSON)?["parts"] as? [JSON] {
            let sys = sysParts.compactMap { $0["text"] as? String }.joined(separator: "\n")
            if !sys.isEmpty { messages.append(["role": "system", "content": sys]) }
        }
        var callSeq = 0
        for content in (gemini["contents"] as? [JSON]) ?? [] {
            let role = (content["role"] as? String) ?? "user"
            let parts = (content["parts"] as? [JSON]) ?? []
            if role == "model" {
                let text = parts.filter { ($0["thought"] as? Bool) != true }
                    .compactMap { $0["text"] as? String }.joined()
                let calls = parts.compactMap { $0["functionCall"] as? JSON }
                var msg: JSON = ["role": "assistant"]
                if !text.isEmpty { msg["content"] = text }
                else if calls.isEmpty { msg["content"] = "" }
                if !calls.isEmpty {
                    msg["tool_calls"] = calls.map { call -> JSON in
                        callSeq += 1
                        let name = (call["name"] as? String) ?? ""
                        let id = (call["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "call_\(callSeq)_\(name)"
                        let args = call["args"] ?? JSON()
                        let argsStr = String(decoding: encodeJSON(args), as: UTF8.self)
                        return ["id": id, "type": "function", "function": ["name": name, "arguments": argsStr]]
                    }
                }
                messages.append(msg)
            } else {
                let responses = parts.compactMap { $0["functionResponse"] as? JSON }
                if !responses.isEmpty {
                    var pictures: [JSON] = []
                    for resp in responses {
                        let name = (resp["name"] as? String) ?? ""
                        let id = (resp["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "call_\(name)"
                        let payload = resp["response"] ?? JSON()
                        let text = String(decoding: encodeJSON(payload), as: UTF8.self)
                        messages.append(["role": "tool", "tool_call_id": id, "content": text])
                        for part in (resp["parts"] as? [JSON]) ?? [] {
                            guard let inline = part["inlineData"] as? JSON, let mime = inline["mimeType"] as? String,
                                  mime.hasPrefix("image/"), let data = inline["data"] as? String else { continue }
                            pictures.append(["type": "image_url", "image_url": ["url": "data:\(mime);base64,\(data)"]])
                        }
                    }
                    if !pictures.isEmpty {
                        messages.append(["role": "user", "content": [["type": "text", "text": "Screenshot after that action:"]] + pictures])
                    }
                    continue
                }
                var items: [JSON] = []
                for part in parts {
                    if let text = part["text"] as? String, !text.isEmpty {
                        items.append(["type": "text", "text": text])
                    } else if let inline = part["inlineData"] as? JSON,
                              let mime = inline["mimeType"] as? String,
                              let data = inline["data"] as? String {
                        if mime.hasPrefix("image/") {
                            items.append(["type": "image_url", "image_url": ["url": "data:\(mime);base64,\(data)"]])
                        } else {
                            items.append(["type": "text", "text": "[Attached \(mime) file]"])
                        }
                    }
                }
                if items.count == 1, let single = items[0]["text"] as? String {
                    messages.append(["role": "user", "content": single])
                } else if !items.isEmpty {
                    messages.append(["role": "user", "content": items])
                }
            }
        }
        var req: JSON = ["model": model, "messages": messages]
        if stream { req["stream"] = true }
        let declarations = ((gemini["tools"] as? [JSON]) ?? [])
            .flatMap { ($0["functionDeclarations"] as? [JSON]) ?? [] }
        if !declarations.isEmpty {
            req["tools"] = declarations.map { decl -> JSON in
                var fn: JSON = ["name": decl["name"] ?? ""]
                if let desc = decl["description"] as? String { fn["description"] = desc }
                if let params = decl["parameters"] { fn["parameters"] = normalizeSchema(params) }
                else { fn["parameters"] = ["type": "object", "properties": JSON()] }
                return ["type": "function", "function": fn]
            }
        }
        let effort = reasoningEffort(model)
        if let gen = gemini["generationConfig"] as? JSON {
            if gen["responseMimeType"] as? String == "application/json" {
                req["response_format"] = ["type": "json_object"]
            }
            if let max = gen["maxOutputTokens"] as? Int { req[effort == nil ? "max_tokens" : "max_completion_tokens"] = max }
        }
        if let effort { req["reasoning_effort"] = effort }
        return req
    }

    nonisolated static func reasoningEffort(_ model: String) -> String? {
        guard model.hasPrefix("gpt-5") else { return nil }
        let point = model.dropFirst(5)
        return point.hasPrefix(".") && !point.hasPrefix(".0") ? "none" : "minimal"
    }

    nonisolated static func openAIResponseToGemini(_ reply: JSON) throws -> JSON {
        if let err = reply["error"] as? JSON {
            throw FridayError(err["message"] as? String ?? "API request failed")
        }
        let message = ((reply["choices"] as? [JSON])?.first?["message"] as? JSON) ?? [:]
        var parts: [JSON] = []
        if let reasoning = (message["reasoning_content"] as? String) ?? (message["reasoning"] as? String), !reasoning.isEmpty {
            parts.append(["text": reasoning, "thought": true])
        }
        var filter = OpenAIContent()
        let text = filter.push(message["content"] as? String ?? "") + filter.finish()
        if !text.isEmpty { parts.append(["text": text]) }
        let toolCalls = (message["tool_calls"] as? [JSON]) ?? []
        if toolCalls.isEmpty { parts += OpenAIContent.calls(filter.markup) }
        for call in toolCalls {
            let fn = (call["function"] as? JSON) ?? [:]
            let name = (fn["name"] as? String) ?? ""
            let id = (call["id"] as? String) ?? UUID().uuidString
            let rawArgs = (fn["arguments"] as? String) ?? "{}"
            let args = decodeJSON(Data(rawArgs.utf8)) ?? [:]
            parts.append(["functionCall": ["id": id, "name": name, "args": args]])
        }
        return ["candidates": [["content": ["role": "model", "parts": parts]]]]
    }

    private nonisolated static func openAIRequest(snapshot: Snapshot, model: String, body: JSON, stream: Bool,
                                                  timeout: Double) throws -> URLRequest {
        var resolved = resolveModel(model, snapshot: snapshot)
        var payload = openAIRequestBody(model: resolved, gemini: body, stream: stream)
        let hasImages = snapshot.endpoint?.visionURL != nil && (payload["messages"] as? [JSON] ?? []).contains { message in
            (message["content"] as? [JSON] ?? []).contains { $0["type"] as? String == "image_url" }
        }
        let vision = hasImages ? snapshot.endpoint?.visionURL : nil
        if vision != nil, let model = snapshot.endpoint?.visionModel { resolved = model; payload["model"] = model }
        guard !resolved.isEmpty else { throw FridayError("Set a model name in Account settings.") }
        let url: URL
        switch snapshot.backend {
        case .openai:
            guard let u = normalizedChatURL(snapshot.openaiBase) else { throw FridayError("Invalid OpenAI URL") }
            url = u
        case .openrouter:
            guard let u = normalizedChatURL(snapshot.openrouterBase) else { throw FridayError("Invalid OpenRouter URL") }
            url = u
        case .custom:
            guard let u = vision ?? normalizedChatURL(snapshot.baseURL) else { throw FridayError("Set a valid base URL in Account settings.") }
            url = u
        default:
            throw FridayError("Unsupported OpenAI backend")
        }
        guard isLoopback(url) || !snapshot.textKey.isEmpty else {
            throw FridayError("Add your \(snapshot.backend.title) API key in Account settings.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !snapshot.textKey.isEmpty {
            request.setValue("Bearer \(snapshot.textKey)", forHTTPHeaderField: "Authorization")
        }
        if snapshot.backend == .openrouter {
            request.setValue("https://friday.vastveit.dev", forHTTPHeaderField: "HTTP-Referer")
            request.setValue("Friday", forHTTPHeaderField: "X-Title")
        }
        if snapshot.endpoint != nil { payload["chat_template_kwargs"] = ["enable_thinking": false] }
        if snapshot.backend == .openai, ((body["tools"] as? [JSON]) ?? []).contains(where: { $0["googleSearch"] != nil }) {
            let search: JSON = ["type": "function", "function": ["name": "web_search", "description": Tools.webSearch["description"] ?? "",
                                                                  "parameters": normalizeSchema(Tools.webSearch["parameters"] ?? JSON())]]
            payload["tools"] = ((payload["tools"] as? [JSON]) ?? []) + [search]
        }
        request.httpBody = encodeJSON(payload)
        return request
    }

    private nonisolated static func openAIGenerate(snapshot: Snapshot, model: String, body: JSON, timeout: Double,
                                                   session: URLSession) async throws -> JSON {
        let request = try openAIRequest(snapshot: snapshot, model: model, body: body, stream: false, timeout: timeout)
        let (data, response) = try await session.data(for: request)
        try checkHTTP(response, data, service: snapshot.backend.title)
        guard let reply = decodeJSON(data) else { throw FridayError("\(snapshot.backend.title) returned an unreadable reply") }
        return try openAIResponseToGemini(reply)
    }

    private nonisolated static func openAIStream(snapshot: Snapshot, model: String, body: JSON, timeout: Double,
                                                 session: URLSession) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try openAIRequest(snapshot: snapshot, model: model, body: body, stream: true, timeout: timeout)
                    let (bytes, response) = try await session.bytes(for: request)
                    try await checkStreamHTTP(response, bytes, service: snapshot.backend.title)
                    var filter = OpenAIContent()
                    var toolBuffers: [Int: (id: String, name: String, args: String)] = [:]
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard let chunk = decodeJSON(Data(payload.utf8)) else { continue }
                        if let err = chunk["error"] as? JSON {
                            throw FridayError(err["message"] as? String ?? "\(snapshot.backend.title) stream failed")
                        }
                        guard let choice = (chunk["choices"] as? [JSON])?.first,
                              let delta = choice["delta"] as? JSON else { continue }
                        var parts: [JSON] = []
                        if let reasoning = (delta["reasoning_content"] as? String) ?? (delta["reasoning"] as? String),
                           !reasoning.isEmpty {
                            parts.append(["text": reasoning, "thought": true])
                        }
                        if let text = delta["content"] as? String, !text.isEmpty {
                            let visible = filter.push(text)
                            if !visible.isEmpty { parts.append(["text": visible]) }
                        }
                        for tc in (delta["tool_calls"] as? [JSON]) ?? [] {
                            let idx = (tc["index"] as? Int) ?? 0
                            var entry = toolBuffers[idx] ?? (id: "", name: "", args: "")
                            if let id = tc["id"] as? String, !id.isEmpty { entry.id = id }
                            if let fn = tc["function"] as? JSON {
                                if let name = fn["name"] as? String, !name.isEmpty { entry.name += name }
                                if let args = fn["arguments"] as? String { entry.args += args }
                            }
                            toolBuffers[idx] = entry
                        }
                        if !parts.isEmpty {
                            continuation.yield(encodeJSON(["candidates": [["content": ["role": "model", "parts": parts]]]]))
                        }
                    }
                    let tail = filter.finish()
                    var fallback: [JSON] = tail.isEmpty ? [] : [["text": tail]]
                    if toolBuffers.isEmpty { fallback += OpenAIContent.calls(filter.markup) }
                    if !fallback.isEmpty { continuation.yield(encodeJSON(["candidates": [["content": ["role": "model", "parts": fallback]]]])) }
                    if !toolBuffers.isEmpty {
                        let parts: [JSON] = toolBuffers.keys.sorted().compactMap { idx in
                            guard let entry = toolBuffers[idx], !entry.name.isEmpty else { return nil }
                            let id = entry.id.isEmpty ? "call_\(idx)_\(entry.name)" : entry.id
                            let args = decodeJSON(Data(entry.args.utf8)) ?? [:]
                            return ["functionCall": ["id": id, "name": entry.name, "args": args]]
                        }
                        if !parts.isEmpty {
                            continuation.yield(encodeJSON(["candidates": [["content": ["role": "model", "parts": parts]]]]))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    nonisolated static func anthropicRequestBody(model: String, gemini: JSON, stream: Bool) -> JSON {
        var systemText = ((gemini["systemInstruction"] as? JSON)?["parts"] as? [JSON] ?? [])
            .compactMap { $0["text"] as? String }.joined(separator: "\n")
        if (gemini["generationConfig"] as? JSON)?["responseMimeType"] as? String == "application/json" {
            let hint = Prompts.structuredText
            systemText = systemText.isEmpty ? hint : systemText + "\n\n" + hint
        }
        var messages: [JSON] = []
        var callSeq = 0
        func appendMessage(role: String, blocks: [JSON]) {
            guard !blocks.isEmpty else { return }
            if var last = messages.last, (last["role"] as? String) == role,
               var existing = last["content"] as? [JSON] {
                existing += blocks
                last["content"] = existing
                messages[messages.count - 1] = last
            } else {
                messages.append(["role": role, "content": blocks])
            }
        }
        for content in (gemini["contents"] as? [JSON]) ?? [] {
            let role = (content["role"] as? String) ?? "user"
            let parts = (content["parts"] as? [JSON]) ?? []
            if role == "model" {
                var blocks: [JSON] = []
                for part in parts {
                    if let text = part["text"] as? String, !text.isEmpty, (part["thought"] as? Bool) != true {
                        blocks.append(["type": "text", "text": text])
                    } else if let call = part["functionCall"] as? JSON {
                        callSeq += 1
                        let name = (call["name"] as? String) ?? ""
                        let id = (call["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "toolu_\(callSeq)_\(name)"
                        let input = (call["args"] as? JSON) ?? [:]
                        blocks.append(["type": "tool_use", "id": id, "name": name, "input": input])
                    }
                }
                appendMessage(role: "assistant", blocks: blocks)
            } else {
                var blocks: [JSON] = []
                for part in parts {
                    if let resp = part["functionResponse"] as? JSON {
                        let name = (resp["name"] as? String) ?? ""
                        let id = (resp["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "toolu_\(name)"
                        let text = String(decoding: encodeJSON(resp["response"] ?? JSON()), as: UTF8.self)
                        blocks.append(["type": "tool_result", "tool_use_id": id, "content": text])
                    } else if let text = part["text"] as? String, !text.isEmpty {
                        blocks.append(["type": "text", "text": text])
                    } else if let inline = part["inlineData"] as? JSON,
                              let mime = inline["mimeType"] as? String,
                              let data = inline["data"] as? String {
                        if mime.hasPrefix("image/") {
                            blocks.append(["type": "image", "source": ["type": "base64", "media_type": mime, "data": data]])
                        } else {
                            blocks.append(["type": "text", "text": "[Attached \(mime) file]"])
                        }
                    }
                }
                appendMessage(role: "user", blocks: blocks)
            }
        }
        let maxTokens = ((gemini["generationConfig"] as? JSON)?["maxOutputTokens"] as? Int) ?? 8192
        var req: JSON = ["model": model, "max_tokens": maxTokens, "messages": messages]
        if !systemText.isEmpty { req["system"] = systemText }
        if stream { req["stream"] = true }
        let declarations = ((gemini["tools"] as? [JSON]) ?? [])
            .flatMap { ($0["functionDeclarations"] as? [JSON]) ?? [] }
        if !declarations.isEmpty {
            req["tools"] = declarations.map { decl -> JSON in
                var tool: JSON = ["name": decl["name"] ?? ""]
                if let desc = decl["description"] as? String { tool["description"] = desc }
                if let params = decl["parameters"] { tool["input_schema"] = normalizeSchema(params) }
                else { tool["input_schema"] = ["type": "object", "properties": JSON()] }
                return tool
            }
        }
        return req
    }

    nonisolated static func anthropicResponseToGemini(_ reply: JSON) throws -> JSON {
        if let err = reply["error"] as? JSON {
            throw FridayError(err["message"] as? String ?? "Anthropic request failed")
        }
        var parts: [JSON] = []
        for block in (reply["content"] as? [JSON]) ?? [] {
            switch block["type"] as? String {
            case "thinking":
                if let text = block["thinking"] as? String, !text.isEmpty { parts.append(["text": text, "thought": true]) }
            case "text":
                if let text = block["text"] as? String, !text.isEmpty { parts.append(["text": text]) }
            case "tool_use":
                let id = (block["id"] as? String) ?? UUID().uuidString
                let name = (block["name"] as? String) ?? ""
                let args = (block["input"] as? JSON) ?? [:]
                parts.append(["functionCall": ["id": id, "name": name, "args": args]])
            default:
                break
            }
        }
        return ["candidates": [["content": ["role": "model", "parts": parts]]]]
    }

    private nonisolated static func anthropicRequest(snapshot: Snapshot, model: String, body: JSON, stream: Bool,
                                                     timeout: Double) throws -> URLRequest {
        guard !snapshot.textKey.isEmpty else { throw FridayError("Add your Anthropic API key in Account settings.") }
        let resolved = resolveModel(model, snapshot: snapshot)
        var base = snapshot.anthropicBase
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: "\(base)/messages") else { throw FridayError("Invalid Anthropic endpoint") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue(snapshot.textKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = encodeJSON(anthropicRequestBody(model: resolved, gemini: body, stream: stream))
        return request
    }

    private nonisolated static func anthropicGenerate(snapshot: Snapshot, model: String, body: JSON, timeout: Double,
                                                      session: URLSession) async throws -> JSON {
        let request = try anthropicRequest(snapshot: snapshot, model: model, body: body, stream: false, timeout: timeout)
        let (data, response) = try await session.data(for: request)
        try checkHTTP(response, data, service: "Anthropic")
        guard let reply = decodeJSON(data) else { throw FridayError("Anthropic returned an unreadable reply") }
        return try anthropicResponseToGemini(reply)
    }

    private nonisolated static func anthropicStream(snapshot: Snapshot, model: String, body: JSON, timeout: Double,
                                                    session: URLSession) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try anthropicRequest(snapshot: snapshot, model: model, body: body, stream: true, timeout: timeout)
                    let (bytes, response) = try await session.bytes(for: request)
                    try await checkStreamHTTP(response, bytes, service: "Anthropic")
                    var toolBuffers: [Int: (id: String, name: String, json: String)] = [:]
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard let event = decodeJSON(Data(payload.utf8)) else { continue }
                        switch event["type"] as? String {
                        case "error":
                            let msg = (event["error"] as? JSON)?["message"] as? String ?? "Anthropic stream failed"
                            throw FridayError(msg)
                        case "content_block_start":
                            if let idx = event["index"] as? Int,
                               let block = event["content_block"] as? JSON,
                               block["type"] as? String == "tool_use" {
                                toolBuffers[idx] = (
                                    id: (block["id"] as? String) ?? UUID().uuidString,
                                    name: (block["name"] as? String) ?? "",
                                    json: ""
                                )
                            }
                        case "content_block_delta":
                            guard let delta = event["delta"] as? JSON else { continue }
                            switch delta["type"] as? String {
                            case "text_delta":
                                if let text = delta["text"] as? String, !text.isEmpty {
                                    continuation.yield(encodeJSON(["candidates": [["content": ["role": "model", "parts": [["text": text]]]]]]))
                                }
                            case "thinking_delta":
                                if let text = delta["thinking"] as? String, !text.isEmpty {
                                    continuation.yield(encodeJSON(["candidates": [["content": ["role": "model", "parts": [["text": text, "thought": true]]]]]]))
                                }
                            case "input_json_delta":
                                if let idx = event["index"] as? Int, let piece = delta["partial_json"] as? String, var entry = toolBuffers[idx] {
                                    entry.json += piece
                                    toolBuffers[idx] = entry
                                }
                            default:
                                break
                            }
                        case "content_block_stop":
                            if let idx = event["index"] as? Int, let entry = toolBuffers.removeValue(forKey: idx), !entry.name.isEmpty {
                                let args = decodeJSON(Data(entry.json.utf8)) ?? [:]
                                let part: JSON = ["functionCall": ["id": entry.id, "name": entry.name, "args": args]]
                                continuation.yield(encodeJSON(["candidates": [["content": ["role": "model", "parts": [part]]]]]))
                            }
                        default:
                            break
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private nonisolated static func checkStreamHTTP(_ response: URLResponse, _ bytes: URLSession.AsyncBytes, service: String) async throws {
        guard (response as? HTTPURLResponse)?.statusCode != 200 else { return }
        var data = Data()
        for try await byte in bytes { data.append(byte) }
        try checkHTTP(response, data, service: service)
    }

    private nonisolated static func checkHTTP(_ response: URLResponse, _ data: Data, service: String) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw FridayError("\(service) returned an unreadable response")
        }
        guard (200..<300).contains(status) else {
            let parsed = decodeJSON(data)
            let message = (parsed?["error"] as? JSON)?["message"] as? String
                ?? (parsed?["error"] as? String)
                ?? (parsed?["message"] as? String)
            throw FridayError(message ?? "\(service) request failed (\(status))", status: status)
        }
    }

    static func selftest() async -> Bool {
        let savedGateway = Config.customGatewayURL
        let savedFirebase = Config.customFirebaseAPIKey
        defer {
            Config.customGatewayURL = savedGateway
            Config.customFirebaseAPIKey = savedFirebase
        }
        Config.customGatewayURL = ""
        Config.customFirebaseAPIKey = ""
        guard Config.gatewayURL?.absoluteString == Config.defaultGatewayURL,
              Config.firebaseAPIKey == Config.defaultFirebaseAPIKey,
              !Config.usingCustomGateway else {
            print("provider selftest: default gateway/firebase fallback failed")
            return false
        }
        Config.customGatewayURL = "http://127.0.0.1:8787"
        Config.customFirebaseAPIKey = "test-fb-key"
        guard Config.gatewayURL?.absoluteString == "http://127.0.0.1:8787",
              Config.firebaseAPIKey == "test-fb-key",
              Config.usingCustomGateway else {
            print("provider selftest: custom gateway override failed")
            return false
        }
        Config.customGatewayURL = ""
        Config.customFirebaseAPIKey = ""

        let file = Config.home.appendingPathComponent("provider-selftest-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = Provider(file: file, env: [:], omoGoogleKey: nil)
        guard store.backend == .cloud, !store.usesOwnKeyReady else { return false }
        let omoFile = Config.home.appendingPathComponent("provider-selftest-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: omoFile) }
        let omo = Provider(file: omoFile, env: [:], omoGoogleKey: "AIza-omo")
        guard omo.backend == .gemini, omo.effectiveGeminiKey == "AIza-omo", omo.usesOwnKeyReady else {
            print("provider selftest: omo's Google key is not used")
            return false
        }
        omo.settings.geminiKey = "AIza-own"
        guard omo.effectiveGeminiKey == "AIza-own" else {
            print("provider selftest: a saved Gemini key must win over omo's")
            return false
        }
        store.settings = Settings(backend: .openai, geminiKey: "", textKey: "sk-test", baseURL: "", chatModel: "", fastModel: "", liveModel: "")
        let mode = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.posixPermissions] as? Int
        let reloaded = Provider(file: file, env: [:], omoGoogleKey: nil)
        guard mode == 0o600, reloaded.backend == .openai, reloaded.usesOwnKeyReady, reloaded.canTalk,
              reloaded.usesOpenAIVoice, reloaded.usesOpenAIDrive, reloaded.canUseComputerUse,
              resolveModel(openAIDriveModel, snapshot: reloaded.snapshot()) == openAIDriveModel,
              reasoningEffort("gpt-5.4-mini") == "none", reasoningEffort("gpt-5-nano") == "minimal", reasoningEffort("gpt-4.1") == nil,
              let realtime = try? reloaded.realtimeRequest(model: RealtimeSession.modelName("")),
              realtime.url?.absoluteString == "wss://api.openai.com/v1/realtime?model=gpt-realtime-2.1-mini",
              realtime.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test",
              let searching = try? openAIRequest(snapshot: reloaded.snapshot(), model: "gpt-4.1", body: ["tools": [["googleSearch": JSON()]]], stream: false, timeout: 5),
              (decodeJSON(searching.httpBody ?? Data())?["tools"] as? [JSON])?.contains(where: { ($0["function"] as? JSON)?["name"] as? String == "web_search" }) == true,
              RealtimeSession.tools(Tools.declarations(live: true)).allSatisfy({ ($0["parameters"] as? JSON)?["type"] as? String == "object" }) else {
            print("provider selftest: storage or capability check failed")
            return false
        }
        reloaded.settings.geminiKey = "AIza-test"
        guard reloaded.canTalk, !reloaded.usesOpenAIVoice, !reloaded.usesOpenAIDrive, reloaded.canUseComputerUse,
              (try? await reloaded.liveRequest().url?.absoluteString.contains("key=AIza-test")) == true else {
            print("provider selftest: gemini voice key check failed")
            return false
        }

        let geminiReq: JSON = [
            "systemInstruction": ["parts": [["text": "Be brief."]]],
            "contents": [
                ["role": "user", "parts": [["text": "Open Safari"], ["inlineData": ["mimeType": "image/jpeg", "data": "AA=="]]]],
                ["role": "model", "parts": [["functionCall": ["id": "c1", "name": "open_app", "args": ["name": "Safari"]]]]],
                ["role": "user", "parts": [["functionResponse": ["id": "c1", "name": "open_app", "response": ["status": "ok"]]]]],
            ],
            "tools": [[
                "functionDeclarations": [[
                    "name": "open_app",
                    "description": "Open an app",
                    "parameters": [
                        "type": "OBJECT",
                        "properties": ["name": ["type": "STRING"]],
                        "required": ["name"],
                    ],
                ]],
            ]],
            "generationConfig": ["responseMimeType": "application/json"],
        ]
        let oaBody = openAIRequestBody(model: "gpt-4.1", gemini: geminiReq, stream: false)
        let oaTools = (oaBody["tools"] as? [JSON]) ?? []
        let oaParamType = ((oaTools.first?["function"] as? JSON)?["parameters"] as? JSON)?["type"] as? String
        let oaMsgs = (oaBody["messages"] as? [JSON]) ?? []
        guard oaParamType == "object",
              oaMsgs.map({ $0["role"] as? String ?? "" }) == ["system", "user", "assistant", "tool"],
              (oaBody["response_format"] as? JSON)?["type"] as? String == "json_object" else {
            print("provider selftest: OpenAI request translation failed")
            return false
        }

        let anBody = anthropicRequestBody(model: "claude-sonnet-4-5", gemini: geminiReq, stream: false)
        let anTools = (anBody["tools"] as? [JSON]) ?? []
        let anParamType = (anTools.first?["input_schema"] as? JSON)?["type"] as? String
        let anMsgs = (anBody["messages"] as? [JSON]) ?? []
        guard anParamType == "object",
              (anBody["system"] as? String)?.contains("Be brief.") == true,
              anMsgs.map({ $0["role"] as? String ?? "" }) == ["user", "assistant", "user"] else {
            print("provider selftest: Anthropic request translation failed")
            return false
        }

        let oaReply: JSON = [
            "choices": [[
                "message": [
                    "reasoning_content": "checking",
                    "content": "Done.",
                    "tool_calls": [["id": "call_1", "type": "function", "function": ["name": "open_app", "arguments": "{\"name\":\"Safari\"}"]]],
                ],
            ]],
        ]
        guard let oaConverted = try? openAIResponseToGemini(oaReply),
              let oaParts = Vertex.content(of: oaConverted)?["parts"] as? [JSON],
              oaParts.count == 3,
              (oaParts[0]["thought"] as? Bool) == true,
              (oaParts[1]["text"] as? String) == "Done.",
              ((oaParts[2]["functionCall"] as? JSON)?["name"] as? String) == "open_app" else {
            print("provider selftest: OpenAI response translation failed")
            return false
        }

        let anReply: JSON = [
            "content": [
                ["type": "thinking", "thinking": "ponder"],
                ["type": "text", "text": "Ready."],
                ["type": "tool_use", "id": "tu_1", "name": "open_app", "input": ["name": "Safari"]],
            ],
        ]
        guard let anConverted = try? anthropicResponseToGemini(anReply),
              let anParts = Vertex.content(of: anConverted)?["parts"] as? [JSON],
              anParts.count == 3,
              (anParts[0]["thought"] as? Bool) == true,
              (anParts[1]["text"] as? String) == "Ready.",
              ((anParts[2]["functionCall"] as? JSON)?["name"] as? String) == "open_app" else {
            print("provider selftest: Anthropic response translation failed")
            return false
        }

        guard OmoChatGPT.selftest() else {
            print("provider selftest: ChatGPT subscription fixtures failed")
            return false
        }
        guard OmoClaude.selftest() else {
            print("provider selftest: Claude subscription fixtures failed")
            return false
        }

        guard Vertex.extractJSON("```json\n{\"ok\":true,\"n\":42}\n```")?["n"] as? Int == 42 else {
            print("provider selftest: JSON fence extraction failed")
            return false
        }

        if let mockBase = Env.providerMockURL {
            let base = mockBase.hasSuffix("/") ? String(mockBase.dropLast()) : mockBase
            let testPrompt: JSON = ["contents": [["role": "user", "parts": [["text": "hi"]]]]]
            let gSnap = Snapshot(backend: .gemini, geminiKey: "k-gem", textKey: "", baseURL: "", chatModel: "", fastModel: "", liveModel: Config.liveModel,
                                 geminiBase: "\(base)/gemini", geminiLiveBase: "ws://127.0.0.1/live", openaiBase: "", openrouterBase: "", anthropicBase: "")
            let oSnap = Snapshot(backend: .openai, geminiKey: "", textKey: "k-oa", baseURL: "", chatModel: "", fastModel: "", liveModel: Config.liveModel,
                                 geminiBase: "", geminiLiveBase: "", openaiBase: "\(base)/openai/v1", openrouterBase: "", anthropicBase: "")
            let aSnap = Snapshot(backend: .anthropic, geminiKey: "", textKey: "k-an", baseURL: "", chatModel: "", fastModel: "", liveModel: Config.liveModel,
                                 geminiBase: "", geminiLiveBase: "", openaiBase: "", openrouterBase: "", anthropicBase: "\(base)/anthropic/v1")
            do {
                let gGen = try await generate(snapshot: gSnap, model: Config.memoryModel, body: testPrompt)
                let oGen = try await generate(snapshot: oSnap, model: Config.memoryModel, body: testPrompt)
                let aGen = try await generate(snapshot: aSnap, model: Config.memoryModel, body: testPrompt)
                guard Vertex.text(of: Vertex.content(of: gGen)) == "gemini-ok",
                      Vertex.text(of: Vertex.content(of: oGen)) == "openai-ok",
                      Vertex.text(of: Vertex.content(of: aGen)) == "anthropic-ok" else {
                    print("provider selftest: mock generate mismatch")
                    return false
                }
                func collect(_ snap: Snapshot) async throws -> (text: String, tool: String) {
                    var out = "", tool = ""
                    for try await data in streamEvents(snapshot: snap, model: Config.workerModel, body: testPrompt) {
                        guard let chunk = decodeJSON(data) else { continue }
                        let parts = (Vertex.content(of: chunk)?["parts"] as? [JSON]) ?? []
                        for p in parts {
                            if let t = p["text"] as? String, (p["thought"] as? Bool) != true { out += t }
                            if let fc = p["functionCall"] as? JSON, let n = fc["name"] as? String { tool = n }
                        }
                    }
                    return (out, tool)
                }
                let gStr = try await collect(gSnap)
                let oStr = try await collect(oSnap)
                let aStr = try await collect(aSnap)
                guard gStr.text == "gemini-stream",
                      oStr.text == "openai-stream", oStr.tool == "open_app",
                      aStr.text == "anthropic-stream", aStr.tool == "open_app" else {
                    print("provider selftest: mock stream mismatch: g=\(gStr) o=\(oStr) a=\(aStr)")
                    return false
                }
                print("provider selftest: live mock HTTP round-trips PASS (Gemini, OpenAI, Anthropic generate + SSE stream + tool calls)")
            } catch {
                print("provider selftest: mock HTTP failed: \(error.localizedDescription)")
                return false
            }
        }
        return true
    }

    static func subscriptionSelftest(_ raw: String?) async -> Bool {
        guard Env.home != nil, let raw, let backend = Backend(rawValue: raw), backend.usesOmoSignIn else { return false }
        let provider = Provider.shared
        let previous = provider.settings
        defer { provider.settings = previous }
        provider.settings = Settings(backend: backend)
        do {
            let reply = try await Vertex.generate(model: Config.workerModel, body: [
                "contents": [["role": "user", "parts": [["text": Prompts.subscriptionCheck]]]],
            ])
            let text = Vertex.text(of: Vertex.content(of: reply)).trimmingCharacters(in: .whitespacesAndNewlines)
            print("\(backend.title) / \(backend.defaultChatModel): \(text)")
            return text == "OK"
        } catch {
            print("\(backend.title): \(error.localizedDescription)")
            return false
        }
    }
}
