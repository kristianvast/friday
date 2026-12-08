import AppKit
import FridayUI

enum PluginHost {
    typealias Callback = @convention(c) (UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
    typealias Register = @convention(c) (Callback) -> Void

    struct Desk {
        var capture: (_ maxWidth: Double, _ quality: Double) async -> Data? = { try? await Screen.capture(maxWidth: $0, quality: $1) }
        var act: (_ name: String, _ arguments: JSON) async -> JSON = PluginHost.act
        var settle: () async -> Void = { await Screen.settle(limit: 0.5) }
    }

    private final class Reply: @unchecked Sendable { var value: JSON = [:] }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var currentDesk = Desk()
    nonisolated(unsafe) private static var currentSpeaker: ((String) -> Void)?
    nonisolated(unsafe) private static var generating: Task<JSON, Error>?

    @MainActor static var providerLeases = Set<String>()
    @MainActor private static var statusLease: String?
    @MainActor private static var notchWidgetLease: String?
    @MainActor private static var phaseBefore: AgentPhase?
    @MainActor static func clearStatus(owner: String) {
        if statusLease == owner { statusLease = nil; AppState.shared.nudge = "" }
    }
    @MainActor static func clearNotchWidget(owner: String) {
        if notchWidgetLease == owner { notchWidgetLease = nil; AppState.shared.notchWidget = nil }
    }

    static var desk: Desk {
        get { lock.withLock { currentDesk } }
        set { lock.withLock { currentDesk = newValue } }
    }

    static var speaker: ((String) -> Void)? {
        get { lock.withLock { currentSpeaker } }
        set { lock.withLock { currentSpeaker = newValue } }
    }

    static func cancel() {
        lock.withLock { generating }?.cancel()
    }

    static let callback: Callback = { request in
        let input = decodeJSON(Data(String(cString: request).utf8)) ?? [:]
        let reply = Reply()
        if input["op"] as? String == "cancel" {
            cancel()
        } else if Thread.isMainThread, input["op"] as? String == "model" {
            reply.value = MainActor.assumeIsolated { model(input) }
        } else if Thread.isMainThread {
            reply.value = ["error": "Call Friday from a background thread."]
        } else {
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                reply.value = await serve(input)
                done.signal()
            }
            done.wait()
        }
        return strdup(String(decoding: encodeJSON(reply.value), as: UTF8.self))
    }

    @MainActor private static func model(_ input: JSON) -> JSON {
        guard let lease = input["lease"] as? String, providerLeases.contains(lease) else { return ["error": "Inactive provider extension."] }
        return Provider.shared.setEndpoint(input, owner: lease)
    }

    private static func serve(_ input: JSON) async -> JSON {
        let number = { (key: String, fallback: Double) in (input[key] as? NSNumber)?.doubleValue ?? fallback }
        let text = (input["text"] as? String) ?? ""
        switch input["op"] as? String {
        case "capture":
            guard let jpeg = await desk.capture(number("maxWidth", 1440), number("quality", 0.7)) else { return ["error": "I can't see the screen right now."] }
            return ["jpeg": jpeg.base64EncodedString()]
        case "settle":
            await desk.settle()
            return [:]
        case "act":
            return await desk.act((input["name"] as? String) ?? "", (input["arguments"] as? JSON) ?? [:])
        case "model": return await model(input)
        case "provider":
            return await MainActor.run {
                ["available": Provider.shared.canUseComputerUse, "local": Provider.shared.usesLocal, "openAI": Provider.shared.usesOpenAIDrive]
            }
        case "generate":
            let model = await MainActor.run {
                Provider.shared.usesOpenAIDrive ? (Env.driveModel ?? Provider.openAIDriveModel) : Config.workerModel
            }
            let body = (input["body"] as? JSON) ?? [:]
            let request = Task { try await Vertex.stream(model: model, body: body) { _ in } }
            lock.withLock { generating = request }
            defer { lock.withLock { generating = nil } }
            do { return ["turn": try await request.value] }
            catch { return ["error": (error as? FridayError)?.message ?? error.localizedDescription] }
        case "say":
            let speak = speaker
            await MainActor.run { speak?(text) }
            return [:]
        case "status":
            await MainActor.run {
                let state = AppState.shared
                if let lease = input["lease"] as? String {
                    if providerLeases.contains(lease) { statusLease = text.isEmpty ? nil : lease; state.nudge = text }
                    return
                }
                if text.isEmpty {
                    state.actionText = ""
                    if let before = phaseBefore { state.phase = before; phaseBefore = nil }
                } else {
                    if phaseBefore == nil { phaseBefore = state.phase }
                    state.phase = .acting
                    state.actionText = String(text.prefix(70))
                }
            }
            return [:]
        case "tasks", "read", "reply", "answer":
            return await Subagents.shared.serve(input)
        case "handoff":
            let field = { (key: String) in input[key] as? String ?? "" }
            guard !field("runner").isEmpty else { return ["error": "Name the extension that runs this hand-off in runner."] }
            return await Subagents.shared.handOff(goal: field("goal"), folder: field("folder"), agent: field("agent"), runner: field("runner"))
        case "account":
            guard let gateway = Config.gatewayURL, let token = try? await Account.shared.idToken() else { return ["error": "Sign in to Friday Cloud first."] }
            return ["gateway": gateway.absoluteString, "token": token]
        case "notch":
            let lease = (input["lease"] as? String) ?? ""
            let clear = (input["clear"] as? Bool) ?? false
            let stateJSON = input["state"] as? JSON
            await MainActor.run {
                if clear {
                    if lease.isEmpty || notchWidgetLease == lease {
                        notchWidgetLease = nil
                        AppState.shared.notchWidget = nil
                    }
                    return
                }
                if let stateJSON {
                    if !lease.isEmpty { notchWidgetLease = lease }
                    AppState.shared.notchWidget = NotchWidgetState.from(stateJSON)
                }
            }
            return ["ok": true]
        case "log":
            Log.write("extension: \(text)")
            return [:]
        default:
            return ["error": "Friday has no op called \((input["op"] as? String) ?? "")."]
        }
    }

    static func act(_ name: String, _ arguments: JSON) async -> JSON {
        let number = { (key: String) in (arguments[key] as? NSNumber)?.doubleValue ?? 0 }
        let computer = Computer.shared
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result: JSON
                switch name {
                case "click", "double_click", "right_click":
                    result = computer.click(x: number("x"), y: number("y"), right: name == "right_click", double: name == "double_click")
                case "move":
                    result = computer.move(x: number("x"), y: number("y"))
                case "drag_and_drop":
                    result = computer.drag(fromX: number("start_x"), fromY: number("start_y"), toX: number("end_x"), toY: number("end_y"))
                case "type":
                    result = computer.typeText(((arguments["text"] as? String) ?? "") + ((arguments["press_enter"] as? Bool) == true ? "\n" : ""))
                case "hotkey":
                    result = computer.pressKeys(((arguments["keys"] as? [String]) ?? []).map(key).joined(separator: "+"))
                case "scroll":
                    let direction = (arguments["direction"] as? String) ?? "down", amount = max(1, number("magnitude_in_wheel_clicks")) / 5
                    result = computer.scroll(x: number("x"), y: number("y"), pages: ["up", "left"].contains(direction) ? -amount : amount, to: "",
                                             horizontal: ["left", "right"].contains(direction))
                case "wait":
                    Thread.sleep(forTimeInterval: min(5, max(0.2, number("seconds"))))
                    result = ["ok": true]
                default:
                    result = ["error": "There is no action called \(name)."]
                }
                continuation.resume(returning: Tools.finished(result))
            }
        }
    }

    private static func key(_ name: String) -> String {
        let plain = name.lowercased().replacingOccurrences(of: "_l", with: "").replacingOccurrences(of: "_r", with: "")
        switch plain {
        case "super", "meta", "command", "win": return "cmd"
        case "control": return "ctrl"
        case "alt": return "option"
        case "enter": return "return"
        case "plus": return "="
        case "minus": return "-"
        case "backspace": return "delete"
        case "page_up": return "pageup"
        case "page_down": return "pagedown"
        default: return plain
        }
    }
}
