import Combine
import Foundation
import FridayChat
import FridayUI

struct MacAccount: ChatAccount {
    let gatewayURL: URL
    let contextURL: URL
    var session: URLSession { Config.sealed.session }

    @MainActor static var current: MacAccount? {
        guard let gateway = Config.gatewayURL, let context = Config.contextURL, Account.shared.isSignedIn else { return nil }
        return MacAccount(gatewayURL: gateway, contextURL: context)
    }

    func idToken() async throws -> String {
        try await Account.shared.idToken()
    }
}

struct MacTurns: TurnTransport {
    func events(model: String, body: Data) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let started = Date()
                var first: TimeInterval?
                let ms = { (seconds: TimeInterval?) in seconds.map { "\(Int($0 * 1000)) ms" } ?? "none" }
                var usage: JSON = [:]
                defer {
                    let tokens = "\(usage["promptTokenCount"] as? Int ?? 0) prompt tokens, \(usage["cachedContentTokenCount"] as? Int ?? 0) cached"
                    Log.write("chat timing: \(model) first event \(ms(first)), done \(ms(Date().timeIntervalSince(started))), request \(body.count / 1024) KB, \(tokens)")
                }
                do {
                    let snapshot = await Provider.shared.snapshot()
                    if snapshot.backend == .cloud {
                        guard let account = await MacAccount.current else {
                            throw FridayError("Sign in to Friday or add your own API key in Account.")
                        }
                        for try await event in TurnStream(account: account).events(model: model, body: body) {
                            first = first ?? Date().timeIntervalSince(started)
                            if let counted = decodeJSON(event)?["usageMetadata"] as? JSON { usage = counted }
                            continuation.yield(event)
                        }
                    } else {
                        guard let parsed = decodeJSON(body) else { throw FridayError("Invalid chat request") }
                        for try await event in Provider.streamEvents(snapshot: snapshot, model: model, body: parsed) {
                            first = first ?? Date().timeIntervalSince(started)
                            if let counted = decodeJSON(event)?["usageMetadata"] as? JSON { usage = counted }
                            continuation.yield(event)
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
}

@MainActor
final class MacTools: ChatTools {
    func declarations() async -> [[String: Any]] {
        Tools.declarations(live: false)
    }

    func label(_ name: String, _ arguments: [String: Any]) -> String {
        Tools.describe(name, arguments)
    }

    func run(_ name: String, _ arguments: [String: Any]) async -> [String: Any] {
        Log.write("chat tool: \(name) \(String(data: encodeJSON(arguments), encoding: .utf8) ?? "")")
        if name == "look_at_screen" {
            guard let jpeg = await Chat.screenshot() else { return ["status": "error", "message": Agent.noScreen] }
            return ["status": "ok", "image": jpeg.base64EncodedString()]
        }
        if name == "remember", arguments["attachment"] as? Bool == true { return await Chat.shared.keepAttachment(arguments) }
        var result = await Tools.run(name, arguments)
        if Tools.showsScreen.contains(name), result["status"] as? String == "ok" {
            await Screen.settle()
            if let jpeg = await Chat.screenshot() { result["image"] = jpeg.base64EncodedString() }
        }
        return result
    }
}

@MainActor
final class Chat {
    static let shared = Chat()

    let engine: ChatEngine
    private var lastUsed = Date.distantPast
    private var learned: String?
    private var consolidatedChatID: String?
    private var recalledByChat: [String: Set<String>] = [:]
    private var waiting: (id: String, text: String, at: Date)?
    private var watch: AnyCancellable?
    private var failures: AnyCancellable?
    private static let freshAfter: TimeInterval = 30 * 60

    private init(folder: URL = Config.home.appendingPathComponent("chats")) {
        weak var box: Chat?
        engine = ChatEngine(folder: folder, turns: MacTurns(), tools: MacTools(), previews: MacAccount.current.map { PreviewClient(account: $0) },
                            context: { CloudContext.shared.enabled && !Provider.shared.usesLocal ? MacAccount.current.map { ContextClient(account: $0) } : nil },
                            attach: { await box?.attachments() ?? [] },
                            persona: { box?.instruction() ?? Prompts.friday(chat: true) })
        box = self
        watch = engine.$replying.removeDuplicates().dropFirst().filter { !$0 }.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.learn() }
        failures = engine.$failure.compactMap { $0 }.sink { Log.write("chat: failed: \($0)") }
    }

    func keepAttachment(_ arguments: [String: Any]) async -> [String: Any] {
        let message = engine.chat.messages.last { $0.role == .user }
        let file = message?.files.first { !$0.data.isEmpty }
        let original = file.flatMap { file in Data(base64Encoded: file.data).map { Saved.Original(data: $0, mime: file.mime, name: file.name) } }
            ?? message?.images.first.flatMap { Data(base64Encoded: $0) }.map { Saved.Original(data: $0, mime: "image/jpeg", name: "image.jpg") }
        guard let original else { return ["error": "The latest message has no image or file to keep. Pass url for a link."] }
        let value = { (key: String) in (arguments[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        return await Saved.keep(original, source: value("source") ?? "Friday chat", title: value("title"), text: value("text"),
                                collection: value("collection"))
    }

    static func screenshot(maxWidth: Double = 1440, quality: Double = 0.6) async -> Data? {
        do {
            let jpeg = try await Screen.capture(maxWidth: maxWidth, quality: quality)
            ActivityStore.shared.keep(shot: jpeg, from: "chat")
            return jpeg
        } catch {
            Log.write("chat: no screenshot: \((error as? FridayError)?.message ?? error.localizedDescription)")
            await Permissions.shared.failed(.screen)
            return nil
        }
    }

    private func instruction() -> String {
        let started = Date()
        defer { Log.write("chat timing: prompt \(Int(Date().timeIntervalSince(started) * 1000)) ms") }
        var base = Prompts.friday(chat: true)
        if let project = AppState.shared.dropProject {
            base += "\n\nProject picked in the chat: \(project.title) at \(project.path). Use it as the folder for hand_off_task unless the user names another project."
        }
        return base
    }

    private func attachments() async -> [[String: Any]] {
        var note = "[Now: \(DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .short))]"
        let chatID = engine.chat.id
        if let latest = engine.chat.messages.last(where: { $0.role == .user })?.text, !latest.isEmpty {
            var seen = recalledByChat[chatID] ?? []
            let recalled = Memory.shared.passiveRecall(for: latest, excluding: &seen, limit: 3)
            recalledByChat[chatID] = seen
            if !recalled.isEmpty { note += "\n" + recalled }
        }
        var parts: [[String: Any]] = [["text": note]]
        if Screen.hasPermission, let jpeg = await Chat.screenshot(maxWidth: 768, quality: 0.45) {
            parts += [["text": "[the user's screen when they sent this]"], ["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]]]
        }
        return parts
    }

    func land(_ text: String, in id: String) async {
        waiting = (id, text, Date())
        guard !engine.replying, Date().timeIntervalSince(lastUsed) > Chat.freshAfter else { return }
        await open(id)
    }

    func takeWaiting() -> String? {
        guard let waiting else { return nil }
        self.waiting = nil
        return Prompts.waitingMessage(waiting.text, at: DateFormatter.localizedString(from: waiting.at, dateStyle: .medium, timeStyle: .short))
    }

    private func open(_ id: String) async {
        if engine.chat.id != id { consolidateCurrent() }
        lastUsed = Date()
        await engine.open(id)
    }

    func send(_ text: String, images: [Data] = [], files: [ChatFile] = [], fromIsland: Bool = false) {
        if fromIsland, let waiting, !engine.replying {
            self.waiting = nil
            Task {
                await open(waiting.id)
                send(text, images: images, files: files)
            }
            return
        }
        UserTurns.heard()
        if fromIsland, !engine.replying, Date().timeIntervalSince(lastUsed) > Chat.freshAfter {
            newChat()
        }
        lastUsed = Date()
        engine.send(text, images: images, files: files)
    }

    func newChat() {
        consolidateCurrent()
        engine.newChat()
    }

    func consolidateCurrent() {
        let current = engine.chat
        guard current.id != consolidatedChatID, current.messages.contains(where: { $0.role == .friday && !$0.text.isEmpty }) else { return }
        consolidatedChatID = current.id
        recalledByChat[current.id] = nil
        let transcript = current.messages.map { msg in
            let who = msg.role == .user ? "User" : "Friday"
            return "\(who): \(msg.text)"
        }.joined(separator: "\n")
        Task { await Memory.shared.consolidate(transcript: transcript) }
    }

    private func learn() {
        lastUsed = Date()
        let messages = engine.chat.messages
        guard let reply = messages.last(where: { $0.role == .friday }), reply.id != learned,
              let asked = messages.last(where: { $0.role == .user && $0.at <= reply.at }) else { return }
        learned = reply.id
        Log.write("chat: user=\(asked.text) | friday=\(reply.text.prefix(300))")
        Task {
            await Memory.shared.learn(user: asked.text, assistant: reply.text, actions: reply.actions)
        }
    }

    static func selftest() async -> Bool {
        let chat = Chat(folder: Config.home.appendingPathComponent("chats-selftest"))
        chat.send("What is seven times six? Then tell me which apps are open right now, in one short sentence.")
        for await replying in chat.engine.$replying.values where !replying { break }
        let answer = chat.engine.chat.messages.last { $0.role == .friday }?.text ?? ""
        print("chat answer: \(answer)")
        if let failure = chat.engine.failure { print("chat failure: \(failure)") }
        let saved = chat.engine.summaries.contains { $0.id == chat.engine.chat.id }
        return answer.contains("42") && chat.engine.failure == nil && saved
    }
}
