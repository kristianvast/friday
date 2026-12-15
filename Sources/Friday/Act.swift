import AppKit
import FridayUI

@MainActor
final class Act {
    static let shared = Act()
    static let quietPeriod: TimeInterval = 1
    static let confirmSeconds = 3
    static let stopNote = "The user pressed Escape twice to stop you. Stop the task now and take no more screen actions until they ask again."

    var stopped: () -> Void = {}
    private(set) var stoppedAt = Date.distantPast
    private var lastUserInput = Date.distantPast
    private var lastKeyOrClick = Date.distantPast
    private var lastEscape = Date.distantPast
    private var running = false
    private var idle: Task<Void, Never>?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var drawing = ""

    enum Step {
        case move(Double, Double)
        case click(Double, Double, right: Bool, double: Bool)
        case drag(Double, Double, Double, Double)
        case scroll(Double, Double, pages: Double, edge: String, horizontal: Bool)
        case type(String)
        case keys(String)
        case wait(Double)
        case confirm(Double, Double, String)
        case circle(Double, Double, Double)
        case box(Double, Double, Double, Double)
        case arrow(Double, Double, Double, Double)
        case label(Double, Double, String)
        case clear

        init?(_ line: String) {
            let verb = line.prefix { !$0.isWhitespace }.lowercased()
            let rest = line.dropFirst(verb.count).trimmingCharacters(in: .whitespaces)
            let words = rest.split(separator: " ", maxSplits: 1).map(String.init)
            let numbers = Step.numbers(rest)
            let point = Step.numbers(words.first ?? "")
            let text = words.count > 1 ? words[1] : ""
            switch verb {
            case "move" where numbers.count == 2: self = .move(numbers[0], numbers[1])
            case "click" where numbers.count == 2: self = .click(numbers[0], numbers[1], right: false, double: false)
            case "right" where numbers.count == 2: self = .click(numbers[0], numbers[1], right: true, double: false)
            case "double" where numbers.count == 2: self = .click(numbers[0], numbers[1], right: false, double: true)
            case "drag" where numbers.count == 4: self = .drag(numbers[0], numbers[1], numbers[2], numbers[3])
            case "scroll", "hscroll":
                guard point.count == 2 else { return nil }
                let edge = ["top", "bottom"].contains(text.lowercased()) ? text.lowercased() : ""
                guard let pages = edge.isEmpty ? Double(text) : 0, edge.isEmpty ? pages != 0 : true else { return nil }
                self = .scroll(point[0], point[1], pages: pages, edge: edge, horizontal: verb == "hscroll")
            case "type" where !rest.isEmpty: self = .type(rest.replacingOccurrences(of: "\\n", with: "\n"))
            case "keys" where !rest.isEmpty: self = .keys(rest)
            case "wait" where numbers.count == 1 && numbers[0] >= 0: self = .wait(min(numbers[0], 10_000))
            case "confirm" where point.count == 2 && !text.isEmpty: self = .confirm(point[0], point[1], text)
            case "circle" where numbers.count == 3 && numbers[2] > 0: self = .circle(numbers[0], numbers[1], numbers[2])
            case "box" where numbers.count == 4: self = .box(numbers[0], numbers[1], numbers[2], numbers[3])
            case "arrow" where numbers.count == 4: self = .arrow(numbers[0], numbers[1], numbers[2], numbers[3])
            case "label" where point.count == 2 && !text.isEmpty: self = .label(point[0], point[1], text)
            case "clear" where rest.isEmpty: self = .clear
            default: return nil
            }
            if let outside = coordinates.first(where: { !(0...1000).contains($0) }) {
                Log.write("act: coordinate \(outside) outside 0-1000 in '\(line)'")
                return nil
            }
        }

        private var coordinates: [Double] {
            switch self {
            case .move(let x, let y), .click(let x, let y, _, _), .scroll(let x, let y, _, _, _), .confirm(let x, let y, _), .label(let x, let y, _), .circle(let x, let y, _): return [x, y]
            case .drag(let a, let b, let c, let d), .box(let a, let b, let c, let d), .arrow(let a, let b, let c, let d): return [a, b, c, d]
            case .type, .keys, .wait, .clear: return []
            }
        }

        var isDrawing: Bool {
            switch self {
            case .circle, .box, .arrow, .label, .clear: return true
            default: return false
            }
        }

        private static func numbers(_ text: String) -> [Double] {
            guard let pattern = try? NSRegularExpression(pattern: "-?\\d+(\\.\\d+)?") else { return [] }
            let range = NSRange(text.startIndex..., in: text)
            return pattern.matches(in: text, range: range).compactMap { Range($0.range, in: text).flatMap { Double(text[$0]) } }
        }
    }

    func run(_ script: String) async -> JSON {
        if Date().timeIntervalSince(stoppedAt) < 5 { return ["error": Self.stopNote] }
        let lines = script.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return ["error": "Send at least one command line."] }
        var steps: [Step] = []
        for (index, line) in lines.enumerated() {
            guard let step = Step(line) else { return ["error": "Line \(index + 1) \"\(line)\" is not a valid command; nothing ran. Coordinates run 0-1000."] }
            steps.append(step)
        }
        running = true
        watch()
        defer {
            running = false
            watch()
        }
        let began = Date()
        drawing = ""
        var done: [String] = []
        var paused: TimeInterval = 0
        for (index, step) in steps.enumerated() {
            let waited = Date()
            guard await quiet(since: began) else {
                return stoppedAt > began ? ["error": Self.stopNote, "done": done]
                    : ["error": "The user kept using the mouse or keyboard, so lines \(index + 1) and on did not run. Look at the screen and ask before going on.", "done": done]
            }
            paused += Date().timeIntervalSince(waited)
            let result = await perform(step)
            if let error = result["error"] {
                return ["error": "Line \(index + 1) \"\(lines[index])\": \(error)", "done": done]
            }
            done.append(Self.summary(lines[index], result))
        }
        if !drawing.isEmpty { InkOverlay.shared.feed(drawing, done: true) }
        var result: JSON = ["ok": true, "done": done]
        if steps.contains(where: { !$0.isDrawing }) {
            await Screen.settle()
            result["front"] = await Tools.offMain { Computer.shared.front() }
        }
        if paused > 0.3 { result["note"] = "Paused \(String(format: "%.1f", paused)) s while the user used the mouse or keyboard; the screen may have changed, so check the screenshot before going on." }
        return result
    }

    private static func summary(_ line: String, _ result: JSON) -> String {
        if let clicked = result["clicked"] as? String { return "\(line) -> \(clicked)" }
        if let field = result["typed_into"] as? String { return "\(line.prefix(40)) -> into \(field)" }
        if let front = result["front"] as? String { return "\(line) -> \(front)" }
        return line
    }

    private func perform(_ step: Step) async -> JSON {
        let computer = Computer.shared
        switch step {
        case .move(let x, let y): return await Tools.offMain { computer.move(x: x, y: y) }
        case .click(let x, let y, let right, let double): return await Tools.offMain { computer.click(x: x, y: y, right: right, double: double) }
        case .drag(let a, let b, let c, let d): return await Tools.offMain { computer.drag(fromX: a, fromY: b, toX: c, toY: d) }
        case .scroll(let x, let y, let pages, let edge, let horizontal): return await Tools.offMain { computer.scroll(x: x, y: y, pages: pages, to: edge, horizontal: horizontal) }
        case .type(let text): return await Tools.offMain { computer.typeText(text) }
        case .keys(let keys): return await Tools.offMain { computer.pressKeys(keys) }
        case .wait(let milliseconds):
            try? await Task.sleep(nanoseconds: UInt64(milliseconds * 1_000_000))
            return ["ok": true]
        case .confirm(let x, let y, let what): return await confirm(x, y, what)
        case .circle(let x, let y, let r): return draw("inkCircle(\(x), \(ink(y)), \(r))")
        case .box(let a, let b, let c, let d): return draw("ring(\(min(a, c)), \(ink(min(b, d))), \(abs(c - a)), \(ink(abs(d - b))))")
        case .arrow(let a, let b, let c, let d): return draw("ink([[\(a), \(ink(b))], [\(c), \(ink(d))]], {arrow: true})")
        case .label(let x, let y, let text): return draw("label(\(x), \(ink(y)), \(Self.literal(text)))")
        case .clear:
            drawing = ""
            InkOverlay.shared.clear()
            return ["ok": true]
        }
    }

    private var canvas: CGSize {
        Lessons.screenInView.map { InkEngine.canvas(for: $0, width: Lessons.grid) } ?? CGSize(width: Lessons.grid, height: Lessons.grid)
    }

    private func ink(_ y: Double) -> Double { (y / 1000 * canvas.height).rounded() }

    private func draw(_ statement: String) -> JSON {
        guard InkEngine.available else { return ["error": "Drawing is off: Friday's drawing engine is not installed on this Mac."] }
        if drawing.isEmpty {
            guard let screen = Lessons.screenInView, InkOverlay.shared.begin(on: screen, width: Lessons.grid) else { return ["error": "No screen to draw on."] }
        }
        drawing += statement + ";\n"
        InkOverlay.shared.feed(drawing, done: false)
        return ["ok": true]
    }

    private func confirm(_ x: Double, _ y: Double, _ what: String) async -> JSON {
        let before = drawing
        _ = draw("inkCircle(\(x), \(ink(y)), 26)")
        _ = draw("label(\(min(x + 34, 900)), \(ink(max(y - 12, 0))), \(Self.literal(what)))")
        let state = AppState.shared
        let previous = state.actionText
        let started = Date()
        defer {
            state.actionText = previous
            drawing = before
            InkOverlay.shared.clear()
            if !before.isEmpty, let screen = Lessons.screenInView, InkOverlay.shared.begin(on: screen, width: Lessons.grid) {
                InkOverlay.shared.feed(before, done: false)
            }
        }
        for left in stride(from: Self.confirmSeconds, to: 0, by: -1) {
            state.actionText = "\(what) in \(left) s · press any key to cancel"
            for _ in 0..<10 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if stoppedAt > started { return ["error": Self.stopNote] }
                if lastKeyOrClick > started || Task.isCancelled {
                    return ["error": "The user cancelled \"\(what)\" at the countdown. Do not do it; ask what they want instead."]
                }
            }
        }
        return ["ok": true]
    }

    private static func literal(_ text: String) -> String {
        String(data: (try? JSONSerialization.data(withJSONObject: [text])) ?? Data(), encoding: .utf8).map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }

    private func quiet(since began: Date) async -> Bool {
        let started = Date()
        while Date().timeIntervalSince(lastUserInput) < Self.quietPeriod {
            if stoppedAt > began || Task.isCancelled || Date().timeIntervalSince(started) > 15 { return false }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return stoppedAt <= began && !Task.isCancelled
    }

    private func userInput(_ type: CGEventType, key: Int64) {
        let now = Date()
        lastUserInput = now
        guard type != .mouseMoved else { return }
        lastKeyOrClick = now
        guard type == .keyDown, key == 53 else { return }
        if now.timeIntervalSince(lastEscape) < 0.6 {
            lastEscape = .distantPast
            stoppedAt = now
            InkOverlay.shared.clear()
            Log.write("act: stopped by Escape twice")
            stopped()
            if Chat.shared.engine.replying { Chat.shared.engine.stop() }
        } else {
            lastEscape = now
        }
    }

    private func watch() {
        if tap == nil { install() }
        idle?.cancel()
        guard !running else { return }
        idle = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, !Task.isCancelled, !self.running else { return }
            self.uninstall()
        }
    }

    private func install() {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel, .keyDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let act = Unmanaged<Act>.fromOpaque(info).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                MainActor.assumeIsolated { if let tap = act.tap { CGEvent.tapEnable(tap: tap, enable: true) } }
                return Unmanaged.passUnretained(event)
            }
            guard event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) else { return Unmanaged.passUnretained(event) }
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            MainActor.assumeIsolated { act.userInput(type, key: key) }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            Log.write("act: no input watch (Accessibility missing?); takeover and Escape twice are off")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        tapSource = source
    }

    private func uninstall() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
    }
}
