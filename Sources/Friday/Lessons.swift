import AppKit
import AVFoundation
import FridayUI

@MainActor
final class Lessons: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = Lessons()

    struct Lesson: Codable {
        var id: String
        var createdAt: Date
        var title: String
        var question: String
        var canvasWidth: Int
        var canvasHeight: Int
        var lines: [String]
        var model: String
    }

    private let overlay = InkOverlay.shared
    private let voice = AVSpeechSynthesizer()
    private var spoken: [ObjectIdentifier: Int] = [:]
    private var linesWaiter: (([String]) -> Void)?
    private(set) var heard: [String] = []
    private var lineHook: (shown: Int, hook: ([String]) -> Void)?
    private var finishWaiter: (([String]) -> Void)?
    private var errors: [String]?
    private var showing = 0
    private var starts: [Int] = []
    private var volume: Float = 1

    private static var folder: URL { Config.home.appendingPathComponent("lessons") }

    private override init() {
        super.init()
        voice.delegate = self
        overlay.log = { Log.write("ink: \($0)") }
        overlay.spokenLines = { [weak self] lines in
            guard let self else { return }
            self.heard += lines
            if let hooked = self.lineHook, hooked.shown == self.showing { hooked.hook(lines) }
            self.linesWaiter?(self.heard)
            self.linesWaiter = nil
        }
        overlay.finished = { [weak self] errors in
            guard let self else { return }
            if !errors.isEmpty { Log.write("ink: program errors: \(errors.joined(separator: "; "))") }
            self.errors = errors
            self.finishWaiter?(errors)
            self.finishWaiter = nil
            let shown = self.showing
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) {
                MainActor.assumeIsolated {
                    if self.showing == shown, !self.voice.isSpeaking { self.overlay.clear() }
                }
            }
        }
        overlay.dismissed = { [weak self] in
            guard let self else { return }
            self.showing += 1
            self.voice.stopSpeaking(at: .immediate)
            self.spoken = [:]
            self.linesWaiter?([])
            self.linesWaiter = nil
            self.finishWaiter?(self.errors ?? [])
            self.finishWaiter = nil
        }
    }

    func draw(request: String, speak: Bool, shot: Data? = nil, onLines: (([String]) -> Void)? = nil) async -> JSON {
        guard InkEngine.available else { return ["error": "Drawing is off: Friday's drawing engine is not installed on this Mac."] }
        guard let screen = Self.screenInView else { return ["error": "No screen to draw on."] }
        let canvas = InkEngine.canvas(for: screen, width: Self.grid)
        var picture = shot
        if picture == nil, let captured = try? await Screen.captureImage(maxWidth: 1280) {
            picture = Lasso.shared.markIfRecent(captured.image, displayID: captured.displayID, quality: 0.7)
                ?? NSBitmapImageRep(cgImage: captured.image).representation(using: .jpeg, properties: [.compressionFactor: 0.7])
            if let picture { ActivityStore.shared.keep(shot: picture, from: "drawing") }
        }
        guard let picture, let square = Self.square(picture, canvas) else { return ["error": "I can't see the screen right now."] }
        guard open(on: screen, speak: speak, picture: picture, width: Self.grid) else { return ["error": "Drawing is off: Friday's drawing engine is not installed on this Mac."] }
        let shown = self.showing
        if let onLines { lineHook = (shown, onLines) }
        defer { if lineHook?.shown == shown { lineHook = nil } }
        var program = "", fed = 0, first = 0.0
        let asked = Date()
        do {
            _ = try await Vertex.stream(model: Config.drawModel, body: [
                "systemInstruction": ["parts": [["text": Prompts.draw(canvas)]]],
                "generationConfig": ["thinkingConfig": ["thinkingLevel": "LOW"]],
                "contents": [["role": "user", "parts": [["text": request], ["inlineData": ["mimeType": "image/jpeg", "data": square.base64EncodedString()]]]]],
            ]) { piece in
                guard self.showing == shown else { return }
                program += piece
                let ready = Self.statements(program)
                guard ready.count > fed else { return }
                if fed == 0 { first = Date().timeIntervalSince(asked) }
                fed = ready.count
                self.overlay.feed(ready, done: false)
            }
            program = Self.unfenced(program)
        } catch {
            if self.showing == shown { overlay.clear() }
            return ["error": error.localizedDescription]
        }
        guard self.showing == shown else { return ["ok": true, "lines": [], "note": "The user dismissed the drawing."] }
        Log.write("lessons: first mark after \(String(format: "%.1f", first)) s, program of \(program.count) characters in \(String(format: "%.1f", Date().timeIntervalSince(asked))) s\(program.contains("figure(") ? ", with a 3D figure" : "")")
        guard !program.isEmpty else {
            overlay.clear()
            return ["error": "No drawing came back."]
        }
        let lines = await play(program, on: screen, question: request, picture: picture, speak: speak, save: true, width: Self.grid, shown: shown)
        guard self.showing == shown else { return ["ok": true, "lines": [], "note": "The user dismissed the drawing."] }
        guard !lines.isEmpty else { return ["error": "The drawing had nothing to say."] }
        return ["ok": true, "lines": lines, "note": "The drawing is on screen now."]
    }

    func replay(_ name: String) async -> JSON {
        let wanted = name.lowercased()
        guard let folder = Self.saved().last(where: { wanted.isEmpty || $0.lastPathComponent.lowercased().contains(wanted) }),
              let lesson = Self.read(folder)
        else { return ["error": name.isEmpty ? "No lesson is saved yet." : "No saved lesson matches \(name)."] }
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("animation.mov").path) {
            return ["error": "Friday no longer replays saved animation lessons. Open animation.mov from the saved lesson folder instead."]
        }
        guard let program = try? String(contentsOf: folder.appendingPathComponent("program.js"), encoding: .utf8)
        else { return ["error": "No saved lesson matches \(name)."] }
        let lines = await show(program, question: lesson.question, picture: try? Data(contentsOf: folder.appendingPathComponent("screen.jpg")), speak: true, save: false, width: Double(lesson.canvasWidth))
        return ["ok": true, "lesson": lesson.title, "lines": lines]
    }

    static var screenInView: NSScreen? {
        let shown = Screen.shownNumber
        return Screen.displays().first { $0.number == shown }.flatMap { Lasso.screen(at: CGPoint(x: $0.frame.midX, y: $0.frame.midY)) } ?? NSScreen.screens.first
    }

    private func show(_ program: String, question: String, picture: Data?, speak: Bool, save: Bool, width: Double = 1280) async -> [String] {
        guard let screen = Self.screenInView, open(on: screen, speak: speak, picture: picture, width: width) else { return [] }
        return await play(program, on: screen, question: question, picture: picture, speak: speak, save: save, width: width, shown: showing)
    }

    private func open(on screen: NSScreen, speak: Bool, picture: Data?, width: Double) -> Bool {
        voice.stopSpeaking(at: .immediate)
        spoken = [:]
        starts = []
        errors = nil
        heard = []
        showing += 1
        return overlay.begin(on: screen, spoken: speak, backdrop: picture.flatMap { NSBitmapImageRep(data: $0)?.cgImage }, width: width)
    }

    private static func statements(_ text: String) -> String {
        let code = text.hasPrefix("```") ? String(text.drop { !$0.isNewline }.dropFirst()) : text
        guard let end = code.range(of: ";\n", options: .backwards) else { return "" }
        return String(code[..<end.upperBound])
    }

    private func play(_ program: String, on screen: NSScreen, question: String, picture: Data?, speak: Bool, save: Bool, width: Double, shown: Int) async -> [String] {
        guard showing == shown else { return [] }
        let said = program.components(separatedBy: "say(").count - 1
        var lines = heard
        if lines.count == said, said > 0 {
            overlay.feed(program, done: true)
        } else {
            lines = await wait(5) { (done: @escaping ([String]) -> Void) in
                self.linesWaiter = done
                self.overlay.feed(program, done: true)
            } ?? heard
        }
        guard showing == shown else { return [] }
        if save { Self.write(program, lines: lines, question: question, picture: picture, canvas: InkEngine.canvas(for: screen, width: width)) }
        if speak {
            for (index, line) in lines.enumerated() {
                let utterance = AVSpeechUtterance(string: line)
                utterance.volume = volume
                spoken[ObjectIdentifier(utterance)] = index
                voice.speak(utterance)
            }
        }
        return lines
    }

    private func finished(within seconds: Double) async -> [String]? {
        if let errors { return errors }
        return await wait(seconds) { self.finishWaiter = $0 }
    }

    private final class Once { var done = false }

    private func wait<T>(_ seconds: Double, _ arm: (@escaping (T) -> Void) -> Void) async -> T? {
        let once = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let finish = { (value: T?) in
                guard !once.done else { return }
                once.done = true
                continuation.resume(returning: value)
            }
            arm { finish($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { finish(nil) } }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let index = self.spoken[id] else { return }
                self.starts.append(index)
                self.overlay.lineStart(index)
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { MainActor.assumeIsolated { if let index = self.spoken[id] { self.overlay.lineEnd(index) } } }
    }

    private static func saved() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("lesson.json").path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func read(_ folder: URL) -> Lesson? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: folder.appendingPathComponent("lesson.json"))).flatMap { try? decoder.decode(Lesson.self, from: $0) }
    }

    private static func write(_ program: String, lines: [String], question: String, picture: Data?, canvas: CGSize) {
        let titled = program.range(of: #"lessonTitle\(\s*["']([^"']+)["']"#, options: .regularExpression).map { String(program[$0]) } ?? ""
        let title = titled.split(whereSeparator: { $0 == "\"" || $0 == "'" }).dropFirst().first.map(String.init) ?? String(question.prefix(48))
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "\(stamp.string(from: Date())) \(title)".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let target = folder.appendingPathComponent(name)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let lesson = Lesson(id: UUID().uuidString, createdAt: Date(), title: title, question: question, canvasWidth: Int(canvas.width),
                            canvasHeight: Int(canvas.height), lines: lines, model: Config.drawModel)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try encoder.encode(lesson).write(to: target.appendingPathComponent("lesson.json"))
            try Data(program.utf8).write(to: target.appendingPathComponent("program.js"))
            try picture?.write(to: target.appendingPathComponent("screen.jpg"))
        } catch {
            Log.write("lessons: not saved: \(error.localizedDescription)")
        }
    }

    private static func unfenced(_ text: String) -> String {
        var lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        if lines.first?.hasPrefix("```") == true { lines.removeFirst() }
        if lines.last?.hasPrefix("```") == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    static let grid = 1000.0

    private static func square(_ jpeg: Data, _ canvas: CGSize) -> Data? {
        guard let image = NSBitmapImageRep(data: jpeg)?.cgImage,
              let context = CGContext(data: nil, width: Int(grid), height: Int(grid), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: grid - canvas.height, width: canvas.width, height: canvas.height))
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) }
    }

    static func selftest() async -> Bool {
        guard InkEngine.available else {
            print("lessons: no drawing engine in \(InkEngine.directory.path)")
            return false
        }
        let lessons = Lessons.shared
        lessons.overlay.invisible = true
        defer { lessons.overlay.invisible = false }
        let warmBegan = Date()
        let warmed: Bool
        if lessons.overlay.isReady {
            warmed = true
        } else {
            warmed = await lessons.wait(5) { done in
                lessons.overlay.onReady = { done(true) }
                lessons.overlay.prewarm()
            } ?? lessons.overlay.isReady
            lessons.overlay.onReady = nil
        }
        print("lessons: prewarm ready=\(warmed) in \(Int(Date().timeIntervalSince(warmBegan) * 1000)) ms, visible=\(lessons.overlay.isActive)")
        guard warmed else { return false }
        let scratch = FileManager.default.temporaryDirectory
        let program = """
        step(1); say("First I circle the button and name it.");
        ring(240, 160, 150, 60, "Save");
        underline(520, 300, 180);
        step(2); say("Then I leave a note beside it.");
        num(820, 180, 1);
        write(900, 420, "Saved lessons replay");
        lessonTitle("Selftest lesson");
        """
        let before = saved().count
        let lines = await lessons.show(program, question: "selftest", picture: nil, speak: false, save: true)
        let first = await lessons.finished(within: 60)
        let shotA = scratch.appendingPathComponent("lesson-first.png"), shotB = scratch.appendingPathComponent("lesson-replay.png")
        let savedA = await lessons.wait(10) { lessons.overlay.snapshot(to: shotA, done: $0) } ?? false
        guard lines.count == 2, first == [], savedA, saved().count == before + 1, let folder = saved().last, let lesson = read(folder),
              lesson.title == "Selftest lesson", lesson.lines == lines,
              (try? String(contentsOf: folder.appendingPathComponent("program.js"), encoding: .utf8)) == program
        else {
            print("lessons: first run failed: lines=\(lines) errors=\(String(describing: first)) shot=\(savedA) saved=\(saved().count - before)")
            return false
        }
        print("lessons: saved \(folder.lastPathComponent) with \(lesson.lines.count) lines")
        lessons.overlay.clear()
        lessons.errors = nil
        lessons.showing += 1
        guard let again = try? String(contentsOf: folder.appendingPathComponent("program.js"), encoding: .utf8) else { return false }
        lessons.volume = 0
        let replayed = await lessons.show(again, question: lesson.question, picture: nil, speak: true, save: false)
        let second = await lessons.finished(within: 60)
        lessons.volume = 1
        let savedB = await lessons.wait(10) { lessons.overlay.snapshot(to: shotB, done: $0) } ?? false
        let difference = savedB ? distance(shotA, shotB) : 1
        let inked = distance(shotA, nil)
        print("lessons: replay lines=\(replayed.count) spoken=\(lessons.starts) errors=\(String(describing: second)) difference=\(String(format: "%.4f", difference)) inked=\(String(format: "%.4f", inked)) shots=\(shotA.path) \(shotB.path)")
        guard replayed == lines, lessons.starts == Array(lines.indices), second == [], difference < 0.01, inked > 0.004 else { return false }
        lessons.overlay.clear()

        let buttons: [(name: String, box: CGRect)] = [
            ("Save", CGRect(x: 0.72, y: 0.11, width: 0.12, height: 0.06)),
            ("Export", CGRect(x: 0.22, y: 0.45, width: 0.12, height: 0.06)),
            ("Cancel", CGRect(x: 0.5, y: 0.84, width: 0.12, height: 0.06)),
        ]
        let fixture = NSImage(size: NSSize(width: 1440, height: 900), flipped: true) { _ in
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 1440, height: 900).fill()
            for button in buttons {
                let box = NSRect(x: button.box.minX * 1440, y: button.box.minY * 900, width: button.box.width * 1440, height: button.box.height * 900)
                NSColor.systemBlue.setFill()
                NSBezierPath(roundedRect: box, xRadius: 10, yRadius: 10).fill()
                NSAttributedString(string: button.name, attributes: [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.white]).draw(at: NSPoint(x: box.minX + 44, y: box.minY + 13))
            }
            return true
        }
        guard let tiff = fixture.tiffRepresentation, let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return false }
        let drawn = await lessons.draw(request: "Ring the Save button, the Export button and the Cancel button: one ring each, named after its button.", speak: false, shot: jpeg)
        let third = await lessons.finished(within: 90)
        let drawnFolder = saved().last
        let written = drawnFolder.flatMap { try? String(contentsOf: $0.appendingPathComponent("program.js"), encoding: .utf8) } ?? ""
        print("lessons: model drew \(drawn) errors=\(String(describing: third))\n\(written)")
        lessons.overlay.clear()
        let size = drawnFolder.flatMap(read).map { CGSize(width: $0.canvasWidth, height: $0.canvasHeight) } ?? .zero
        let pattern = try? NSRegularExpression(pattern: #"ring\(\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*"([^"]*)""#)
        let rings = (pattern?.matches(in: written, range: NSRange(written.startIndex..., in: written)) ?? []).map { match -> (name: String, centre: CGPoint) in
            let part = { (index: Int) in Range(match.range(at: index), in: written).map { String(written[$0]) } ?? "" }
            let number = { (index: Int) in Double(part(index)) ?? 0 }
            return (part(5).lowercased(), CGPoint(x: (number(1) + number(3) / 2) / size.width, y: (number(2) + number(4) / 2) / size.height))
        }
        var aimed = 0
        for button in buttons {
            let centre = rings.first { $0.name.contains(button.name.lowercased()) }?.centre
            let inside = centre.map { button.box.insetBy(dx: -0.015, dy: -0.015).contains($0) } ?? false
            if inside { aimed += 1 }
            print("lessons: ring for \(button.name): centre \(centre.map { String(format: "%.3f, %.3f", $0.x, $0.y) } ?? "none") of the canvas, button \(String(format: "%.3f, %.3f", button.box.midX, button.box.midY)), \(inside ? "inside" : "MISS")")
        }
        print("lessons: \(aimed) of \(buttons.count) rings on their button, canvas \(Int(size.width)) x \(Int(size.height))")
        let began = Date()
        lessons.volume = 0
        var streamedLines: [String] = []
        var firstBeat = 0.0
        let solid = await lessons.draw(request: "Make a 3D model of a cube standing on a flat base.", speak: true, shot: jpeg) { chunk in
            if streamedLines.isEmpty, !chunk.isEmpty { firstBeat = Date().timeIntervalSince(began) }
            streamedLines += chunk
        }
        let seconds = Date().timeIntervalSince(began)
        let fourth = await lessons.finished(within: 90)
        let solidFolder = saved().last
        let savedSolid = solidFolder.flatMap(read)
        let model = solidFolder.flatMap { try? String(contentsOf: $0.appendingPathComponent("program.js"), encoding: .utf8) } ?? ""
        let shotC = scratch.appendingPathComponent("lesson-3d.png")
        let savedC = await lessons.wait(10) { lessons.overlay.snapshot(to: shotC, done: $0) } ?? false
        let filled = savedC ? distance(shotC, nil) : 0
        lessons.volume = 1
        print("lessons: 3D model=\(savedSolid?.model ?? "none") firstBeat=\(String(format: "%.1f", firstBeat)) s total=\(String(format: "%.1f", seconds)) s streamedLines=\(streamedLines.count), figure \(model.contains("figure(")), parts \(model.components(separatedBy: "f.box(").count - 1) boxes, errors=\(String(describing: fourth)), drawn area \(String(format: "%.4f", filled)), shot \(shotC.path)")
        lessons.overlay.clear()
        return (drawn["ok"] as? Bool) == true && third == [] && aimed == buttons.count
            && (solid["ok"] as? Bool) == true && fourth == [] && model.contains("figure(") && filled > 0.004
            && savedSolid?.model == Config.drawModel && !streamedLines.isEmpty && saved().count == before + 3
    }

    private static func distance(_ a: URL, _ b: URL?) -> Double {
        func grid(_ file: URL) -> [UInt8]? {
            guard let image = NSBitmapImageRep(data: (try? Data(contentsOf: file)) ?? Data())?.cgImage else { return nil }
            var pixels = [UInt8](repeating: 128, count: 160 * 100)
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: 160, height: 100, bitsPerComponent: 8, bytesPerRow: 160,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.setFillColor(gray: 0.5, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
                context.draw(image, in: CGRect(x: 0, y: 0, width: 160, height: 100))
                return true
            }
            return drawn ? pixels : nil
        }
        guard let first = grid(a), let second = b.map(grid) ?? [UInt8](repeating: 128, count: 160 * 100) else { return b == nil ? 0 : 1 }
        return Double(zip(first, second).count { abs(Int($0) - Int($1)) > 24 }) / Double(first.count)
    }
}
