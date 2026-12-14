import Foundation
import FridayUI

@MainActor
extension Agent {
    struct VisualNarration {
        var call = ""
        var tool = ""
        var reply: JSON?
        var cued = false
        var speaking = false
        var spoke = false
        var done = false
        var active: Bool { !call.isEmpty }
    }

    func sendScreen() {
        guard !key.capturingDrawing, session?.wantsAutomaticFrames != false else { return }
        frames?.cancel()
        frames = Task { [weak self] in
            guard let jpeg = await self?.capture(maxWidth: 1280, quality: 0.6), !Task.isCancelled else { return }
            self?.session?.sendFrame(jpeg)
        }
    }

    func watchTask() {
        taskUntil = Date().addingTimeInterval(20)
        Act.shared.stopped = { [weak self] in self?.stopTask() }
        guard taskFrames == nil, session?.wantsAutomaticFrames == true else { return }
        taskFrames = Task { [weak self] in
            var previous: [UInt8]?
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled, Date() < self.taskUntil, self.session?.isReady == true else { break }
                guard !self.key.capturingDrawing, let now = await Screen.fingerprint() else { continue }
                defer { previous = now }
                guard let before = previous, Screen.differs(before, now),
                      let jpeg = try? await Screen.capture(maxWidth: 1280, quality: 0.6), !Task.isCancelled else { continue }
                self.framesSent += 1
                self.session?.sendFrame(jpeg)
            }
            self?.taskFrames = nil
        }
    }

    func stopTask() {
        taskFrames?.cancel()
        taskFrames = nil
        taskUntil = .distantPast
        state.actionText = ""
        session?.sendContext("[stopped] " + Act.stopNote)
    }

    static let noScreen = "No screenshot was sent: Friday cannot capture the screen because Screen Recording is not available. Do not guess what is on screen; tell the user you cannot see it."

    static func withoutScreen(_ responses: [JSON]) -> [JSON] {
        guard var last = responses.last, var response = last["response"] as? JSON else { return responses }
        response["screen"] = noScreen
        if last["name"] as? String == "look_at_screen" { response["status"] = "error" }
        last["response"] = response
        return responses.dropLast() + [last]
    }

    func capture(maxWidth: Double, quality: Double) async -> Data? {
        guard session?.isReady == true else { return nil }
        do {
            let jpeg = try await Screen.capture(maxWidth: maxWidth, quality: quality)
            framesSent += 1
            ActivityStore.shared.keep(shot: jpeg, from: "voice")
            return jpeg
        } catch {
            Log.write("screen: no frame sent: \((error as? FridayError)?.message ?? error.localizedDescription)")
            Task { await Permissions.shared.failed(.screen) }
            return nil
        }
    }

    func runTools(_ calls: [JSON]) {
        toolWork = Task { [weak self] in
            var responses: [JSON] = []
            var showsScreen = false
            for call in calls {
                guard let self, !Task.isCancelled else { return }
                let id = (call["id"] as? String) ?? ""
                let name = (call["name"] as? String) ?? ""
                let arguments = (call["args"] as? JSON) ?? [:]
                self.toolsRun.append(name)
                if name == "act" { self.watchTask() }
                let description = Tools.describe(name, arguments)
                self.state.phase = .acting
                self.state.actionText = description
                self.actions.append(description)
                Log.write("tool: \(name) \(String(data: encodeJSON(arguments), encoding: .utf8) ?? "")")
                if name == "web_search", let query = arguments["query"] as? String { self.webSearchQueries.append(query) }
                if name == "draw" {
                    self.visualAloud(tool: name, id: id, request: (arguments["request"] as? String) ?? "")
                    continue
                }
                if Plugins.shared.narrated.contains(name), self.session?.supportsDeferredToolReply ?? true {
                    self.pluginAloud(tool: name, id: id, arguments: arguments)
                    continue
                }
                let started = Date()
                let result: JSON
                var silent = false
                if let refusal = Agent.refusal(name, drawing: self.visualNarration.active) {
                    result = ["status": "error", "message": refusal]
                    silent = true
                } else {
                    result = await self.perform(name, arguments)
                    if Tools.showsScreen.contains(name) { showsScreen = true }
                }
                let elapsed = Date().timeIntervalSince(started)
                self.toolTime += elapsed
                Log.write("tool result (\(Int(elapsed * 1000)) ms): \(String(data: encodeJSON(result), encoding: .utf8)?.prefix(300) ?? "")")
                var response: JSON = ["id": id, "name": name, "response": result]
                if silent { response["scheduling"] = "SILENT" }
                responses.append(response)
            }
            guard let self, !Task.isCancelled else { return }
            if self.noiseEnd {
                self.toolWork = nil
                self.end(because: "only background noise")
                return
            }
            let screenshot = showsScreen ? await self.capture(maxWidth: 1920, quality: 0.75) : nil
            if showsScreen, screenshot == nil { responses = Agent.withoutScreen(responses) }
            if screenshot != nil { await self.waitForPlayback() }
            guard !Task.isCancelled else { return }
            self.lastActivityAt = Date()
            self.toolWork = nil
            self.state.actionText = ""
            self.state.phase = calls.allSatisfy({ ($0["name"] as? String) == "ignore_audio" }) ? .listening : .thinking
            if !responses.isEmpty { self.session?.sendToolResponses(responses, screenshot: screenshot) }
        }
    }

    func visualAloud(tool: String, id: String, request: String) {
        let began = Date()
        let deferred = session?.supportsDeferredToolReply ?? true
        visualNarration = VisualNarration(call: id, tool: tool)
        let explain: JSON = ["status": "ok", "message": "The drawing is on screen now. Explain the points you planned in your own words, in one turn, without calling any tools."]
        if deferred {
            let started: JSON = ["id": id, "name": tool, "scheduling": "SILENT", "response": ["status": "ok", "message": "Drawing now. Say nothing until you are told the drawing is on screen. Do not call any tools."] as JSON]
            session?.sendToolResponses([started])
        }
        let firstInk: ([String]) -> Void = { [weak self] _ in
            guard let self, self.visualNarration.call == id, !self.visualNarration.cued else { return }
            self.cue(explain)
        }
        Task { [weak self] in
            let drawn = Tools.finished(await Lessons.shared.draw(request: request, speak: false, onLines: deferred ? firstInk : nil))
            guard let self, self.visualNarration.call == id else { return }
            let failed = (drawn["status"] as? String) == "error"
            if !failed { Onboarding.shared.noteGesture("draw") }
            Log.write("tool result (\(Int(Date().timeIntervalSince(began) * 1000)) ms): \(tool) \(failed ? "failed" : "finished")")
            if failed {
                self.visualNarration = VisualNarration()
                let reply: JSON = ["id": id, "name": tool, "scheduling": "WHEN_IDLE", "response": drawn]
                self.session?.sendToolResponses([reply])
                return
            }
            self.visualNarration.done = true
            if !self.visualNarration.cued {
                self.cue(explain)
            } else if !self.visualNarration.speaking, self.visualNarration.reply == nil {
                self.visualNarration = VisualNarration()
            }
        }
    }

    func pluginAloud(tool: String, id: String, arguments: JSON) {
        visualNarration = VisualNarration(call: id, tool: tool)
        session?.sendToolResponses([["id": id, "name": tool, "scheduling": "WHEN_IDLE", "response": ["status": "ok", "message": "It is starting. Say one brief 2 to 4 word intro like \"On it.\" and stop; its progress shows on screen and the result to speak arrives next. Do not call any tools."] as JSON]])
        Task { [weak self] in
            let result = Tools.finished(await Plugins.shared.run(tool, arguments) { line in
                MainActor.assumeIsolated {
                    guard let self, self.visualNarration.call == id else { return }
                    Log.write("\(tool): progress: \(line)")
                    self.state.phase = .acting
                    self.state.actionText = line
                }
            } ?? ["error": "That extension is no longer installed."])
            guard let self, self.visualNarration.call == id else { return }
            Log.write("tool result: \(tool) \(String(data: encodeJSON(result), encoding: .utf8)?.prefix(300) ?? "")")
            self.state.actionText = ""
            if let summary = result["summary"] as? String, !summary.isEmpty {
                Onboarding.shared.noteGesture("drive")
                self.visualNarration.done = true
                self.cue(["status": "ok", "message": "It is done. Keep talking as yourself, in the same tone and pace as your last sentence, and say exactly this in one turn, with nothing added before or after it and without calling any tools.", "say": summary])
                return
            }
            self.visualNarration = VisualNarration()
            self.session?.sendToolResponses([["id": id, "name": tool, "scheduling": "WHEN_IDLE", "response": result]])
        }
    }

    func cue(_ response: JSON) {
        visualNarration.cued = true
        visualNarration.reply = response
        flushVisualNarration()
    }

    func flushVisualNarration() {
        guard visualNarration.active, !visualNarration.speaking, !replying, let response = visualNarration.reply else { return }
        visualNarration.reply = nil
        visualNarration.speaking = true
        visualNarration.spoke = false
        let tool = visualNarration.tool
        Log.write("\(tool): cue to Live: \(response["say"] as? String ?? response["message"] as? String ?? "")")
        session?.sendToolResponses([["id": visualNarration.call, "name": tool, "scheduling": "WHEN_IDLE", "response": response]])
    }

    static func refusal(_ name: String, drawing: Bool) -> String? {
        guard drawing, ["look_at_screen", "list_open", "show_screen"].contains(name) || Plugins.shared.narrated.contains(name) else { return nil }
        return "Narration is in progress. Do not call tools; just finish speaking."
    }

    static func refusalSelftest() -> Bool {
        let looking = ["look_at_screen", "draw"].allSatisfy { refusal($0, drawing: false) == nil }
        let narrating = ["look_at_screen", "list_open", "show_screen"].allSatisfy { refusal($0, drawing: true) != nil }
            && ["draw", "end_conversation"].allSatisfy { refusal($0, drawing: true) == nil }
        print("hands off: tools allowed outside narration \(looking), stray tools blocked while narrating \(narrating)")
        return looking && narrating
    }

    func perform(_ name: String, _ arguments: JSON) async -> JSON {
        switch name {
        case "end_conversation":
            endRequested = true
            return ["status": "ok"]
        case "look_at_screen":
            return ["status": "ok"]
        case "ignore_audio":
            noiseTurns += 1
            noiseEnd = noiseTurns >= Agent.noiseLimit
            return ["status": "ok", "message": "Say nothing and keep listening."]
        default:
            return await Tools.run(name, arguments)
        }
    }
}
