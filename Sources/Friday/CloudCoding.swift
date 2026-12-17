import Foundation
import Network

/// Loopback Gemini endpoint for omo's coding agents on Friday Cloud's coding budget; omo never holds the Friday token.
enum CloudCoding {
    static let provider = "friday-cloud"
    private static let models: [(id: String, name: String, input: Double, output: Double)] = [
        ("gemini-4-neon", "Gemini 4 Neon (Friday Cloud)", 3, 15),
        ("gemini-4-hydrogen", "Gemini 4 Hydrogen (Friday Cloud)", 1.5, 7.5),
    ]
    private static let queue = DispatchQueue(label: "friday.cloud-coding")
    nonisolated(unsafe) private static var listener: NWListener?

    static var keyFile: URL { MCPRegistration.userHome.appendingPathComponent(".friday/cloud-coding.key") }
    static var signedIn: Bool { FileManager.default.fileExists(atPath: Account.file.path) }

    /// omo reads the key from its auth.json (`MCPRegistration` writes it there), so models.json holds no secret.
    static func providerEntry() -> JSON {
        [
            "baseUrl": "http://127.0.0.1:\(Config.codingPort)/v1beta",
            "api": "google-generative-ai",
            "models": models.map { model -> JSON in
                ["id": model.id, "name": model.name, "reasoning": true, "input": ["text", "image"],
                 "contextWindow": 1_048_576, "maxTokens": 65_536,
                 "cost": ["input": model.input, "output": model.output, "cacheRead": 0, "cacheWrite": 0]]
            },
        ]
    }

    @MainActor static func accountChanged() {
        if Account.shared.isSignedIn { _ = start() } else { stop() }
        do { try MCPRegistration.registerAll() } catch { Log.write("cloud coding: \(error.localizedDescription)") }
    }

    @MainActor @discardableResult
    static func start(port: UInt16 = Config.codingPort) -> UInt16? {
        if let listener { return listener.port?.rawValue }
        do {
            let secret = try key()
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
            let server = try NWListener(using: parameters)
            let ready = DispatchSemaphore(value: 0)
            server.stateUpdateHandler = { state in
                switch state {
                case .ready: ready.signal()
                case .failed(let error):
                    Log.write("cloud coding: listener failed: \(error.localizedDescription)")
                    ready.signal()
                default: break
                }
            }
            server.newConnectionHandler = { connection in
                connection.start(queue: queue)
                Task { await serve(connection, secret: secret) }
            }
            server.start(queue: queue)
            guard ready.wait(timeout: .now() + 3) == .success, let bound = server.port else {
                server.cancel()
                return nil
            }
            listener = server
            return bound.rawValue
        } catch {
            Log.write("cloud coding: \(error.localizedDescription)")
            return nil
        }
    }

    @MainActor static func stop() {
        listener?.cancel()
        listener = nil
    }

    static func key() throws -> String {
        if let saved = try? String(contentsOf: keyFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), saved.count == 64 {
            return saved
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw FridayError("No random bytes for the coding key") }
        let secret = bytes.map { String(format: "%02x", $0) }.joined()
        let folder = keyFile.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data(secret.utf8).write(to: keyFile, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
        return secret
    }

    private struct Request {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
    }

    private static func serve(_ connection: NWConnection, secret: String) async {
        defer { connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() }) }
        guard let request = await read(connection) else { return }
        let target = request.path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
        let query = URLComponents(string: "http://x" + request.path)?.queryItems
        guard request.method == "POST",
              let match = target.wholeMatch(of: #//v1beta/models/([\w.-]+):(generateContent|streamGenerateContent)/#) else {
            return await fail(connection, 404, "Not found")
        }
        guard (request.headers["x-goog-api-key"] ?? query?.first(where: { $0.name == "key" })?.value) == secret else {
            return await fail(connection, 401, "Wrong or missing key")
        }
        let model = String(match.1)
        guard models.contains(where: { $0.id == model }) else { return await fail(connection, 404, "\(model) is not on Friday Cloud for coding") }
        guard let body = decodeJSON(request.body) else { return await fail(connection, 400, "Expected a JSON body") }
        let stream = match.2 == "streamGenerateContent"
        let payload = encodeJSON(["model": model, "body": body, "stream": stream, "pot": "coding"])
        do {
            if !stream {
                let reply = try await Account.shared.request("generate", body: payload, timeout: 600)
                _ = await send(connection, head(200, "application/json", length: reply.count) + reply)
                return
            }
            let bytes = try await Account.shared.stream("generate", body: payload, timeout: 600)
            guard await send(connection, head(200, "text/event-stream")) else { return }
            var event = Data()
            for try await byte in bytes {
                event.append(byte)
                guard byte == 10, event.count > 1, event[event.count - 2] == 10 || event.suffix(4) == Data("\r\n\r\n".utf8) else { continue }
                guard await send(connection, event) else { return }
                event.removeAll(keepingCapacity: true)
            }
            if !event.isEmpty { _ = await send(connection, event) }
        } catch {
            let status = (error as? FridayError)?.status ?? 502
            await fail(connection, status, error.localizedDescription)
        }
    }

    private static func read(_ connection: NWConnection) async -> Request? {
        var data = Data()
        let gap = Data("\r\n\r\n".utf8)
        while data.firstRange(of: gap) == nil {
            guard data.count < 65_536, let chunk = await receive(connection) else { return nil }
            data.append(chunk)
        }
        guard let split = data.firstRange(of: gap), let head = String(data: data[..<split.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        guard length >= 0, length <= 64 << 20 else { return nil } // AUDIT F4: negative length trapped body.prefix(length)
        var body = Data(data[split.upperBound...])
        while body.count < length {
            guard let chunk = await receive(connection) else { return nil }
            body.append(chunk)
        }
        return Request(method: String(parts[0]), path: String(parts[1]), headers: headers, body: body.prefix(length))
    }

    private static func receive(_ connection: NWConnection) async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, _, error in
                continuation.resume(returning: error == nil && data?.isEmpty == false ? data : nil)
            }
        }
    }

    private static func send(_ connection: NWConnection, _ data: Data) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { continuation.resume(returning: $0 == nil) })
        }
    }

    private static func head(_ status: Int, _ type: String, length: Int? = nil) -> Data {
        let reason = HTTPURLResponse.localizedString(forStatusCode: status).capitalized
        let size = length.map { "Content-Length: \($0)\r\n" } ?? ""
        return Data("HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(type)\r\n\(size)Cache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
    }

    @MainActor static func selftest() async -> Bool {
        var passed = true
        func check(_ name: String, _ ok: Bool) {
            print("\(ok ? "ok" : "FAIL") \(name)")
            passed = passed && ok
        }
        guard Account.shared.isSignedIn, let scratch = Env.registerHome else {
            print("FAIL cloud-coding needs a signed-in FRIDAY_HOME and a scratch FRIDAY_REGISTER_HOME")
            return false
        }
        guard let port = start(port: 0), let secret = try? key() else {
            check("listens on loopback", false)
            return false
        }
        defer { stop() }
        func post(_ path: String, key: String, body: JSON) async -> (Int, String) {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1beta/models/\(path)")!, timeoutInterval: 120)
            request.httpMethod = "POST"
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            request.httpBody = encodeJSON(body)
            guard let (data, response) = try? await URLSession.shared.data(for: request) else { return (0, "") }
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
        }
        let prompt: JSON = ["contents": [["role": "user", "parts": [["text": "Reply with the single word OK."]]]]]
        check("a wrong key is refused", await post("gemini-4-neon:generateContent", key: "wrong", body: prompt).0 == 401)
        check("other models are refused", await post("gemini-3.8-flash:generateContent", key: secret, body: prompt).0 == 404)
        let streamed = await post("gemini-4-neon:streamGenerateContent?alt=sse", key: secret, body: prompt)
        check("streams Neon from Friday Cloud", streamed.0 == 200 && streamed.1.hasPrefix("data:") && streamed.1.uppercased().contains("OK"))
        let whole = await post("gemini-4-hydrogen:generateContent", key: secret, body: prompt)
        check("answers Hydrogen in one reply", whole.0 == 200 && Vertex.text(of: Vertex.content(of: decodeJSON(Data(whole.1.utf8)) ?? [:])).uppercased().contains("OK"))

        let agent = URL(fileURLWithPath: scratch).appendingPathComponent(".omo/agent")
        let models = agent.appendingPathComponent("models.json")
        let ollama: JSON = ["baseUrl": "http://localhost:11434/v1", "api": "openai-completions", "apiKey": "ollama"]
        try? FileManager.default.createDirectory(at: agent, withIntermediateDirectories: true)
        try? encodeJSON(["providers": ["ollama": ollama]]).write(to: models)
        func providers() -> JSON { (decodeJSON((try? Data(contentsOf: models)) ?? Data()))?["providers"] as? JSON ?? [:] }
        do { try MCPRegistration.registerAll() } catch { check("registers", false) }
        let entry = providers()[provider] as? JSON
        func credential() -> JSON? { decodeJSON((try? Data(contentsOf: agent.appendingPathComponent("auth.json"))) ?? Data())?[provider] as? JSON }
        check("registers friday-cloud in omo's models.json, its key only in auth.json",
              entry?["baseUrl"] as? String == "http://127.0.0.1:\(Config.codingPort)/v1beta" && entry?["apiKey"] == nil
                && credential()?["key"] as? String == secret && providers()["ollama"] != nil)

        let omo = Env.omoBin ?? NSHomeDirectory() + "/.local/bin/omo"
        if FileManager.default.isExecutableFile(atPath: omo), var local = entry {
            let engine = URL(fileURLWithPath: scratch).appendingPathComponent("omo-engine")
            try? FileManager.default.createDirectory(at: engine, withIntermediateDirectories: true)
            local["baseUrl"] = "http://127.0.0.1:\(port)/v1beta"
            try? encodeJSON(["providers": [provider: local]]).write(to: engine.appendingPathComponent("models.json"))
            try? encodeJSON([provider: ["type": "api_key", "key": secret]]).write(to: engine.appendingPathComponent("auth.json"))
            var environment = ProcessInfo.processInfo.environment
            environment["OMO_CODING_AGENT_DIR"] = engine.path
            let run = await Updater.runProcess(omo, ["-p", "--model", "\(provider)/gemini-4-neon", "Reply with the single word OK."],
                                               cwd: scratch, env: environment, timeout: 180)
            check("omo answers on friday-cloud/gemini-4-neon", run.succeeded && run.stdout.uppercased().contains("OK"))
            if !run.succeeded { print(run.stderr.suffix(800)) }
        } else {
            print("skip omo run: no omo at \(omo)")
        }

        do { try MCPRegistration.unregisterAll() } catch { check("unregisters", false) }
        check("removes friday-cloud and its key and keeps the rest", providers()[provider] == nil && credential() == nil && providers()["ollama"] != nil)
        return passed
    }

    private static func fail(_ connection: NWConnection, _ status: Int, _ message: String) async {
        let body = encodeJSON(["error": ["code": status, "message": message, "status": status == 429 ? "RESOURCE_EXHAUSTED" : "FAILED_PRECONDITION"]])
        _ = await send(connection, head(status, "application/json", length: body.count) + body)
    }
}
