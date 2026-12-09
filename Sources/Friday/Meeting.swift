import AVFoundation
import FluidAudio
import FridayUI

@MainActor
final class Meeting {
    static let shared = Meeting()
    static let recordingNote = "Taking notes on this call. They save when it ends."
    private static let callApps = [
        "us.zoom.xos", "com.microsoft.teams", "com.apple.facetime", "com.apple.avconferenced", "com.cisco.webex", "com.webex",
        "com.tinyspeck.slackmacgap", "com.hnc.discord", "net.whatsapp", "desktop.whatsapp", "ru.keepcoder.telegram", "com.skype",
        "com.ringcentral", "com.logmein.goto",
        "com.google.chrome", "com.apple.safari", "com.apple.webkit.gpu", "company.thebrowser", "com.brave.browser",
        "com.microsoft.edgemac", "org.mozilla.firefox", "com.vivaldi.vivaldi", "com.operasoftware.opera", "ai.perplexity.comet",
        "com.openai.atlas", "org.chromium.chromium",
    ]

    private(set) var recording: MeetingRecording?
    private var state: AppState?
    private var watch: Timer?
    private var callSeenAt: Date?
    private var offered = false
    private var offerID: String?

    var isRecording: Bool { recording != nil }

    nonisolated static func isCall(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return !id.isEmpty && callApps.contains { id.hasPrefix($0) }
    }

    func start(state: AppState) {
        self.state = state
        guard #available(macOS 14.2, *), watch == nil else { return }
        watch = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { Meeting.shared.check() }
        }
    }

    func toggle() {
        if recording == nil { begin(automatic: false) } else { stop() }
    }

    @available(macOS 14.2, *)
    private func check() {
        if SystemAudio.microphoneUsers().contains(where: { $0.pid != getpid() && Self.isCall($0.bundleID) }) {
            callSeenAt = Date()
            if recording == nil, !offered, Config.meetingNotes, !Onboarding.shared.isNeeded {
                offered = true
                offer()
            }
            return
        }
        guard let seen = callSeenAt, Date().timeIntervalSince(seen) > 10 else { return }
        callSeenAt = nil
        offered = false
        if let offerID { AgentBridge.shared.dismiss(id: offerID) }
        if recording?.automatic == true { stop() }
    }

    private func offer() {
        let id = "meeting-\(UUID().uuidString.lowercased())"
        offerID = id
        Log.write("meeting: a call is using the microphone, offering notes")
        Task {
            let answer = await AgentBridge.shared.askQuestion(questions: [PromptQuestion(
                id: "notes", header: "Meeting notes", question: "Take notes on this call?",
                options: [
                    PromptOption(label: "Take notes", description: "Transcribed on this Mac, summary saved to memory."),
                    PromptOption(label: "Not now"),
                ]
            )], id: id)
            if offerID == id { offerID = nil }
            let picked = ((answer["answers"] as? JSON)?["notes"] as? JSON)?["selected"] as? [String]
            if picked == ["Take notes"], callSeenAt != nil { begin(automatic: true) }
        }
    }

    private func begin(automatic: Bool) {
        guard recording == nil else { return }
        guard #available(macOS 14.2, *) else {
            state?.nudge = "Meeting notes need macOS 14.2 or later."
            return
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            state?.nudge = "Meeting notes need the microphone. Allow it in System Settings > Privacy & Security."
            return
        }
        do {
            let folder = Config.home.appendingPathComponent("meetings/\(Self.stamp(Date()))", isDirectory: true)
            let next = try MeetingRecording(folder: folder, automatic: automatic)
            try next.startListening()
            recording = next
            state?.nudge = Self.recordingNote
            Log.write("meeting: taking notes in \(folder.path)")
        } catch {
            Log.write("meeting: could not start: \(error.localizedDescription)")
            state?.nudge = "I couldn't take notes: \(error.localizedDescription)"
        }
    }

    func stop() {
        guard let finished = recording else { return }
        recording = nil
        if state?.nudge == Self.recordingNote { state?.nudge = "" }
        Log.write("meeting: call ended, writing notes")
        Task {
            let note = await Self.writeNotes(finished, lines: await finished.finish())
            state?.nudge = note
        }
    }

    static func writeNotes(_ recording: MeetingRecording, lines heard: [MeetingRecording.Line],
                           summarize: Memory.Structured? = nil) async -> String {
        var lines = withoutEcho(heard)
        let duration = max(1, Int((lines.map(\.end).max() ?? 0) / 60 + 0.5))
        guard !lines.isEmpty else { return "That call had no speech I could make out. The audio is in meetings/\(recording.folder.lastPathComponent)." }
        await label(&lines, others: recording.othersFile)
        let calendar = await GoogleCalendar.runTool("calendar_find", [
            "from": stamp(recording.startedAt.addingTimeInterval(-1200), format: "yyyy-MM-dd'T'HH:mm"),
            "to": stamp(recording.startedAt.addingTimeInterval(1200), format: "yyyy-MM-dd'T'HH:mm"),
        ])
        let events = (calendar?["events"] as? [JSON]).flatMap { $0.isEmpty ? nil : String(data: encodeJSON($0), encoding: .utf8) } ?? "none"
        let run: Memory.Structured = summarize ?? { instruction, prompt in
            try await Vertex.structured(model: Config.workerModel, instruction: instruction, prompt: prompt, timeout: 240)
        }
        var reply: JSON = [:]
        do {
            reply = try await run(Prompts.meetingNotes, "Calendar events around the start: \(events)\n\nTranscript:\n\(transcript(lines).suffix(400_000))")
        } catch {
            Log.write("meeting: summary failed: \(error.localizedDescription)")
        }
        let names = (reply["speakers"] as? [String: String] ?? [:]).filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        for index in lines.indices { lines[index].speaker = names[lines[index].speaker] ?? lines[index].speaker }
        let title = (reply["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Call on \(stamp(recording.startedAt, format: "d MMM HH:mm"))"
        let summary = reply["summary"] as? String ?? "No summary: the model could not be reached. The transcript is saved."
        let decisions = reply["decisions"] as? [String] ?? []
        let actions = (reply["action_items"] as? [JSON] ?? []).compactMap { item -> String? in
            guard let task = item["task"] as? String, !task.isEmpty else { return nil }
            let owner = (item["owner"] as? String).flatMap { $0.isEmpty ? nil : "\($0): " } ?? ""
            let due = (item["due"] as? String).flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
            return owner + task + due
        }
        let people = lines.map(\.speaker).reduce(into: [String]()) { if $1 != "Me", !$0.contains($1) { $0.append($1) } }
        let when = stamp(recording.startedAt, format: "d MMM yyyy HH:mm")
        let bullets = { (items: [String]) in items.isEmpty ? "- none\n" : items.map { "- \($0)\n" }.joined() }
        let document = """
            # \(title)
            \(when) · \(duration) min · with \(people.isEmpty ? "nobody else" : people.joined(separator: ", "))

            ## Summary
            \(summary)

            ## Decisions
            \(bullets(decisions))
            ## Action items
            \(bullets(actions))
            ## Transcript
            \(transcript(lines))
            """
        let file = recording.folder.appendingPathComponent("transcript.md")
        try? document.write(to: file, atomically: true, encoding: .utf8)
        let path = "meetings/\(recording.folder.lastPathComponent)/transcript.md"
        var text = "Meeting on \(when), \(duration) min, with \(people.isEmpty ? "nobody else" : people.joined(separator: ", ")). \(summary)"
        if !decisions.isEmpty { text += " Agreed: \(decisions.joined(separator: "; "))." }
        if !actions.isEmpty { text += " Action items: \(actions.joined(separator: "; "))." }
        text += " Full transcript: \(path)."
        Memory.shared.add(kind: "meeting", text: text, title: "Meeting: \(title)", inbox: false)
        Log.write("meeting: saved \(path)")
        return "Saved meeting notes: \(title)."
    }

    private static func transcript(_ lines: [MeetingRecording.Line]) -> String {
        lines.map { line in
            let seconds = Int(line.start)
            return String(format: "[%02d:%02d] ", seconds / 60, seconds % 60) + "\(line.speaker): \(line.text)"
        }.joined(separator: "\n")
    }

    private static func withoutEcho(_ lines: [MeetingRecording.Line]) -> [MeetingRecording.Line] {
        let others = lines.filter { $0.source == .others }
        return lines.filter { line in
            line.source == .others || !others.contains { other in
                other.start < line.end + 1.5 && line.start < other.end + 1.5 && Agent.soundsLike(line.text, spoken: other.text) > 0.6
            }
        }
    }

    private static func label(_ lines: inout [MeetingRecording.Line], others file: URL) async {
        var segments: [TimedSpeakerSegment] = []
        if lines.contains(where: { $0.source == .others }) {
            do {
                let diarizer = OfflineDiarizerManager()
                try await diarizer.prepareModels()
                segments = try await diarizer.process(file).segments
            } catch {
                Log.write("meeting: telling voices apart failed: \(error.localizedDescription)")
            }
        }
        var numbers: [String: Int] = [:]
        for index in lines.indices {
            let line = lines[index]
            guard line.source == .others else {
                lines[index].speaker = "Me"
                continue
            }
            let overlap = { (segment: TimedSpeakerSegment) in
                min(Double(segment.endTimeSeconds), line.end) - max(Double(segment.startTimeSeconds), line.start)
            }
            guard let best = segments.max(by: { overlap($0) < overlap($1) }), overlap(best) > 0 else {
                lines[index].speaker = "Them"
                continue
            }
            let number = numbers[best.speakerId] ?? numbers.count + 1
            numbers[best.speakerId] = number
            lines[index].speaker = "Speaker \(number)"
        }
    }

    nonisolated static func stamp(_ date: Date, format: String = "yyyy-MM-dd-HHmmss") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

extension Meeting {
    static func selftest() async -> Bool {
        var passed = true
        func check(_ ok: Bool, _ label: String) {
            print("\(ok ? "PASS" : "FAIL") \(label)")
            passed = passed && ok
        }
        check(isCall("us.zoom.xos") && isCall("com.google.Chrome.helper") && isCall("com.microsoft.teams2")
              && !isCall("com.apple.Music") && !isCall(""), "call apps")
        if #available(macOS 14.2, *) {
            let mic = AudioIO(listenOnly: true)
            do {
                try mic.start()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                check(SystemAudio.microphoneUsers().contains { $0.pid == getpid() }, "microphone users include this process")
            } catch {
                check(false, "microphone: \(error.localizedDescription)")
            }
            mic.stop()
        }

        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("friday-meeting-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        func voice(_ name: String, _ text: String) -> [Float] {
            let file = scratch.appendingPathComponent("\(UUID().uuidString).wav")
            _ = Computer.shared.shell("say -v \(name) -o '\(file.path)' --data-format=LEF32@16000 '\(text)'")
            guard let audio = try? AVAudioFile(forReading: file),
                  let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)),
                  (try? audio.read(into: buffer)) != nil, let channel = buffer.floatChannelData?[0] else { return [] }
            return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        }
        let script: [(MeetingRecording.Source, String, String)] = [
            (.others, "Karen", "Hi everyone, this is Anna. Thanks for joining the launch review today."),
            (.me, "Daniel", "Thanks Anna. Let us start with the launch date."),
            (.others, "Fred", "This is Bob from engineering. We need two more weeks, so I suggest we move the launch to March."),
            (.others, "Karen", "That works for me. We agree to launch in March, and Bob sends the new plan by Friday."),
            (.me, "Daniel", "Great. I will update the budget sheet tomorrow."),
            (.others, "Fred", "Perfect, I will send the plan on Friday."),
        ]
        var me: [Float] = [], others: [Float] = []
        for (source, name, text) in script {
            let speech = voice(name, text) + [Float](repeating: 0, count: MeetingRecording.rate)
            me += source == .me ? speech : [Float](repeating: 0, count: speech.count)
            others += source == .others ? speech : [Float](repeating: 0, count: speech.count)
        }
        check(me.count > MeetingRecording.rate * 10, "synthetic call is \(me.count / MeetingRecording.rate) s")

        let folder = Config.home.appendingPathComponent("meetings/selftest", isDirectory: true)
        guard let recording = try? MeetingRecording(folder: folder, automatic: false) else {
            check(false, "recording opens")
            return false
        }
        for start in stride(from: 0, to: me.count, by: 1600) {
            recording.feed(.me, Array(me[start..<min(start + 1600, me.count)]))
            recording.feed(.others, Array(others[start..<min(start + 1600, others.count)]))
        }
        let lines = await recording.finish()
        lines.forEach { print("  heard \($0.source == .me ? "me" : "others") \(String(format: "%.1f", $0.start))s: \($0.text)") }
        check(lines.contains { $0.source == .me && $0.text.lowercased().contains("budget") }, "my words transcribed")
        check(lines.contains { $0.source == .others && $0.text.lowercased().contains("march") }, "their words transcribed")
        let message = await writeNotes(recording, lines: lines)
        print("  \(message)")
        let document = (try? String(contentsOf: folder.appendingPathComponent("transcript.md"), encoding: .utf8)) ?? ""
        print(document)
        let labels = Set(document.split(separator: "\n").compactMap { row -> String? in
            guard row.hasPrefix("["), let close = row.firstIndex(of: "]"), let colon = row[close...].firstIndex(of: ":") else { return nil }
            return String(row[row.index(after: close)..<colon]).trimmingCharacters(in: .whitespaces)
        })
        check(labels.contains("Me") && labels.subtracting(["Me"]).count >= 2, "speakers told apart: \(labels.sorted())")
        let size = { (name: String) in (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)[.size] as? Int) ?? 0 }
        check(size("me.m4a") > 1000 && size("others.m4a") > 1000, "audio kept (\(size("me.m4a")) + \(size("others.m4a")) bytes)")
        let note = Memory.shared.allNotes().first { $0.kind == "meeting" }
        print("  note: \(note?.title ?? "none"): \(note?.text ?? "")")
        check(note != nil, "meeting note saved")
        check(Memory.shared.search("what did we agree with Anna").first?.kind == "meeting", "recall finds the meeting")
        var dreamed = ""
        _ = await Memory.shared.dream(force: true) { _, prompt in
            dreamed = prompt
            return [:]
        }
        check(!dreamed.isEmpty && note.map { !dreamed.contains($0.id) } == true, "dream leaves meeting notes alone")
        return passed
    }

    static func tapSelftest() async -> Bool {
        guard #available(macOS 14.2, *) else {
            print("FAIL needs macOS 14.2")
            return false
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("friday-tap-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = Computer.shared.shell("say -v Fred -o '\(file.path)' 'The quarterly numbers look strong, so we will hire two engineers.'")
        let lock = NSLock()
        var heard: [Float] = []
        let tap = SystemAudio()
        tap.onSamples = { samples in lock.withLock { heard += samples } }
        do { try tap.start() } catch {
            print("FAIL tap: \(error.localizedDescription)")
            return false
        }
        _ = Computer.shared.shell("afplay '\(file.path)'")
        try? await Task.sleep(nanoseconds: 500_000_000)
        tap.stop()
        let samples = lock.withLock { heard }
        let level = samples.isEmpty ? 0 : (samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
        let text = (try? await Parakeet.shared.transcribe(samples)) ?? ""
        print("  tapped \(samples.count / MeetingRecording.rate) s at level \(level): \(text)")
        let passed = level > 0.003 && ["quarterly", "engineers"].contains { text.lowercased().contains($0) }
        print("\(passed ? "PASS" : "FAIL") system audio tap")
        return passed
    }
}

final class MeetingRecording: @unchecked Sendable {
    enum Source { case me, others }

    struct Line {
        var start: Double
        var end: Double
        var source: Source
        var text: String
        var speaker = ""
    }

    private final class Track {
        let file: AVAudioFile
        let threshold: Float
        var chunk: [Float] = []
        var position = 0
        var heard = false
        var quiet = 0

        init(_ url: URL, threshold: Float) throws {
            file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32000,
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
            self.threshold = threshold
        }
    }

    static let rate = 16000
    let folder: URL
    let automatic: Bool
    let startedAt = Date()
    var othersFile: URL { folder.appendingPathComponent("others.m4a") }
    private let queue = DispatchQueue(label: "friday.meeting")
    private var tracks: [Source: Track]
    private var lines: [Line] = []
    private var transcribing: [Task<Void, Never>] = []
    private var microphone: AudioIO?
    private var speakers: AnyObject?

    init(folder: URL, automatic: Bool) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.folder = folder
        self.automatic = automatic
        tracks = [
            .me: try Track(folder.appendingPathComponent("me.m4a"), threshold: 0.012),
            .others: try Track(folder.appendingPathComponent("others.m4a"), threshold: 0.004),
        ]
        Task { _ = try? await Parakeet.shared.prepare() }
    }

    @available(macOS 14.2, *)
    func startListening() throws {
        let system = SystemAudio()
        system.onSamples = { [weak self] in self?.feed(.others, $0) }
        try system.start()
        let mic = AudioIO(listenOnly: true)
        mic.onMicrophone = { [weak self] pcm, _ in self?.feed(.me, Parakeet.samples(pcm)) }
        do { try mic.start() } catch {
            system.stop()
            throw error
        }
        speakers = system
        microphone = mic
    }

    func feed(_ source: Source, _ samples: [Float]) {
        queue.async { [self] in
            guard let track = tracks[source], !samples.isEmpty else { return }
            if let buffer = AVAudioPCMBuffer(pcmFormat: track.file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)) {
                buffer.frameLength = buffer.frameCapacity
                samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
                do { try track.file.write(from: buffer) } catch { Log.write("meeting: could not write audio: \(error.localizedDescription)") }
            }
            for start in stride(from: 0, to: samples.count, by: 320) {
                let frame = samples[start..<min(start + 320, samples.count)]
                let level = (frame.reduce(Float(0)) { $0 + $1 * $1 } / Float(frame.count)).squareRoot()
                track.chunk += frame
                track.position += frame.count
                if level > track.threshold {
                    track.heard = true
                    track.quiet = 0
                } else {
                    track.quiet += frame.count
                }
                if !track.heard, track.chunk.count > Self.rate {
                    track.chunk = Array(track.chunk.suffix(Self.rate / 5))
                } else if track.heard, (track.quiet >= Self.rate * 6 / 10 && track.chunk.count >= Self.rate) || track.chunk.count >= Self.rate * 20 {
                    transcribe(track, source)
                }
            }
        }
    }

    private func transcribe(_ track: Track, _ source: Source) {
        var samples = track.chunk
        let start = Double(track.position - samples.count) / Double(Self.rate)
        let end = Double(track.position) / Double(Self.rate)
        track.chunk = []
        track.heard = false
        track.quiet = 0
        if samples.count < Self.rate { samples += [Float](repeating: 0, count: Self.rate - samples.count) }
        transcribing.append(Task { [weak self] in
            let text: String
            do { text = try await Parakeet.shared.transcribe(samples).trimmingCharacters(in: .whitespacesAndNewlines) } catch {
                Log.write("meeting: transcription failed: \(error.localizedDescription)")
                return
            }
            guard !text.isEmpty else { return }
            self?.queue.async { self?.lines.append(Line(start: start, end: end, source: source, text: text)) }
        })
    }

    func finish() async -> [Line] {
        if #available(macOS 14.2, *) { (speakers as? SystemAudio)?.stop() }
        microphone?.stop()
        let pending: [Task<Void, Never>] = await withCheckedContinuation { done in
            queue.async { [self] in
                for (source, track) in tracks where track.heard { transcribe(track, source) }
                tracks = [:]
                done.resume(returning: transcribing)
            }
        }
        for task in pending { await task.value }
        return await withCheckedContinuation { done in
            queue.async { [self] in done.resume(returning: lines.sorted { $0.start < $1.start }) }
        }
    }
}
