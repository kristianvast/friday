import Combine
import Foundation
import FridayUI

@MainActor
final class Agent {
    enum Notice {
        case ready(resumed: Bool)
        case exchange(user: String, assistant: String)
        case firstSound(milliseconds: Int)
        case ended(String)
        case failed(String)
    }

    var observer: (Notice) -> Void = { _ in }
    let state = AppState.shared
    private(set) var session: (any VoiceSession)?
    private(set) var audioBytesReceived = 0
    var framesSent = 0
    var webSearchQueries: [String] = []
    var toolsRun: [String] = []
    let headless: Bool
    let audio = AudioIO()
    let listener = AudioIO(listenOnly: true)
    var audioStarted = false
    var mic = MicStats()
    var whileSpeaking = WhileSpeaking()
    var frames: Task<Void, Never>?
    var taskFrames: Task<Void, Never>?
    var taskUntil = Date.distantPast
    var toolWork: Task<Void, Never>?
    var background: [Task<Void, Never>] = []
    var heard = ""
    var said = ""
    var spokenAloud = ""
    var talkOver = TalkOverListener()
    var checkingTalkOver = false
    var talkedOverAt: (date: Date, dropped: Bool)?
    var pausedForTalkOverAt: Date?
    var spokenFrom = (scheduled: 0, played: 0)
    var actions: [String] = []
    var transcript: [String] = []
    var recalledIDs = Set<String>()
    var endRequested = false
    var key = HeldKey()
    var onboarding = OnboardingVoice()
    var visualNarration = VisualNarration()
    var cutOff = false
    static let drawingNote = "[user drawing] The user drew on this screen while speaking. Look directly at the bright blue hand-drawn mark and answer about what they drew on, pointed at, underlined, or surrounded."
    static let holdThreshold: TimeInterval = 0.4
    static let pendingLimit = 16000 * 2 * 10
    var lastInputAt: Date?
    var timedInputAt: Date?
    var replying = false
    var pendingNotes: [String] = []
    var playbackWaiters: [CheckedContinuation<Void, Never>] = []
    var toolTime: TimeInterval = 0
    let wake = WakeWord()
    var wakeTask: Task<Void, Never>?
    var lockWatch: AnyCancellable?
    var recentAudio = Data()
    static let wakePreroll = 16000 * 2 * 5 / 2
    static let keyPreroll = 16000 * 2 * 9 / 10
    var idleTimer: Timer?
    var lastActivityAt = Date()
    var noiseTurns = 0
    var noiseEnd = false
    static let noiseLimit = 3
    var idleTimeout: TimeInterval?
    var isActive: Bool { session != nil }

    init(headless: Bool) {
        self.headless = headless
        idleTimeout = headless ? nil : 30
        wake.onWake = { [weak self] in self?.woke() }
        NotificationCenter.default.addObserver(forName: Config.wakeChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wakeSettingsChanged() }
        }
        let microphone: (Data, Float) -> Void = { [weak self] pcm, level in
            DispatchQueue.main.async {
                guard let self else { return }
                let heard = self.hear(pcm, level: level)
                self.state.micLevel = heard ? level : 0
            }
        }
        audio.onMicrophone = { [weak self] pcm, level in
            DispatchQueue.main.async { self?.countMicrophone(level) }
            microphone(pcm, level)
        }
        audio.onRawLevel = { [weak self] level in
            DispatchQueue.main.async {
                guard let self, self.audio.isPlaying else { return }
                self.whileSpeaking.raw = max(self.whileSpeaking.raw, level)
            }
        }
        listener.onMicrophone = microphone
        audio.onOutputLevel = { [weak self] level in
            DispatchQueue.main.async { self?.state.outLevel = level }
        }
        audio.onPlaybackFinished = { [weak self] in self?.playbackFinished() }
        audio.onError = { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.session != nil else { return }
                Log.write("agent: audio failed after device change: \(error)")
                self.fail((error as? FridayError)?.message ?? "Microphone or speaker stopped working after an audio device change. Try again.")
            }
        }
        if !headless {
            IdleMonitor.shared.start()
            lockWatch = IdleMonitor.shared.$isScreenLocked.removeDuplicates().dropFirst()
                .receive(on: DispatchQueue.main).sink { [weak self] locked in
                    MainActor.assumeIsolated {
                        Log.write(locked ? "wake: screen locked, not listening" : "wake: screen unlocked")
                        self?.wakeSettingsChanged()
                    }
                }
            DispatchQueue.main.async { [weak self] in self?.listenForWakeWord() }
        }
    }

    func start() {
        guard session == nil else { return }
        guard Provider.shared.canTalk else {
            fail(Provider.shared.usesCloud
                 ? "Sign in to Friday or add an API key in Account"
                 : "Voice needs Friday Cloud or a Gemini API key in Account")
            return
        }
        state.caption = ""
        state.errorText = ""
        state.actionText = ""
        state.phase = key.keyHeld ? .listening : .connecting
        endRequested = false
        key.pushToTalk = false
        cutOff = false
        key.pendingAudio = Data()
        key.pendingDrawing = nil
        key.capturingDrawing = false
        key.pendingStreamEnd = false
        wakeTask?.cancel()
        wakeTask = nil
        wake.stop()
        listener.stop()
        if Config.speechEngine == .parakeet {
            Task {
                do { _ = try await Parakeet.shared.prepare() } catch {
                    Log.write("agent: Parakeet for talk-over did not load: \(error.localizedDescription)")
                }
            }
        }
        recentAudio = Data()
        noiseTurns = 0
        noiseEnd = false
        webSearchQueries = []
        toolsRun = []
        lastActivityAt = Date()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIdle() }
        }
        recalledIDs = []
        var recalled = ""
        if !headless, let front = Capture.front() {
            let cue = [front.app, front.title].filter { !$0.isEmpty }.joined(separator: " ")
            let hit = Memory.shared.passiveRecall(for: cue, excluding: &recalledIDs, limit: 2)
            if !hit.isEmpty { recalled = "\n\n" + hit }
        }
        let onboardingNote = Prompts.onboarding(FridayOnboardingCoordinator.shared.state.activeVoiceTutorialStep, greeting: onboarding.greetingPrompt != nil)
        onboarding.live = !onboardingNote.isEmpty
        onboarding.replyLogged = false
        let coaching = onboardingNote.isEmpty ? "" : Prompts.onboardingTour(onboardingNote)
        let instruction = Prompts.friday() + recalled + Writer.shared.recentWords + coaching
        let declarations = Tools.declarations(live: true)
        let session: any VoiceSession
        if Provider.shared.usesSpeechSession {
            session = SpeechSession(instruction: instruction, declarations: declarations)
        } else if Provider.shared.usesOpenAIVoice {
            session = RealtimeSession(instruction: instruction, declarations: declarations)
        } else {
            session = LiveSession(instruction: instruction, declarations: declarations)
        }
        session.holdsTurns = { [weak self] in
            guard let self else { return false }
            return self.key.pushToTalk || (self.key.keyHeld && !self.key.activeAtPress)
        }
        session.onEvent = { [weak self] event in self?.handle(event) }
        self.session = session
        session.open()
        startMicrophone()
    }

    func say(_ text: String) {
        heard += text
        UserTurns.heard()
        lastInputAt = Date()
        lastActivityAt = Date()
        state.phase = .thinking
        sendScreen()
        let recalled = Memory.shared.passiveRecall(for: text, excluding: &recalledIDs, limit: 3)
        if !recalled.isEmpty { session?.sendContext(recalled) }
        session?.sendText(text)
    }

    func notify(_ note: String) {
        guard session != nil else { return }
        pendingNotes.append(note)
        if !replying, toolWork == nil { flushNotes() }
    }

    private func flushNotes() {
        guard !pendingNotes.isEmpty else { return }
        let notes = pendingNotes.joined(separator: "\n")
        pendingNotes = []
        session?.sendText("[App] \(notes)\nTell the user in one short sentence.")
    }

    func sendAudio(_ pcm: Data) {
        _ = hear(pcm, level: AudioIO.level(of: pcm))
    }

    private func hear(_ pcm: Data, level: Float) -> Bool {
        guard session != nil, micOpen else {
            recentAudio.append(pcm)
            if recentAudio.count > Agent.wakePreroll { recentAudio.removeFirst(recentAudio.count - Agent.wakePreroll) }
            if session == nil, wake.isListening { wake.feed(pcm) }
            return false
        }
        stream(pcm, level: level)
        return true
    }

    func stream(_ pcm: Data, level: Float) {
        guard let session else { return }
        if level > AudioIO.voiceLevel { lastActivityAt = Date() }
        if level > AudioIO.speechLevel {
            if lastInputAt.map({ Date().timeIntervalSince($0) > 3 }) ?? true { sendScreen() }
            lastInputAt = Date()
        }
        if speakingAloud, !key.keyHeld, Config.speechEngine == .parakeet {
            holdWhileSpeaking(pcm)
            return
        }
        guard session.isReady else {
            key.pendingAudio.append(pcm)
            if key.pendingAudio.count > Agent.pendingLimit { key.pendingAudio.removeFirst(key.pendingAudio.count - Agent.pendingLimit) }
            return
        }
        flushPendingAudio()
        session.sendAudio(pcm)
    }

    func end(because reason: String = "you closed it") {
        guard let session else { return }
        onboarding.greetingPrompt = nil
        recordExchange(ending: true)
        if FridayOnboardingCoordinator.shared.state.stage == .tutorial(.fridayInterview) {
            FridayOnboardingCoordinator.shared.state.finishInterview()
        }
        Log.write("agent: conversation ended: \(reason)")
        frames?.cancel()
        frames = nil
        taskFrames?.cancel()
        taskFrames = nil
        idleTimer?.invalidate()
        idleTimer = nil
        toolWork?.cancel()
        toolWork = nil
        if let since = mic.runningSince {
            Log.write("audio: microphone gave \(mic.chunks) chunks in \(Int(Date().timeIntervalSince(since))) s, \(mic.silent) silent, loudest \(String(format: "%.2f", mic.loudest))")
        }
        mic = MicStats()
        audio.stop()
        resumePlaybackWaiters()
        audioStarted = false
        session.close()
        self.session = nil
        state.phase = .idle
        state.caption = ""
        state.actionText = ""
        state.micLevel = 0
        state.outLevel = 0
        lastInputAt = nil
        timedInputAt = nil
        replying = false
        pendingNotes = []
        key.pushToTalk = false
        visualNarration = VisualNarration()
        key.pendingAudio = Data()
        key.pendingDrawing = nil
        key.capturingDrawing = false
        key.pendingStreamEnd = false
        Lasso.shared.clearRecent()
        showMicrophone()
        let finished = transcript
        transcript = []
        recalledIDs = []
        if !finished.isEmpty {
            background.append(Task { await Memory.shared.consolidate(transcript: finished.joined(separator: "\n")) })
        }
        observer(.ended(reason))
        listenForWakeWord()
    }

    func stopEverything() {
        Log.write("agent: stop everything")
        InkOverlay.shared.clear()
        Computer.shared.stopShells()
        if Chat.shared.engine.replying { Chat.shared.engine.stop() }
        end(because: "stop everything")
    }

    func settle() async {
        let pending = background
        background = []
        for task in pending { await task.value }
    }

    func handle(_ event: LiveSession.Event) {
        switch event {
        case .ready(let resumed):
            if !key.capturingDrawing {
                let endHeld = key.pendingStreamEnd || (key.pushToTalk && !key.keyHeld && (!key.pendingAudio.isEmpty || key.pendingDrawing != nil))
                if let marked = key.pendingDrawing {
                    key.pendingDrawing = nil
                    flushPendingAudio()
                    session?.sendImage(marked, note: Agent.drawingNote)
                } else if !resumed {
                    sendScreen()
                }
                if endHeld { finishHeldSpeech() } else { flushPendingAudio() }
            }
            if toolWork == nil { state.phase = .listening }
            if !resumed, let waiting = Chat.shared.takeWaiting() { session?.sendContext(waiting) }
            if let prompt = onboarding.greetingPrompt {
                onboarding.greetingPrompt = nil
                session?.sendText(prompt)
            }
            observer(.ready(resumed: resumed))
        case .audio(let pcm):
            if onboarding.live && !onboarding.replyLogged {
                onboarding.replyLogged = true
                Log.write("onboarding live: reply audio")
            }
            audioBytesReceived += pcm.count
            lastActivityAt = Date()
            if !replying {
                replying = true
                logReplyTiming()
            }
            if let cut = talkedOverAt {
                let ms = Int(Date().timeIntervalSince(cut.date) * 1000)
                if !cutOff {
                    Log.write("agent: her audio plays again \(ms) ms after you talked over her")
                    talkedOverAt = nil
                } else if !cut.dropped {
                    Log.write("agent: her audio \(ms) ms after you talked over her is dropped")
                    talkedOverAt?.dropped = true
                }
            }
            guard !cutOff else { return }
            if !headless { audio.play(pcm) }
            if toolWork == nil { state.phase = .speaking }
        case .inputText(let text):
            heard += text
            UserTurns.heard()
            lastActivityAt = Date()
            state.caption = String(heard.suffix(120))
            FridayOnboardingCoordinator.shared.state.streamInterview(fromFriday: false, text: heard)
            if toolWork == nil && state.phase != .thinking { state.phase = .listening }
        case .outputText(let text):
            said += text
            spokenAloud += text
            if visualNarration.speaking { visualNarration.spoke = true }
            state.caption = String(said.suffix(120))
            FridayOnboardingCoordinator.shared.state.streamInterview(fromFriday: true, text: said)
        case .userStoppedSpeaking:
            if state.phase == .listening { state.phase = .thinking }
            let cue = heard.trimmingCharacters(in: .whitespacesAndNewlines)
            if cue.count >= 6 {
                let recalled = Memory.shared.passiveRecall(for: cue, excluding: &recalledIDs, limit: 3)
                if !recalled.isEmpty { session?.sendContext(recalled) }
            }
        case .interrupted:
            Task { await Plugins.shared.stop("you started talking") }
            visualNarration = VisualNarration()
            replying = false
            cutOff = false
            audio.flush()
            resumePlaybackWaiters()
            if toolWork == nil { state.phase = .listening }
        case .turnComplete:
            replying = false
            cutOff = false
            if !audio.isPlaying { forgetSpokenAloud() }
            turnComplete()
            if visualNarration.speaking, visualNarration.spoke {
                visualNarration.speaking = false
                visualNarration.spoke = false
                if visualNarration.reply != nil {
                    flushVisualNarration()
                } else if visualNarration.done {
                    visualNarration = VisualNarration()
                }
            } else if visualNarration.active, !visualNarration.speaking, visualNarration.reply != nil {
                flushVisualNarration()
            }
        case .toolCalls(let calls):
            lastActivityAt = Date()
            runTools(calls)
        case .toolCallsCancelled:
            Log.write("live: the cloud cancelled the running tool calls")
            cancelTools()
        case .searched(let queries):
            lastActivityAt = Date()
            webSearchQueries.append(contentsOf: queries)
            if !actions.contains("Searched the web") { actions.append("Searched the web") }
            Log.write("live: searched \(queries.joined(separator: ", "))")
        case .reconnecting:
            state.phase = .connecting
        case .closed(let reason):
            fail(reason)
        }
    }

    private func startMicrophone() {
        guard !headless, !audioStarted else { return }
        audioStarted = true
        let requested = Date()
        Task { [weak self] in
            guard await AudioIO.requestMicrophone() else {
                self?.fail("Microphone access is off. Allow Friday in System Settings > Privacy & Security > Microphone.")
                return
            }
            guard let self, self.session != nil else { return }
            do {
                try self.audio.start()
                self.mic.runningSince = Date()
                Log.write("audio: microphone running \(Int(Date().timeIntervalSince(requested) * 1000)) ms after the request")
            } catch {
                Log.write("agent: audio start failed: \(error)")
                self.fail((error as? FridayError)?.message ?? "Microphone or speaker could not start. Try another input in System Settings > Sound.")
            }
        }
    }

    func cancelTools() {
        toolWork?.cancel()
        toolWork = nil
        state.actionText = ""
        state.phase = .listening
    }

    private func turnComplete() {
        let awaitingReplyAfterTool = said.isEmpty && actions.contains { $0 != "Searched the web" }
        guard toolWork == nil, !awaitingReplyAfterTool else { return }
        recordExchange(ending: false)
        flushNotes()
        if headless || !audio.isPlaying { playbackFinished() }
    }

    private func logReplyTiming() {
        guard let input = lastInputAt, input != timedInputAt else { return }
        timedInputAt = input
        let total = Int(Date().timeIntervalSince(input) * 1000)
        Log.write("timing: Friday's first sound came \(total) ms after it last heard you (\(Int(toolTime * 1000)) ms of that in tools)")
        if !(session is SpeechSession) {
            LatencyTracker.shared.record(.init(mode: "cloud", model: Provider.shared.liveModelName, totalMs: total, phases: [.init(kind: .cloud, startMs: 0, durationMs: total)]))
        }
        toolTime = 0
        observer(.firstSound(milliseconds: total))
    }

    private func recordExchange(ending: Bool) {
        let user = heard
        let assistant = said
        let taken = actions
        heard = ""
        said = ""
        actions = []
        guard !user.isEmpty || !assistant.isEmpty || !taken.isEmpty else { return }
        if !assistant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { noiseTurns = 0 }
        let joinedActions = taken.joined(separator: "; ")
        transcript.append("User: \(user)")
        if !taken.isEmpty { transcript.append("Actions: \(joinedActions)") }
        transcript.append("Friday: \(assistant)")
        let actionsText = taken.isEmpty ? "" : " | actions=\(joinedActions)"
        Log.write("exchange\(ending ? " (last before the conversation ended)" : ""): user=\(user)\(actionsText) | friday=\(assistant)")
        background.append(Task { await Memory.shared.learn(user: user, assistant: assistant, actions: taken) })
        let tour = FridayOnboardingCoordinator.shared.state
        switch tour.stage {
        case .tutorial(.voiceHello): tour.noteVoiceHello(heard: user, reply: assistant)
        case .tutorial(.fridayInterview): tour.noteInterviewExchange(user: user, friday: assistant)
        default: break
        }
        observer(.exchange(user: user, assistant: assistant))
    }

    private func playbackFinished() {
        logWhileSpeaking("she finished")
        forgetSpokenAloud()
        resumePlaybackWaiters()
        if endRequested {
            end(because: "Friday ended it (end_conversation)")
        } else if state.phase == .speaking || state.phase == .thinking {
            state.phase = .listening
        }
    }

    func resumePlaybackWaiters() {
        let waiters = playbackWaiters
        playbackWaiters = []
        waiters.forEach { $0.resume() }
    }

    func waitForPlayback() async {
        guard !headless, audio.isPlaying else { return }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                guard audio.isPlaying, !Task.isCancelled else {
                    continuation.resume()
                    return
                }
                playbackWaiters.append(continuation)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resumePlaybackWaiters() }
        }
    }

    private func fail(_ reason: String) {
        Log.write("agent: failed: \(reason)")
        end(because: "error: \(reason)")
        state.errorText = reason
        state.phase = .error
        observer(.failed(reason))
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard let self, self.state.phase == .error else { return }
            self.state.phase = .idle
            self.state.errorText = ""
        }
    }
}
