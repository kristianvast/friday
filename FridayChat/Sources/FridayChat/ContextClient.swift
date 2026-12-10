import Foundation

public struct ContextClient: Sendable {
    let account: ChatAccount
    let session: URLSession

    public struct Conflict: Error {
        public let stored: Chat
    }

    public init(account: ChatAccount, session: URLSession? = nil) {
        self.account = account
        self.session = session ?? account.session
    }

    private func send(_ path: String, method: String = "GET", body: Data? = nil) async throws -> (Data, URLResponse) {
        try await session.data(for: try await account.request(account.contextURL, "context/" + path, method: method, body: body))
    }

    private func checked(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        let (data, response) = try await send(path, method: method, body: body)
        if let error = failure(data, response, "Friday's context") { throw error }
        return data
    }

    public func chats() async throws -> [ChatSummary] {
        struct Reply: Decodable { let chats: [ChatSummary] }
        return try JSONDecoder().decode(Reply.self, from: try await checked("chats")).chats
    }

    public func chat(_ id: String) async throws -> Chat {
        try Self.decode(try await checked("chats/\(id)"), id: id)
    }

    public func save(_ chat: Chat, base: Double?) async throws {
        var stripped = chat
        for index in stripped.messages.indices {
            stripped.messages[index].images = []
            for file in stripped.messages[index].files.indices { stripped.messages[index].files[file].data = "" }
            for version in stripped.messages[index].versions.indices { stripped.messages[index].versions[version].images = [] }
        }
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(stripped)) as? [String: Any] ?? [:]
        object["id"] = nil
        if let base { object["base"] = base }
        let (data, response) = try await send("chats/\(chat.id)", method: "PUT", body: JSONSerialization.data(withJSONObject: object))
        if (response as? HTTPURLResponse)?.statusCode == 409,
           let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let stored = reply["chat"] {
            throw Conflict(stored: try Self.decode(JSONSerialization.data(withJSONObject: stored), id: chat.id))
        }
        if let error = failure(data, response, "Friday's context") { throw error }
    }

    public func delete(_ id: String) async throws {
        _ = try await checked("chats/\(id)", method: "DELETE")
    }

    public func task(_ text: String) async throws {
        _ = try await checked("task", method: "POST", body: JSONSerialization.data(withJSONObject: ["text": text]))
    }

    public func preferences() async throws -> FacePreferences? {
        let (data, response) = try await send("preferences")
        if (response as? HTTPURLResponse)?.statusCode == 404 { return nil }
        if let error = failure(data, response, "Friday's context") { throw error }
        return try JSONDecoder().decode(FacePreferences.self, from: data)
    }

    public func savePreferences(_ preferences: FacePreferences) async throws -> FacePreferences {
        struct Reply: Decodable { let preferences: FacePreferences }
        let body = try JSONEncoder().encode(preferences)
        let data = try await checked("preferences", method: "PUT", body: body)
        return try JSONDecoder().decode(Reply.self, from: data).preferences
    }

    public func tools() async throws -> [[String: Any]] {
        let reply = try JSONSerialization.jsonObject(with: try await checked("tool")) as? [String: Any]
        return reply?["tools"] as? [[String: Any]] ?? []
    }

    public func tool(_ name: String, _ arguments: [String: String] = [:]) async throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: ["name": name, "arguments": arguments])
        return try JSONSerialization.jsonObject(with: try await checked("tool", method: "POST", body: body)) as? [String: Any] ?? [:]
    }

    public func events() async throws -> [AgentEventItem] {
        let data = try await checked("events")
        struct Reply: Decodable { let events: [AgentEventItem] }
        if let wrapped = try? JSONDecoder().decode(Reply.self, from: data) {
            return wrapped.events
        }
        return try JSONDecoder().decode([AgentEventItem].self, from: data)
    }

    public func postEvent(_ event: AgentEventItem) async throws {
        _ = try await checked("events", method: "POST", body: try JSONEncoder().encode(event))
    }

    public func deleteEvent(_ id: String) async throws {
        _ = try await checked("events/\(id)", method: "DELETE")
    }

    public func replyToEvent(_ id: String, mode: String, answers: [String: ChatQuestionAnswer], text: String) async throws {
        struct Payload: Encodable {
            let mode: String
            let answers: [String: ChatQuestionAnswer]
            let text: String
        }
        let body = try JSONEncoder().encode(Payload(mode: mode, answers: answers, text: text))
        _ = try await checked("events/\(id)/reply", method: "POST", body: body)
    }

    public func registerPush(token: String, environment: String, deviceID: String) async throws {
        try await gatewayPost("push/register", [
            "token": token,
            "environment": environment,
            "deviceId": deviceID,
        ])
    }

    public func sendPush(
        title: String,
        body: String,
        eventID: String?,
        kind: String?,
        agent: String?,
        sessionID: String?
    ) async throws {
        let line = body.split(whereSeparator: \.isNewline).first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        let short = line.count > 80 ? String(line.prefix(79)).trimmingCharacters(in: .whitespaces) + "…" : line
        var payload: [String: Any] = ["title": title, "body": short]
        if let eventID { payload["eventId"] = eventID }
        if let kind { payload["kind"] = kind }
        if let agent { payload["agent"] = agent }
        if let sessionID { payload["sessionId"] = sessionID }
        try await gatewayPost("push/send", payload)
    }

    public func cloudStart(goal: String, repo: String?, branch: String?) async throws -> [String: Any] {
        var payload: [String: Any] = ["action": "start", "goal": goal]
        if let repo, !repo.isEmpty {
            var source: [String: Any] = ["url": repo]
            if let branch, !branch.isEmpty { source["branch"] = branch }
            payload["repo"] = source
        }
        return try await cloudPost(payload)
    }

    public func cloudReply(sessionId: String, text: String?, requestId: String?, answersJson: String?) async throws -> [String: Any] {
        var payload: [String: Any]
        if let requestId, !requestId.isEmpty {
            payload = ["action": "answer", "sessionId": sessionId, "requestId": requestId]
            if let answersJson, !answersJson.isEmpty, let data = answersJson.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data) {
                payload["answers"] = parsed
            }
        } else {
            payload = ["action": "send", "sessionId": sessionId, "message": text ?? ""]
        }
        return try await cloudPost(payload)
    }

    @discardableResult
    private func gatewayPost(_ path: String, _ payload: [String: Any]) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: payload)
        let request = try await account.request(account.gatewayURL, path, method: "POST", body: body)
        let (data, response) = try await session.data(for: request)
        if let error = failure(data, response, "Friday") { throw error }
        return data
    }

    private func cloudPost(_ payload: [String: Any]) async throws -> [String: Any] {
        let data = try await gatewayPost("cloud", payload)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private static func decode(_ data: Data, id: String) throws -> Chat {
        var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        object["id"] = id
        return try JSONDecoder().decode(Chat.self, from: JSONSerialization.data(withJSONObject: object))
    }
}

public struct PreviewClient: Sendable {
    let account: ChatAccount
    let session: URLSession

    struct Page: Decodable {
        let url: String?
        let title: String?
        let site: String?
        let description: String?
        let image: String?
    }

    public init(account: ChatAccount, session: URLSession? = nil) {
        self.account = account
        self.session = session ?? account.session
    }

    public func resolve(_ sources: [ChatSource]) async -> [ChatSource] {
        var result = sources
        await withTaskGroup(of: (Int, ChatSource?).self) { group in
            for index in sources.indices {
                if index >= 8, let (done, source) = await group.next(), let source { result[done] = source }
                group.addTask { (index, try? await preview(sources[index])) }
            }
            for await (done, source) in group {
                if let source { result[done] = source }
            }
        }
        return result
    }

    public func preview(_ source: ChatSource) async throws -> ChatSource {
        var request = try await account.request(account.gatewayURL, "preview")
        var address = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        address?.percentEncodedQuery = "url=" + (source.url.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        request.url = address?.url
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        if let error = failure(data, response, "Friday") { throw error }
        let page = try JSONDecoder().decode(Page.self, from: data)
        func filled(_ value: String?) -> String? { value?.isEmpty == false ? value : nil }
        return ChatSource(url: filled(page.url) ?? source.url, title: filled(page.title) ?? source.title,
                          site: filled(page.site) ?? source.site, image: filled(page.image) ?? source.image,
                          snippet: filled(page.description) ?? source.snippet)
    }
}
