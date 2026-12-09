import AppKit
import ApplicationServices
import Carbon
import FridayUI

@MainActor final class Writer {
    static let shared = Writer()
    private static let maxClarifyRounds = 2
    let overlay = WriterOverlay()
    private let fixture: Bool
    private var work: Task<Void, Never>?
    private var notice = ""
    private var accessibilityWoken = Set<pid_t>()
    private var lastWords: (text: String, app: String, at: Date)?
    private init(fixture: Bool = false) { self.fixture = fixture }

    func focusedElement() -> AXUIElement? {
        let key = NSApp.keyWindow.flatMap { overlay.contains($0) ? nil : $0 }
        guard let pid = key?.firstResponder is NSText ? getpid() : NSWorkspace.shared.frontmostApplication?.processIdentifier,
              !fixture || pid == getpid(), pid != getpid() || NSApp.keyWindow.map(overlay.contains) != true else { return nil }
        let app = AXUIElementCreateApplication(pid)
        guard let el: AXUIElement = app.read(kAXFocusedUIElementAttribute) ?? app.read(kAXFocusedWindowAttribute) else { return nil }
        var owner: pid_t = 0
        guard AXUIElementGetPid(el, &owner) == .success, owner == pid else { return nil }
        return el
    }

    func focused() -> AXUIElement? {
        guard let el = focusedElement(), el.secure || el.textInput else { return nil }
        return el
    }

    func editTarget() -> AXUIElement? {
        guard let el = focusedElement() else { return nil }
        if el.secure || el.textInput { return el }
        var pid: pid_t = 0
        if AXUIElementGetPid(el, &pid) == .success, pid != getpid(), accessibilityWoken.insert(pid).inserted {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            if let field = focused() { return field }
        }
        return el
    }

    private struct Target {
        let el: AXUIElement, pid: pid_t, text: String, selection: NSRange, rect: CGRect
        var paste = false
    }

    private func snapshot(_ el: AXUIElement) -> Target? {
        guard focusedElement() == el else { return nil }
        guard !el.secure else { status("Friday doesn’t read password fields.", el.anchor); return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(el, &pid) == .success else { return nil }
        if el.valueSettable, let text: String = el.read(kAXValueAttribute),
           let r = el.selection, r.location <= text.utf16.count, r.length <= text.utf16.count - r.location {
            return Target(el: el, pid: pid, text: text, selection: r, rect: el.anchor)
        }
        var rect = el.anchor
        if rect.height > 120 { rect = CGRect(x: rect.midX - 160, y: rect.minY + 48, width: 320, height: 0) }
        return Target(el: el, pid: pid, text: "", selection: NSRange(location: 0, length: 0), rect: rect, paste: true)
    }

    nonisolated private static let blankScalars = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "\u{200B}\u{200C}\u{200D}\u{FEFF}"))
    nonisolated private static func isBlank(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { blankScalars.contains($0) }
    }

    private enum Scope: String { case reply, selection, ask, edit, draft }
    private struct ClarifyTurn: Equatable { let question: String; let answer: String }
    private struct Request {
        let target: Target, instruction: String?, dictated: Bool, scope: Scope, range: NSRange, clarifications: [ClarifyTurn]
        init(_ t: Target, instruction: String?, dictated: Bool = false, clarifications: [ClarifyTurn] = []) {
            target = t; self.instruction = instruction; self.dictated = dictated; self.clarifications = clarifications
            let s = t.text as NSString
            var start = 0, end = 0
            s.getLineStart(&start, end: nil, contentsEnd: &end, for: NSRange(location: t.selection.location, length: 0))
            let line = NSRange(location: start, length: end - start)
            if t.selection.length > 0 { scope = .selection; range = t.selection }
            else if instruction != nil { scope = .edit; range = NSRange(location: 0, length: s.length) }
            else if s.substring(with: line).range(of: #"^\s*/f(?:\s|$)"#, options: .regularExpression) != nil {
                scope = .ask; range = line
            } else {
                scope = Writer.isBlank(t.text) ? .reply : .draft
                range = NSRange(location: 0, length: s.length)
            }
        }
    }
    private struct Replacement { let text: String; var insert = false; var erase = 0 }
    private enum Generation {
        case replace(Replacement)
        case clarify(String)
    }

    private func generate(_ r: Request) async throws -> Generation {
        let t = r.target, s = t.text as NSString
        let fieldEmpty = !t.paste && Self.isBlank(t.text)
        let before = s.substring(to: t.selection.location)
        let selected = s.substring(with: t.selection)
        let after = s.substring(from: NSMaxRange(t.selection))
        let parts = [before, selected, after].map(Capture.maskSecrets)
        let splitSafe = parts.joined() == Capture.maskSecrets(t.text)
        let practice = !fixture && t.pid == getpid()
        let app = NSRunningApplication(processIdentifier: t.pid)?.localizedName ?? ""
        let terminal = NSRunningApplication(processIdentifier: t.pid)?.bundleIdentifier.map { Capture.terminalApps.contains($0.lowercased()) } ?? false
        let reading = fixture || practice || terminal ? nil : await Task.detached { Capture.front() }.value
        try Task.checkCancellation()
        let local = practice ? "Message from Alex: \(practiceMessage)" : reading.map { "\($0.app) · \($0.title)\n\($0.content.suffix(3000))" } ?? ""
        var image: Data?
        if t.paste, !fixture, reading?.content.isEmpty ?? true {
            do {
                let jpeg = try await Screen.capture()
                ActivityStore.shared.keep(shot: jpeg, from: "writer")
                image = jpeg
            } catch { Log.write("writer: screen capture failed: \(error.localizedDescription)") }
            try Task.checkCancellation()
        }
        var recalled = Set<String>()
        let memory = Memory.shared.passiveRecall(for: [r.instruction ?? "", t.text, String(local.suffix(600))].joined(separator: "\n"), excluding: &recalled, limit: 5)
        let tail = before.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.last
        let unfinished = r.scope == .draft && after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && tail.map { CharacterSet.alphanumerics.contains($0) || $0 == "," } == true
        let canClarify = r.clarifications.count < Self.maxClarifyRounds
        let clarifyJSON: [JSON] = r.clarifications.map {
            ["question": Capture.maskSecrets($0.question), "answer": Capture.maskSecrets($0.answer)]
        }
        let data: JSON = [
            "scope": r.scope.rawValue,
            "app": app,
            "field_empty": fieldEmpty,
            "field_unreadable": t.paste,
            "input": Capture.maskSecrets(r.instruction ?? ""),
            "dictated": r.dictated,
            "draft_ends_unfinished": unfinished,
            "can_clarify": canClarify,
            "clarifications": clarifyJSON,
            "field": fieldEmpty ? "" : (splitSafe ? "\(parts[0])⟦caret⟧\(parts[1])\(parts[2])" : Capture.maskSecrets(t.text)),
            "selection": splitSafe ? parts[1] : "[redacted]",
            "window": focusedElement() == t.el ? Capture.maskSecrets(local) : "",
            "memory": Capture.maskSecrets(memory),
            "style": Capture.maskSecrets(Memory.shared.core)
        ]
        let reply = try await Vertex.structured(model: Config.writerModel, instruction: Prompts.writer, prompt: String(decoding: encodeJSON(data), as: UTF8.self), images: image.map { [$0] } ?? [], tools: Tools.writer, timeout: 8)
        let op = reply["operation"] as? String ?? ""
        if op == "clarify" {
            let question = (reply["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if canClarify, !question.isEmpty {
                return .clarify(String(question.prefix(160)))
            }
            throw FridayError(question.isEmpty ? "Need more detail to write this." : String(question.prefix(80)))
        }
        if op == "none" {
            throw FridayError((reply["text"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(60)) } ?? "Nothing here to write.")
        }
        guard let text = reply["text"] as? String,
              op == "replace" || (op == "insert" && (r.scope == .draft || r.scope == .edit || t.paste))
        else {
            Log.write("writer: model answered operation=\(op.isEmpty ? "missing" : op) for scope=\(r.scope.rawValue)")
            throw FridayError("Friday couldn’t prepare a replacement.")
        }
        if unfinished, op == "replace", text.hasPrefix(t.text), text.count > t.text.count {
            return .replace(Replacement(text: String(text.dropFirst(t.text.count)), insert: true))
        }
        let erase = t.paste && op == "replace" ? (reply["typed"] as? String ?? "").count : 0
        return .replace(Replacement(text: text, insert: op == "insert" && !fieldEmpty, erase: erase))
    }

    private func ownFocus(for pid: pid_t) -> (NSWindow?, NSResponder?) {
        guard pid == getpid() else { return (nil, nil) }
        let window = NSApp.keyWindow
        let responder = (window?.firstResponder as? NSTextView)?.delegate as? NSResponder ?? window?.firstResponder
        return (window, responder)
    }

    private func restoreFocus(to el: AXUIElement, ownWindow: NSWindow?, ownResponder: NSResponder?, selection: NSRange) async -> Target? {
        if let ownWindow {
            ownWindow.makeKeyAndOrderFront(nil)
            if focusedElement() != el, let ownResponder {
                ownWindow.makeFirstResponder(ownResponder)
                if let restored = focusedElement(), restored == el { restored.select(selection) }
            }
        }
        func settle() async { for _ in 0..<40 where focusedElement() != el { try? await Task.sleep(for: .milliseconds(25)) } }
        await settle()
        var pid: pid_t = 0
        guard focusedElement() != el, ownWindow == nil, AXUIElementGetPid(el, &pid) == .success else { return snapshot(el) }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(el, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        await settle()
        if focusedElement() == el { el.select(selection); return snapshot(el) }
        var owner: pid_t = 0
        guard el.read(kAXRoleAttribute, as: String.self) == nil, let now = focused(),
              AXUIElementGetPid(now, &owner) == .success, owner == pid else { return nil }
        Log.write("writer: original field was replaced; using the field now focused in the same app")
        return snapshot(now)
    }

    private func lostField(_ words: String, at rect: CGRect, _ what: String) {
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"
        let role = focusedElement()?.read(kAXRoleAttribute, as: String.self) ?? "nothing"
        Log.write("writer: \(what) cancelled: original field no longer focused (front \(front), focused \(role))")
        cancel()
        guard !words.isEmpty else { status("The original field is no longer focused.", rect); return }
        _ = Clipboard.put(words)
        status("The field lost focus. Your words are on the clipboard.", rect)
    }

    func edit(_ el: AXUIElement) {
        openEdit(el, generator: nil)
    }

    private func openEdit(_ el: AXUIElement, generator: ((Request) async throws -> Generation)? = nil) {
        guard work == nil, let t = snapshot(el) else { return }
        let (ownWindow, ownResponder) = ownFocus(for: t.pid)
        overlay.edit(at: t.rect, submit: { [weak self] instruction, dictated in
            Task { @MainActor in
                guard let self else { return }
                if !instruction.isEmpty {
                    self.lastWords = (instruction, NSRunningApplication(processIdentifier: t.pid)?.localizedName ?? "", Date())
                }
                guard let current = await self.restoreFocus(to: el, ownWindow: ownWindow, ownResponder: ownResponder, selection: t.selection) else {
                    self.lostField(instruction, at: t.rect, "edit"); return
                }
                self.start(current, instruction: instruction.isEmpty ? nil : instruction, dictated: dictated,
                           gesture: instruction.isEmpty ? "tap" : dictated ? "dictate" : "twice",
                           ownWindow: ownWindow, ownResponder: ownResponder, generator: generator)
            }
        }, close: { [weak self] in self?.cancel() })
    }

    private func start(_ t: Target, instruction: String?, dictated: Bool = false, clarifications: [ClarifyTurn] = [], gesture: String? = nil,
                       ownWindow: NSWindow? = nil, ownResponder: NSResponder? = nil,
                       generator: ((Request) async throws -> Generation)? = nil) {
        guard work == nil else { return }
        notice = ""
        overlay.thinking(at: t.rect) { [weak self] in self?.cancel() }
        let r = Request(t, instruction: instruction, dictated: dictated, clarifications: clarifications)
        let began = Date()
        let app = NSRunningApplication(processIdentifier: t.pid)?.localizedName ?? "pid \(t.pid)"
        let fieldSummary = t.paste ? "unreadable" : Self.isBlank(t.text) ? "empty" : "\(t.text.count) chars"
        func log(_ outcome: String) {
            Log.write("writer: \(app) scope=\(r.scope.rawValue) field=\(fieldSummary) \(outcome) (\(Int(Date().timeIntervalSince(began) * 1000)) ms)")
        }
        work = Task {
            defer { if !Task.isCancelled { work = nil } }
            do {
                let result = try await (generator ?? generate)(r)
                try Task.checkCancellation()
                switch result {
                case .clarify(let question):
                    log("clarify round \(clarifications.count + 1): \(question)")
                    overlay.hideIndicator()
                    var messages: [WriterOverlay.ChatMessage] = []
                    if let instruction, !instruction.isEmpty {
                        messages.append(.init(fromUser: true, text: instruction))
                    }
                    for turn in clarifications {
                        messages.append(.init(fromUser: false, text: turn.question))
                        messages.append(.init(fromUser: true, text: turn.answer))
                    }
                    overlay.clarify(at: t.rect, messages: messages, question: question, submit: { [weak self] answer, _ in
                        Task { @MainActor in
                            guard let self else { return }
                            guard let current = await self.restoreFocus(to: t.el, ownWindow: ownWindow, ownResponder: ownResponder, selection: t.selection) else {
                                self.lostField(answer, at: t.rect, "clarify"); return
                            }
                            self.start(current, instruction: instruction, dictated: dictated,
                                       clarifications: clarifications + [ClarifyTurn(question: question, answer: answer)],
                                       gesture: gesture, ownWindow: ownWindow, ownResponder: ownResponder, generator: generator)
                        }
                    }, close: { [weak self] in self?.cancel() })
                case .replace(let replacement):
                    guard !replacement.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw FridayError("Friday returned no text.")
                    }
                    let range = replacement.insert ? t.selection : r.range
                    if try await deliver(replacement.text, to: t, range: range, erase: replacement.erase) {
                        log("\(replacement.insert ? "inserted" : "replaced") \(replacement.text.count) chars")
                        overlay.hideIndicator()
                        overlay.dismissEditor()
                        if generator == nil, t.pid != getpid(), let instruction, !instruction.isEmpty {
                            let window = t.el.read(kAXWindowAttribute, as: AXUIElement.self)?.read(kAXTitleAttribute, as: String.self) ?? ""
                            let input = ([instruction] + clarifications.map(\.answer)).joined(separator: "\n")
                            Task { await Memory.shared.learnWriting(app: app, window: window, input: input, dictated: dictated, text: t.paste ? "" : t.text) }
                        }
                        if let gesture {
                            Task {
                                try? await Task.sleep(for: .seconds(1.2))
                                Onboarding.shared.noteGesture(gesture)
                            }
                        }
                    } else {
                        log("left result on clipboard, edit unconfirmed")
                        overlay.dismissEditor()
                        status("Result on clipboard — the edit couldn’t be confirmed.", t.rect)
                    }
                }
            } catch {
                if Task.isCancelled { log("cancelled"); return }
                let message = (error as? FridayError)?.message ?? "Couldn’t finish writing. Try again."
                log("stopped: \(message)\((error as? FridayError) == nil ? " [\(error)]" : "")")
                overlay.dismissEditor()
                status(message, t.rect)
            }
        }
    }

    private func status(_ text: String, _ rect: CGRect) {
        notice = text
        overlay.status(text, at: rect)
    }
    private func cancel() {
        work?.cancel(); work = nil
        overlay.hideIndicator(); overlay.dismissEditor()
    }

    private func deliver(_ text: String, to t: Target, range: NSRange, erase: Int) async throws -> Bool {
        let expected = (t.text as NSString).replacingCharacters(in: range, with: text)
        func value() -> String? {
            guard focusedElement() == t.el, !t.el.secure else { return nil }
            return t.el.read(kAXValueAttribute)
        }
        func copied() -> Bool { _ = Clipboard.put(text); return false }
        let whole = range == NSRange(location: 0, length: (t.text as NSString).length)
        func pasteBlind() async throws -> Bool {
            guard !fixture, focusedElement() == t.el, whole || t.el.selection == range else { return copied() }
            let old = Clipboard(), revision = Clipboard.put(text)
            defer { if NSPasteboard.general.changeCount == revision { old.restore() } }
            if whole, range.length > 0 {
                for _ in 0..<range.length {
                    sendKey(CGKeyCode(kVK_Delete), flags: [], to: nil)
                    sendKey(CGKeyCode(kVK_ForwardDelete), flags: [], to: nil)
                }
                try await Task.sleep(for: .milliseconds(60))
            }
            sendKey(CGKeyCode(kVK_ANSI_V), to: nil)
            try await Task.sleep(for: .milliseconds(300))
            return true
        }
        if t.paste {
            guard focusedElement() == t.el else { return copied() }
            let old = Clipboard(), revision = Clipboard.put(text)
            defer { if NSPasteboard.general.changeCount == revision { old.restore() } }
            if erase > 0 {
                for _ in 0..<erase { sendKey(CGKeyCode(kVK_Delete), flags: [], to: nil) }
                try await Task.sleep(for: .milliseconds(60))
            }
            sendKey(CGKeyCode(kVK_ANSI_V), to: nil)
            try await Task.sleep(for: .milliseconds(300))
            return true
        }
        guard value() == t.text else { return copied() }
        if expected == t.text { return true }
        t.el.select(range)
        if value() == t.text, t.el.selection == range {
            AXUIElementSetAttributeValue(t.el, kAXSelectedTextAttribute as CFString, text as CFString)
            if value() == expected { return true }
            try await Task.sleep(for: .milliseconds(80))
            if value() == expected { return true }
        }
        if let now = value(), now != t.text { return true }
        guard !fixture, value() == t.text else { return copied() }
        if t.el.selection != range {
            t.el.select(range)
            if t.el.selection != range, range == NSRange(location: 0, length: t.text.utf16.count),
               value() == t.text, t.el.selection == t.selection {
                sendKey(CGKeyCode(kVK_ANSI_A), to: t.pid)
                try await Task.sleep(for: .milliseconds(60))
            }
        }
        guard value() == t.text, t.el.selection == range else { return try await pasteBlind() }
        let old = Clipboard(), revision = Clipboard.put(text)
        var keep = false
        defer { if !keep, NSPasteboard.general.changeCount == revision { old.restore() } }
        try await Task.sleep(for: .milliseconds(35))
        guard NSPasteboard.general.changeCount == revision else { throw FridayError("Clipboard changed. Paste cancelled.") }
        guard value() == t.text, t.el.selection == range else { keep = true; return false }
        sendKey(CGKeyCode(kVK_ANSI_V), to: t.pid)
        for _ in 0..<12 {
            try await Task.sleep(for: .milliseconds(40))
            if value() == expected { return true }
        }
        if let now = value(), now != t.text { return true }
        return try await pasteBlind()
    }

    private static let noField = "No text field is focused. Ask the user to click into the field first."

    var recentWords: String {
        guard let lastWords, Date().timeIntervalSince(lastWords.at) < 15 * 60 else { return "" }
        return Prompts.editBarWords(Capture.maskSecrets(lastWords.text), app: lastWords.app, minutes: Int(Date().timeIntervalSince(lastWords.at) / 60))
    }

    func readField() -> JSON {
        guard let el = focused(), let t = snapshot(el) else { return ["error": Self.noField] }
        let app = NSRunningApplication(processIdentifier: t.pid)?.localizedName ?? ""
        if t.paste { return ["app": app, "note": "This field's text can't be read; look at the screen instead. write_text still inserts at the cursor."] }
        return ["app": app, "text": Capture.maskSecrets(t.text), "selected": Capture.maskSecrets((t.text as NSString).substring(with: t.selection))]
    }

    func write(_ text: String, whole: Bool) async -> JSON {
        guard work == nil else { return ["error": "The writer is busy in that field."] }
        guard !text.isEmpty else { return ["error": "No text to write."] }
        guard let el = focused(), let t = snapshot(el) else { return ["error": Self.noField] }
        let app = NSRunningApplication(processIdentifier: t.pid)?.localizedName ?? ""
        let range = whole ? NSRange(location: 0, length: (t.text as NSString).length) : t.selection
        do {
            guard try await deliver(text, to: t, range: range, erase: 0) else {
                return ["error": "Couldn't confirm the edit in \(app); the text is on the clipboard."]
            }
            Log.write("writer: write_text \(app) \(whole ? "replaced field" : t.selection.length > 0 ? "replaced selection" : "inserted") \(text.count) chars")
            var result: JSON = ["app": app, "written": text.count]
            if whole, t.paste { result["note"] = "The field could not be read, so the text was inserted at the cursor instead of replacing it." }
            return result
        } catch { return ["error": (error as? FridayError)?.message ?? error.localizedDescription] }
    }

    private func sendKey(_ key: CGKeyCode, flags: CGEventFlags = .maskCommand, to pid: pid_t?) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = flags
            if let pid { event?.postToPid(pid) } else { event?.post(tap: .cghidEventTap) }
        }
    }
}

extension Writer {
    static func selftest() async -> Bool {
        let probe = AXUIElementCreateApplication(getpid())
        let other = AXUIElementCreateSystemWide()
        func gesture(_ name: String, _ expected: [[TalkKey.Action]], _ steps: (inout TalkKey.Gesture) -> [[TalkKey.Action]]) -> Bool {
            var machine = TalkKey.Gesture()
            let got = steps(&machine)
            if got != expected { print("writer gesture \(name): \(got)") }
            return got == expected
        }
        let gestures = [
            gesture("tap in field", [[], [], [], [.toggle]]) { [$0.press(.field(probe), 0), $0.release(0.05), $0.tick(0.49), $0.tick(0.51)] },
            gesture("slow double tap", [[], [], [], [.edit(probe)]]) { [$0.press(.field(probe), 0), $0.release(0.05), $0.press(.field(probe), 0.42), $0.release(0.47)] },
            gesture("double tap without field", [[], [], [], [], []]) { [$0.press(.voice, 0), $0.release(0.05), $0.press(.voice, 0.2), $0.release(0.25), $0.tick(1)] },
            gesture("double tap", [[], [], [], [.edit(probe)]]) { [$0.press(.field(probe), 0), $0.release(0.05), $0.press(.field(probe), 0.15), $0.release(0.2)] },
            gesture("double tap as focus moves", [[], [], [], [.edit(other)]]) { [$0.press(.field(probe), 0), $0.release(0.05), $0.press(.field(other), 0.15), $0.release(0.2)] },
            gesture("hold in field", [[], [.press], [.release(true)]]) { [$0.press(.field(probe), 0), $0.tick(0.41), $0.release(1)] },
            gesture("chord", [[], [], []]) { [$0.press(.voice, 0), $0.shortcut(), $0.release(0.05)] },
            gesture("chord after tap", [[], [], [], []]) { [$0.press(.field(probe), 0), $0.release(0.05), $0.shortcut(), $0.tick(0.5)] },
            gesture("tap without field", [[], [], [.toggle]]) { [$0.press(.voice, 0), $0.release(0.05), $0.tick(0.5)] },
            gesture("tap in conversation", [[], [.press, .release(false)]]) { [$0.press(.conversation, 0), $0.release(0.05)] },
            gesture("voice hold", [[], [.press], [.release(true)]]) { [$0.press(.voice, 0), $0.tick(0.41), $0.release(1)] },
            gesture("editor dictate", [[], [.record], [.submit]]) { [$0.press(.editor, 0), $0.tick(0.41), $0.release(1)] },
            gesture("editor tap sends", [[], [.send]]) { [$0.press(.editor, 0), $0.release(0.1)] },
            gesture("slow chord", [[], [], [], []]) { [$0.press(.voice, 0), $0.tick(0.3), $0.shortcut(), $0.release(0.35)] },
            gesture("chord after hold", [[], [.press], [.cancel], []]) { [$0.press(.voice, 0), $0.tick(0.41), $0.shortcut(), $0.release(1)] },
        ].allSatisfy { $0 }

        func until(_ condition: () -> Bool) async -> Bool {
            for _ in 0..<150 {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return condition()
        }
        let previous = NSWorkspace.shared.frontmostApplication
        let saved = Clipboard()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 230), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.title = "Friday writer selftest"
        window.isReleasedWhenClosed = false
        let view = NSTextView(frame: CGRect(x: 20, y: 90, width: 380, height: 120))
        let field = NSTextField(frame: CGRect(x: 20, y: 52, width: 380, height: 24))
        let secure = NSSecureTextField(frame: CGRect(x: 20, y: 18, width: 380, height: 24))
        [view, field, secure].forEach { window.contentView?.addSubview($0) }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let writer = Writer(fixture: true)
        defer {
            writer.cancel()
            window.close()
            saved.restore()
            previous?.activate()
        }
        guard await until({ NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() && window.isKeyWindow }) else {
            print("writer: fixture window never took focus")
            return false
        }

        func target(_ text: String, _ selection: NSRange) async -> Target? {
            view.string = text
            window.makeFirstResponder(view)
            view.setSelectedRange(selection)
            guard await until({ writer.focused().map { $0.read(kAXValueAttribute, as: String.self) == text && $0.selection == selection } ?? false }),
                  let el = writer.focused() else { return nil }
            return writer.snapshot(el)
        }
        func run(_ name: String, _ text: String, _ selection: NSRange, instruction: String? = nil, scope: Scope,
                 expect: String, _ produce: @escaping () -> Replacement) async -> Bool {
            guard let target = await target(text, selection) else { print("writer \(name): no target"); return false }
            var seen: Scope?
            writer.start(target, instruction: instruction) { request in
                seen = request.scope
                return .replace(produce())
            }
            let task = writer.work
            await task?.value
            let ok = seen == scope && view.string == expect
            if !ok { print("writer \(name): scope \(String(describing: seen)), text \(view.string.debugDescription), notice \(writer.notice)") }
            return ok
        }

        let reply = await run("reply", "", NSRange(location: 0, length: 0), scope: .reply, expect: "Sounds good, see you at 3.") {
            Replacement(text: "Sounds good, see you at 3.")
        }
        let fix = await run("fix", "i can meet tomorow.", NSRange(location: 19, length: 0), scope: .draft, expect: "I can meet tomorrow.") {
            Replacement(text: "I can meet tomorrow.")
        }
        let selection = await run("selection", "Hello wrld, how are you?", NSRange(location: 6, length: 4), scope: .selection,
                                  expect: "Hello world, how are you?") { Replacement(text: "world") }
        let extend = await run("continue", "Let's meet at", NSRange(location: 13, length: 0), scope: .draft,
                               expect: "Let's meet at 3 pm tomorrow.") { Replacement(text: " 3 pm tomorrow.", insert: true) }
        let ask = await run("ask", "Notes\n/f what is 6 times 7", NSRange(location: 26, length: 0), scope: .ask, expect: "Notes\n42") {
            Replacement(text: "42")
        }
        let edit = await run("edit", "hey can u send it", NSRange(location: 17, length: 0), instruction: "make it formal", scope: .edit,
                             expect: "Could you please send it?") { Replacement(text: "Could you please send it?") }

        var editPanel = false
        if await target("lunch?", NSRange(location: 6, length: 0)) != nil, let el = writer.focused() {
            var seenInstruction: String?
            writer.openEdit(el) { request in
                seenInstruction = request.instruction
                return .replace(Replacement(text: "Yes, 12 works!"))
            }
            if await until({ writer.overlay.editing }) {
                writer.overlay.submitForTest("say yes at 12", dictated: true)
                _ = await until({ view.string == "Yes, 12 works!" })
                editPanel = seenInstruction == "say yes at 12" && view.string == "Yes, 12 works!" && !writer.overlay.editing
            }
            if !editPanel { print("writer editPanel: instruction=\(String(describing: seenInstruction)) text=\(view.string.debugDescription) notice=\(writer.notice)") }
        }

        var guessPanel = false
        if await target("", NSRange(location: 0, length: 0)) != nil, let el = writer.focused() {
            var seen: Request?
            writer.openEdit(el) { request in
                seen = request
                return .replace(Replacement(text: "On my way!"))
            }
            if await until({ writer.overlay.editing }) {
                writer.overlay.dictateCancel()
                writer.overlay.send()
                _ = await until({ view.string == "On my way!" })
                guessPanel = seen?.instruction == nil && seen?.scope == .reply && !writer.overlay.editing
            }
            if !guessPanel { print("writer guessPanel: request=\(String(describing: seen?.instruction)) text=\(view.string.debugDescription) notice=\(writer.notice)") }
        }

        var clarifyTap = false
        if let t = await target("", NSRange(location: 0, length: 0)) {
            let (ownWindow, ownResponder) = writer.ownFocus(for: t.pid)
            var seenTurns: [ClarifyTurn] = []
            writer.start(t, instruction: nil, ownWindow: ownWindow, ownResponder: ownResponder) { request in
                seenTurns = request.clarifications
                if request.clarifications.isEmpty { return .clarify("11:00 or 2:30?") }
                return .replace(Replacement(text: "2:30 works for me!"))
            }
            if await until({ writer.overlay.editing && writer.overlay.clarifyQuestion == "11:00 or 2:30?" }) {
                writer.overlay.submitForTest("2:30 works", dictated: false)
                _ = await until({ view.string == "2:30 works for me!" })
                clarifyTap = seenTurns == [ClarifyTurn(question: "11:00 or 2:30?", answer: "2:30 works")]
                    && view.string == "2:30 works for me!" && !writer.overlay.editing
            }
            if !clarifyTap { print("writer clarifyTap: turns=\(seenTurns) text=\(view.string.debugDescription) q=\(String(describing: writer.overlay.clarifyQuestion))") }
        }

        var clarifyEdit = false
        if await target("hey", NSRange(location: 3, length: 0)) != nil, let el = writer.focused() {
            var rounds = 0
            writer.openEdit(el) { request in
                rounds += 1
                if request.clarifications.isEmpty { return .clarify("Formal or casual?") }
                if request.clarifications.count == 1 { return .clarify("Include Sara?") }
                return .replace(Replacement(text: "Hey! 2:30 works, let's loop in Sara."))
            }
            if await until({ writer.overlay.editing }) {
                writer.overlay.submitForTest("reply to alex", dictated: false)
                if await until({ writer.overlay.editing && writer.overlay.clarifyQuestion == "Formal or casual?" }) {
                    writer.overlay.submitForTest("casual", dictated: false)
                    if await until({ writer.overlay.editing && writer.overlay.clarifyQuestion == "Include Sara?" }) {
                        writer.overlay.submitForTest("yes", dictated: true)
                        _ = await until({ view.string == "Hey! 2:30 works, let's loop in Sara." })
                        clarifyEdit = rounds == 3 && view.string == "Hey! 2:30 works, let's loop in Sara." && !writer.overlay.editing
                    }
                }
            }
            if !clarifyEdit { print("writer clarifyEdit: rounds=\(rounds) text=\(view.string.debugDescription) q=\(String(describing: writer.overlay.clarifyQuestion))") }
        }

        var clarifyCancel = false
        if let t = await target("keep me", NSRange(location: 7, length: 0)) {
            let (ownWindow, ownResponder) = writer.ownFocus(for: t.pid)
            writer.start(t, instruction: "rewrite", ownWindow: ownWindow, ownResponder: ownResponder) { _ in
                .clarify("Shorter or warmer?")
            }
            if await until({ writer.overlay.editing && writer.overlay.clarifyQuestion == "Shorter or warmer?" }) {
                writer.cancel()
                clarifyCancel = !writer.overlay.editing && writer.overlay.clarifyQuestion == nil && view.string == "keep me"
            }
            if !clarifyCancel { print("writer clarifyCancel: editing=\(writer.overlay.editing) text=\(view.string.debugDescription)") }
        }

        secure.stringValue = "hunter2"
        window.makeFirstResponder(secure)
        var refused = false
        if await until({ writer.focused()?.secure == true }), let el = writer.focused() {
            writer.edit(el)
            refused = writer.work == nil && !writer.overlay.editing && secure.stringValue == "hunter2" && writer.notice.contains("password")
        }
        if !refused { print("writer secure: notice \(writer.notice)") }

        var moved = false
        if let target = await target("Keep this draft", NSRange(location: 15, length: 0)) {
            writer.start(target, instruction: nil) { _ in
                window.makeFirstResponder(field)
                return .replace(Replacement(text: "Replaced while away"))
            }
            let task = writer.work
            await task?.value
            moved = view.string == "Keep this draft" && field.stringValue.isEmpty
                && NSPasteboard.general.string(forType: .string) == "Replaced while away" && writer.notice.contains("clipboard")
        }
        if !moved { print("writer moved: text \(view.string.debugDescription), notice \(writer.notice)") }

        var tools = false
        if await target("Hi team, lunch at noon", NSRange(location: 3, length: 4)) != nil {
            let read = writer.readField()
            _ = await writer.write("folks", whole: false)
            let inserted = view.string == "Hi folks, lunch at noon"
            let result = await writer.write("Lunch moved to 1.", whole: true)
            tools = read["selected"] as? String == "team" && inserted && view.string == "Lunch moved to 1." && result["error"] == nil
            if !tools { print("writer tools: read \(read) text \(view.string.debugDescription) result \(result)") }
        }

        var live = false
        let draft = "i can meet tomorow at 3 if that work for you."
        if let target = await target(draft, NSRange(location: (draft as NSString).length, length: 0)) {
            do {
                let result = try await writer.generate(Request(target, instruction: nil))
                if case .replace(let replacement) = result {
                    print("writer live: \(replacement.text)")
                    live = !replacement.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && replacement.text != draft
                } else {
                    print("writer live: unexpected clarify")
                }
            } catch {
                print("writer live failed: \(error.localizedDescription)")
            }
        }
        print("writer: gestures \(gestures) reply \(reply) fix \(fix) selection \(selection) continue \(extend) ask \(ask) edit \(edit) editPanel \(editPanel) guessPanel \(guessPanel) clarifyTap \(clarifyTap) clarifyEdit \(clarifyEdit) clarifyCancel \(clarifyCancel) secure \(refused) moved \(moved) tools \(tools) live \(live)")
        return gestures && reply && fix && selection && extend && ask && edit && editPanel && guessPanel && clarifyTap && clarifyEdit && clarifyCancel && refused && moved && tools && live
    }
}
