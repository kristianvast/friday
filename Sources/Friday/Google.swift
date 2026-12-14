import Foundation

enum Vertex {
    static func generate(model: String, body: JSON, timeout: Double = 120) async throws -> JSON {
        let snapshot = await Provider.shared.snapshot()
        return try await Provider.generate(snapshot: snapshot, model: model, body: body, timeout: timeout)
    }

    static func stream(model: String, body: JSON, timeout: Double = 120, snapshot pinned: Provider.Snapshot? = nil, onText: @MainActor (String) -> Void) async throws -> JSON {
        let snapshot: Provider.Snapshot
        if let pinned { snapshot = pinned } else { snapshot = await Provider.shared.snapshot() }
        var parts: [JSON] = []
        func consume(_ chunk: JSON) async throws {
            try check(chunk, model)
            let new = content(of: chunk)?["parts"] as? [JSON] ?? []
            parts += new
            let piece = text(of: ["parts": new])
            if !piece.isEmpty { await onText(piece) }
        }
        if snapshot.backend == .cloud {
            let bytes = try await Account.shared.stream("generate", body: encodeJSON(["model": model, "body": body, "stream": true]), timeout: timeout)
            for try await line in bytes.lines {
                guard line.hasPrefix("data:"), let chunk = decodeJSON(Data(line.dropFirst(5).utf8)) else { continue }
                try await consume(chunk)
            }
        } else {
            for try await data in Provider.streamEvents(snapshot: snapshot, model: model, body: body, timeout: timeout) {
                guard let chunk = decodeJSON(data) else { continue }
                try await consume(chunk)
            }
        }
        return ["role": "model", "parts": parts]
    }

    private static func check(_ reply: JSON, _ model: String) throws {
        if let failure = reply["error"] as? JSON {
            throw FridayError("\(model): \(failure["message"] as? String ?? "unknown error")")
        }
    }

    static func content(of reply: JSON) -> JSON? {
        (reply["candidates"] as? [JSON])?.first?["content"] as? JSON
    }

    static func text(of content: JSON?) -> String {
        let parts = (content?["parts"] as? [JSON]) ?? []
        return parts.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }.joined()
    }

    static func extractJSON(_ raw: String) -> JSON? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = decodeJSON(Data(trimmed.utf8)) { return parsed }
        var cleaned = trimmed
        if cleaned.hasPrefix("```") {
            if let nl = cleaned.firstIndex(of: "\n") { cleaned = String(cleaned[cleaned.index(after: nl)...]) }
            if let fence = cleaned.range(of: "```", options: .backwards) { cleaned = String(cleaned[..<fence.lowerBound]) }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = decodeJSON(Data(cleaned.utf8)) { return parsed }
        }
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}"), start < end {
            return decodeJSON(Data(cleaned[start...end].utf8))
        }
        return nil
    }

    static func structured(model: String, instruction: String, prompt: String, images: [Data] = [], files: [(data: Data, mime: String)] = [],
                           tools: [JSON] = [], rounds: Int = 2, runTool: ((String, JSON) async -> JSON)? = nil,
                           timeout: Double = 120) async throws -> JSON {
        let inline = images.map { ($0, "image/jpeg") } + files.map { ($0.data, $0.mime) }
        let parts: [JSON] = [["text": prompt]] + inline.map { ["inlineData": ["mimeType": $0.1, "data": $0.0.base64EncodedString()]] }
        var contents: [JSON] = [["role": "user", "parts": parts]]
        let names = Set(tools.compactMap { $0["name"] as? String })
        for round in 0...rounds {
            var body: JSON = [
                "systemInstruction": ["parts": [["text": instruction]]],
                "contents": contents,
                "generationConfig": ["responseMimeType": "application/json"],
            ]
            if round < rounds, !tools.isEmpty { body["tools"] = [["functionDeclarations": tools]] }
            let message = content(of: try await generate(model: model, body: body, timeout: timeout)) ?? [:]
            let calls = (message["parts"] as? [JSON] ?? []).compactMap { $0["functionCall"] as? JSON }
            guard !calls.isEmpty else {
                let raw = text(of: message)
                guard let parsed = extractJSON(raw) else {
                    throw FridayError("Model \(model) did not return JSON: \(raw.prefix(200))")
                }
                return parsed
            }
            var responses: [JSON] = []
            for call in calls {
                let name = call["name"] as? String ?? ""
                let args = call["args"] as? JSON ?? [:]
                let result: JSON
                if !names.contains(name) {
                    result = ["error": "Unknown tool \(name)"]
                } else if let runTool {
                    result = await runTool(name, args)
                } else {
                    result = await Tools.run(name, args)
                }
                var response: JSON = ["name": name, "response": result]
                if let id = call["id"] { response["id"] = id }
                responses.append(["functionResponse": response])
            }
            if round + 1 == rounds { responses.append(["text": "No more tool calls: return the JSON answer now."]) }
            contents += [message, ["role": "user", "parts": responses]]
        }
        throw FridayError("Model \(model) kept calling tools.")
    }
}
