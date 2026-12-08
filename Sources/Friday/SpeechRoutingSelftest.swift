import Foundation

extension SpeechSession {
    static func routingSelftest() async -> Bool {
        guard Env.home != nil else { return false }
        let server = Process(), portPipe = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-u", "-c", #"""
        import json
        from http.server import BaseHTTPRequestHandler, HTTPServer
        class Stub(BaseHTTPRequestHandler):
            def log_message(self, *args): pass
            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
                model = body['model']
                saved = model == 'saved'
                if (self.path != '/' + model + '/chat/completions' or
                    self.headers.get('Authorization') != ('Bearer fixture-key' if saved else None)):
                    return self.send_error(400)
                stream = body.get('stream')
                self.send_response(200)
                self.send_header('Content-Type', 'text/event-stream' if stream else 'application/json')
                self.end_headers()
                pieces = ['<thi', 'nk>hidden</th', 'ink>', model, '<tool_', 'call>{"name":"remember","arguments":{"n":7}}</tool_call>']
                if stream:
                    for p in pieces:
                        self.wfile.write(('data: '+json.dumps({'choices':[{'delta':{'content':p}}]})+'\n\n').encode())
                    self.wfile.write(b'data: [DONE]\n\n')
                else:
                    self.wfile.write(json.dumps({'choices':[{'message':{'content':''.join(pieces)}}]}).encode())
        server = HTTPServer(('127.0.0.1', 0), Stub)
        print(server.server_port)
        server.serve_forever()
        """#]
        server.standardOutput = portPipe
        let provider = Provider.shared, saved = provider.settings, lease = UUID().uuidString
        guard let seat = PluginHost.seat(uses: ["provider"]) else { return false }
        defer { PluginHost.release(seat) }
        func host(_ args: JSON) -> JSON {
            let request = args.merging(["op": "model", "lease": lease]) { first, _ in first }
            guard let reply = String(decoding: encodeJSON(request), as: UTF8.self).withCString({ PluginHost.callbacks[seat]($0) }) else { return ["error": "no reply"] }
            defer { free(reply) }
            return decodeJSON(Data(String(cString: reply).utf8)) ?? ["error": "invalid reply"]
        }
        do {
            try server.run()
            defer { server.terminate(); server.waitUntilExit() }
            let port = String(decoding: portPipe.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard UInt16(port) != nil else { return false }
            let base = "http://127.0.0.1:\(port)"
            provider.settings = .init(backend: .custom, textKey: "fixture-key", baseURL: base + "/saved", chatModel: "saved")
            PluginHost.providerLeases.insert(lease)
            defer { _ = host([:]); PluginHost.providerLeases.remove(lease); provider.settings = saved }
            let register: JSON = ["url": base + "/text", "model": "text", "visionURL": base + "/vision", "visionModel": "vision"]
            guard host(["url": "https://example.com", "model": "no"])["error"] != nil, host(register).isEmpty,
                  provider.usesLocal, provider.usesSpeechSession, provider.canTalk, !provider.canUseComputerUse else { return false }
            let text: JSON = ["contents": [["role": "user", "parts": [["text": "ping"]]]]]
            let image: JSON = ["contents": [["role": "user", "parts": [["inlineData": ["mimeType": "image/jpeg", "data": "AA=="]]]]]]
            for (body, expected) in [(text, "text"), (image, "vision")] {
                let gen = Vertex.content(of: try await Vertex.generate(model: Config.workerModel, body: body))
                var heard = ""
                let stream = try await Vertex.stream(model: Config.workerModel, body: body) { heard += $0 }
                guard heard == expected else { return false }
                for reply in [gen, stream] {
                    let calls = (reply?["parts"] as? [JSON] ?? []).compactMap { $0["functionCall"] as? JSON }
                    guard Vertex.text(of: reply) == expected, calls.count == 1, calls[0]["name"] as? String == "remember",
                          (calls[0]["args"] as? JSON)?["n"] as? Int == 7 else { return false }
                }
            }
            let voice = SpeechSession(instruction: "Friday", declarations: [])
            voice.sendContext("memory"); voice.sendFrame(Data([1]))
            let pending = voice.consumePendingForTesting()
            guard pending.context == ["memory"], pending.frame == Data([1]), !voice.wantsAutomaticFrames, !voice.supportsDeferredToolReply else { return false }
            var chat = ""
            for try await data in MacTurns().events(model: Config.workerModel, body: encodeJSON(text)) {
                if let chunk = decodeJSON(data) { chat += Vertex.text(of: Vertex.content(of: chunk)) }
            }
            guard chat == "text", host([:]).isEmpty, !provider.usesLocal else { return false }
            let restored = try await Vertex.generate(model: Config.workerModel, body: text)
            guard Vertex.text(of: Vertex.content(of: restored)) == "saved" else { return false }
            print("local-routing: generate + SSE text/vision, markup tools, chat, and previous authenticated backend PASS")
            return true
        } catch { print("local-routing: \(error)"); return false }
    }
}
