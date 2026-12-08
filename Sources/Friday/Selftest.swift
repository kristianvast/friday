import CryptoKit
import AppKit
import FridayUI
import AVFoundation

@MainActor
final class Selftest {
    private enum Signal {
        case notice(Agent.Notice)
        case timeout(Int)
    }

    private let agent = Agent(headless: true)
    private let stream: AsyncStream<Signal>
    private let feed: AsyncStream<Signal>.Continuation
    private var waits = 0

    init() {
        (stream, feed) = AsyncStream<Signal>.makeStream()
        agent.observer = { [feed] notice in feed.yield(.notice(notice)) }
    }

    static func run(_ arguments: [String]) async -> Int32 {
        let name = arguments.first ?? ""
        if name == "mcp" { return await MCPSelftest.run(Array(arguments.dropFirst())) }
        let test = Selftest()
        let passed: Bool
        switch name {
        case "onboarding": passed = Onboarding.selftest()
        case "startup": passed = LaunchAtLogin.selftest()
        case "updater": passed = await Updater.selftest()
        case "provider": passed = await Provider.selftest()
        case "omo-subscriptions": passed = await Provider.subscriptionSelftest(arguments.dropFirst().first)
        case "cloud-coding": passed = await CloudCoding.selftest()
        case "skills": passed = await Skills.selftest()
        case "plugins": passed = await Plugins.selftest()
        case "plugins-store": passed = await Plugins.storeSelftest()
        case "friday-onboarding": passed = await test.fridayOnboarding()
        case "voice-preview": passed = Onboarding.previewSelftest()
        case "permissions": passed = await Permissions.selftest()
        case "guide": passed = Guide.selftest()
        case "issue": passed = await IssueReporter.selftest()
        case "keyboard": passed = await Computer.selftest()
        case "secrets": passed = Secrets.selftest()
        case "calendar": passed = CalendarEvent.selftest()
        case "google-calendar": passed = await GoogleCalendar.selftest()
        case "calendar-book": passed = await GoogleCalendar.bookSelftest()
        case "calendar-accounts": passed = await GoogleCalendar.accountsSelftest()
        case "google-calendar-live": passed = await GoogleCalendar.liveSelftest()
        case "github": passed = await GitHub.selftest()
        case "chat": passed = await Chat.selftest()
        case "local-routing": passed = await SpeechSession.routingSelftest()
        case "capture": passed = await Capture.selftest()
        case "capture-live": passed = await Capture.liveSelftest()
        case "writer": passed = await Writer.selftest()
        case "field-face": passed = FieldFace.selftest()
        case "files": passed = Files.selftest()
        case "lessons": passed = await Lessons.selftest()
        case "lasso": passed = Lasso.selftest(shot: arguments.dropFirst().first)
        case "lasso-live": passed = await test.lassoLive(saveMarked: arguments.dropFirst().first)
        case "screen": passed = await Screen.selftest()
        case "memory": passed = await Memory.selftest()
        case "memory-dream": passed = await Memory.dreamSelftest()
        case "memory-bench": passed = await Memory.benchSelftest()
        case "memory-save": passed = await Saved.selftest()
        case "reminders": passed = await Proactive.selftest()
        case "meeting": passed = await Meeting.selftest()
        case "meeting-tap": passed = await Meeting.tapSelftest()
        case "cloud-context": passed = await CloudContext.selftest()
        case "sealed": passed = await Account.sealedSelftest()
        case "agent-bridge": passed = await AgentBridge.selftest()
        case "subagents": passed = await Subagents.selftest()
        case "subagents-live": passed = await Subagents.liveSelftest(folder: arguments.dropFirst().first)
        case "subagents-heads": passed = Subagents.headsSelftest()
        case "subagents-zoo": passed = await Subagents.zooSelftest()
        case "dashboard": passed = await DashboardSelftest.selftest()
        case "dashboard-shot": passed = await DashboardSelftest.shot(Array(arguments.dropFirst()))
        case "doctor": passed = await test.doctor(arguments)
        case "audio": passed = await test.audio()
        case "audio-recovery": passed = await AudioIO.selftest()
        case "live": passed = await test.live()
        case "web-search": passed = await test.webSearch()
        case "end-mid-turn": passed = await test.endMidTurn()
        case "push-to-talk": passed = await test.pushToTalk()
        case "open-talk": passed = await test.openTalk()
        case "talk-over": passed = await test.talkOver()
        case "wake": passed = await test.wake()
        case "dictation": passed = await test.dictation()
        case "idle": passed = await test.idle()
        case "noise": passed = await test.noise()
        case "voice": passed = await test.voice()
        case "cloud-handoff": passed = await test.cloudHandoff(arguments.dropFirst().first)
        case "extension-call": passed = await test.extensionCall(Array(arguments.dropFirst()))
        case "local-models": passed = await test.localModels(arguments.dropFirst().first)
        case "refusal": passed = Agent.refusalSelftest()
        case "draw-aloud": passed = await test.drawAloud(arguments.dropFirst().first ?? "Draw a ring around the Save button on my screen.")
        case "memory-write": passed = await test.memoryWrite()
        case "memory-read": passed = await test.memoryRead()
        case "soak": passed = await test.soak(seconds: Double(arguments.dropFirst().first ?? "") ?? 160)
        default:
            print("Unknown selftest '\(name)'")
            return 2
        }
        test.agent.stopEverything()
        await test.agent.settle()
        print("SELFTEST \(passed ? "PASS" : "FAIL") \(name)")
        return passed ? 0 : 1
    }

    private func wait(_ seconds: Double, for match: @escaping (Agent.Notice) -> Bool) async -> Agent.Notice? {
        waits += 1
        let mine = waits
        let timer = Task { [feed] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            feed.yield(.timeout(mine))
        }
        defer { timer.cancel() }
        for await signal in stream {
            switch signal {
            case .timeout(let id) where id == mine:
                return nil
            case .notice(let notice):
                if case .failed(let reason) = notice {
                    print("agent failed: \(reason)")
                    return nil
                }
                if match(notice) { return notice }
            default:
                continue
            }
        }
        return nil
    }

    private func connect() async -> Bool {
        agent.start()
        let ready = await wait(30) { if case .ready = $0 { return true } else { return false } }
        print("connected: \(ready != nil)")
        return ready != nil
    }

    private func exchange(_ seconds: Double) async -> (user: String, assistant: String)? {
        let notice = await wait(seconds) { if case .exchange = $0 { return true } else { return false } }
        guard case .exchange(let user, let assistant)? = notice else { return nil }
        print("user: \(user)\nfriday: \(assistant)")
        return (user, assistant)
    }

    private func fridayOnboarding() async -> Bool {
        guard FridayOnboardingState.selftest() else {
            print("friday-onboarding: base state selftest failed")
            return false
        }

        let hooksState = FridayOnboardingState()
        var pickedDiscovery: (String, String?)?
        var chosenSkills: [String]?
        hooksState.onDiscoveryPicked = { pickedDiscovery = ($0, $1) }
        hooksState.onSkillsChosen = { chosenSkills = $0 }

        hooksState.jump(to: .whereHeardAbout)
        hooksState.pickedDiscoveryChannel = .other
        hooksState.otherDiscoveryDetail = "Hacker News"
        hooksState.advancePreSignIn()
        guard pickedDiscovery?.0 == "other", pickedDiscovery?.1 == "Hacker News" else {
            print("friday-onboarding: onDiscoveryPicked mismatch: \(String(describing: pickedDiscovery))")
            return false
        }

        hooksState.jump(to: .skillSelection)
        hooksState.selectedSkillIDs = ["apple-notes", "notion", "spotify"]
        hooksState.unavailableSkillIDs = ["notion"]
        hooksState.advancePreSignIn()
        guard chosenSkills == ["apple-notes", "spotify"] else {
            print("friday-onboarding: onSkillsChosen mismatch: \(String(describing: chosenSkills))")
            return false
        }

        let interviewState = FridayOnboardingState()
        var savedPairs: [(question: String, answer: String)] = []
        interviewState.onInterviewFinished = { pairs in
            savedPairs = pairs
            Onboarding.saveInterviewToMemory(pairs)
        }
        interviewState.jump(to: .fridayInterview)
        interviewState.noteInterviewExchange(user: "", friday: "What are you working on these days?")
        interviewState.streamInterview(fromFriday: false, text: "Building a Swift")
        interviewState.streamInterview(fromFriday: false, text: "Building a Swift macOS voice")
        interviewState.streamInterview(fromFriday: true, text: "Nice.")
        guard interviewState.interviewTranscript.map(\.text) == ["What are you working on these days?", "Building a Swift macOS voice", "Nice."] else {
            print("friday-onboarding: interview did not stream live: \(interviewState.interviewTranscript.map(\.text))")
            return false
        }
        interviewState.noteInterviewExchange(user: "Building a Swift macOS voice assistant", friday: "Nice. What eats your week?")
        guard interviewState.interviewTranscript.count == 3 else {
            print("friday-onboarding: streamed interview lines were duplicated: \(interviewState.interviewTranscript.map(\.text))")
            return false
        }
        interviewState.submitInterviewAnswer("Triaging email and PR reviews")
        interviewState.skipInterview()
        let recentNotes = Memory.shared.recent(limit: 10)
        let savedToMemory = savedPairs.count == 2
            && savedPairs[0].question == "What are you working on these days?"
            && savedPairs[1].question == "Nice. What eats your week?"
            && recentNotes.contains(where: { $0.text.contains("Building a Swift macOS voice assistant") })
            && recentNotes.contains(where: { $0.text.contains("Triaging email and PR reviews") })
        guard savedToMemory else {
            print("friday-onboarding: interview memory save failed (pairs=\(savedPairs.count), recent=\(recentNotes.count))")
            return false
        }

        let prevAppLang = Config.appLanguage
        let prevVoiceLang = Config.voiceLanguage
        defer {
            Config.appLanguage = prevAppLang
            Config.voiceLanguage = prevVoiceLang
        }
        Config.appLanguage = "fr"
        Config.voiceLanguage = "es"
        let voiceInst = Prompts.friday(chat: false)
        let chatInst = Prompts.friday(chat: true)
        let langOK = Config.appLanguage == "fr"
            && Config.voiceLanguage == "es"
            && voiceInst.contains("Speak Spanish.")
            && voiceInst.contains("Reply in French.")
            && chatInst.contains("Reply in French.")
            && LiveSession.speechLanguageCode(for: "es") == "es-US"
            && LiveSession.speechLanguageCode(for: "auto") == nil
        let tour = FridayOnboardingCoordinator.shared.state
        defer { tour.replayFromBeginning() }
        let gestures: [(FridayJumpStep, FridayTutorialStep, String, String)] = [
            (.drawDemo, .drawDemo, "circle", "draw"), (.drawHologram, .drawHologram, "tap", "draw"),
            (.drawToAsk, .drawToAsk, "draw", "circle"), (.fridayDrive, .fridayDrive, "draw", "drive"),
            (.emailDraft, .emailDraft, "dictate", "tap"), (.dictation, .dictation, "twice", "dictate"),
            (.editText, .editText, "dictate", "twice"),
        ]
        for (jump, step, wrong, right) in gestures {
            tour.completedTutorialSteps = []
            tour.jump(to: jump)
            Onboarding.shared.noteGesture(wrong)
            let early = tour.completedTutorialSteps.contains(step)
            Onboarding.shared.noteGesture(right)
            guard !early, tour.completedTutorialSteps.contains(step) else {
                print("friday-onboarding: \(step.rawValue) did not complete on its real gesture only")
                return false
            }
        }
        guard FridayOnboardingCatalog.languages.contains(where: { $0.code == "no" }) else {
            print("friday-onboarding: Norwegian missing from the language list")
            return false
        }
        let unspoken = FridayOnboardingCatalog.languages.filter { LiveSession.speechLanguageCode(for: $0.code) == nil }
        guard unspoken.isEmpty else {
            print("friday-onboarding: onboarding lists languages Live cannot speak: \(unspoken.map(\.code))")
            return false
        }
        guard langOK else {
            print("friday-onboarding: language instruction/setup check failed")
            return false
        }

        var detector = TalkKey.ControlDoubleTap()
        let tap1Down = !detector.flagsChanged(control: true, otherModifiers: false, time: 1.0)
        let tap1Up = !detector.flagsChanged(control: false, otherModifiers: false, time: 1.1)
        let tap2Down = !detector.flagsChanged(control: true, otherModifiers: false, time: 1.25)
        let tap2Up = detector.flagsChanged(control: false, otherModifiers: false, time: 1.32)

        var slow = TalkKey.ControlDoubleTap()
        _ = slow.flagsChanged(control: true, otherModifiers: false, time: 1.0)
        _ = slow.flagsChanged(control: false, otherModifiers: false, time: 1.1)
        _ = slow.flagsChanged(control: true, otherModifiers: false, time: 2.0)
        let slowRejected = !slow.flagsChanged(control: false, otherModifiers: false, time: 2.05)

        var chorded = TalkKey.ControlDoubleTap()
        _ = chorded.flagsChanged(control: true, otherModifiers: false, time: 1.0)
        _ = chorded.flagsChanged(control: false, otherModifiers: false, time: 1.05)
        _ = chorded.flagsChanged(control: true, otherModifiers: true, time: 1.15)
        let chordRejected = !chorded.flagsChanged(control: false, otherModifiers: false, time: 1.2)

        var interrupted = TalkKey.ControlDoubleTap()
        _ = interrupted.flagsChanged(control: true, otherModifiers: false, time: 1.0)
        _ = interrupted.flagsChanged(control: false, otherModifiers: false, time: 1.05)
        interrupted.otherKey()
        _ = interrupted.flagsChanged(control: true, otherModifiers: false, time: 1.15)
        let keyRejected = !interrupted.flagsChanged(control: false, otherModifiers: false, time: 1.2)

        guard tap1Down && tap1Up && tap2Down && tap2Up && slowRejected && chordRejected && keyRejected else {
            print("friday-onboarding: double-tap Control detection failed")
            return false
        }

        if let original = FridaySystemAudio.readOutputVolume() {
            defer { _ = FridaySystemAudio.restoreOutputVolume(original) }
            let target = original.percent == 50 ? 40 : 50
            let setOK = FridaySystemAudio.setOutputVolume(percent: target, unmute: true)
            let readBack = FridaySystemAudio.readOutputVolume()
            let volOK = setOK && readBack != nil && abs((readBack?.percent ?? -100) - target) <= 4 && readBack?.muted == false
            guard volOK else {
                print("friday-onboarding: CoreAudio volume set/read failed (target=\(target), read=\(String(describing: readBack)))")
                return false
            }
        }

        let sourceRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let onboardingSource = sourceRoot.appendingPathComponent("FridayUI/FridayOnboarding")
        let files = (try? FileManager.default.contentsOfDirectory(at: onboardingSource, includingPropertiesForKeys: nil)) ?? []
        let forbidden = [".mp4", "AVPlayer", "AVURLAsset", "FilmURL", "films-onboarding/renders", "_FILM"]
        guard !files.isEmpty, files.filter({ $0.pathExtension == "swift" }).allSatisfy({ file in
            guard let source = try? String(contentsOf: file, encoding: .utf8) else { return false }
            return forbidden.allSatisfy { !source.contains($0) }
        }) else {
            print("friday-onboarding: film resolution or playback code in an onboarding stage")
            return false
        }

        return true
    }

    private func doctor(_ arguments: [String]) async -> Bool {
        print("provider: \(Provider.shared.statusTitle) — \(Provider.shared.statusSubtitle)")
        if let seen = Capture.front() {
            print("capture: \(seen.app) | \(seen.title) | \(seen.url) | focus \(seen.focusRole) | \(seen.content.count) characters")
        } else {
            print("capture: nothing (the front window is excluded, private or unreadable)")
        }
        print("list_open: \(String(data: encodeJSON(Computer.shared.listOpen()), encoding: .utf8) ?? "")")
        print("front: \(Computer.shared.front())")
        if arguments.count >= 3, let x = Double(arguments[1]), let y = Double(arguments[2]) {
            print("at \(Int(x)), \(Int(y)): \(Computer.shared.describeElement(at: CGPoint(x: x, y: y)))")
        }
        await Permissions.shared.refresh()
        for kind in Permissions.Kind.allCases { print("\(kind.title): \(Permissions.shared[kind].rawValue)") }
        do {
            for display in Screen.displays() {
                _ = Screen.show(display.number)
                let jpeg = try await Screen.capture()
                let image = NSBitmapImageRep(data: jpeg)
                print("screen capture of \(display.summary): \(image?.pixelsWide ?? 0)x\(image?.pixelsHigh ?? 0), \(jpeg.count) bytes")
            }
            _ = Screen.show(0)
        } catch {
            print("screen capture failed: \(error.localizedDescription)")
        }
        do {
            if Provider.shared.usesCloud {
                _ = try await Account.shared.idToken()
                print("friday cloud token: ok")
            } else {
                let status = try await Provider.shared.testConnection()
                print("provider check: \(status)")
            }
        } catch {
            print("provider check failed: \(error.localizedDescription)")
            return false
        }
        return true
    }

    private func audio() async -> Bool {
        guard await AudioIO.requestMicrophone() else {
            print("microphone permission denied")
            return false
        }
        let channelsOthersGet = { let engine = AVAudioEngine(); return withExtendedLifetime(engine) { engine.inputNode.outputFormat(forBus: 0).channelCount } }
        let sharedChannels = channelsOthersGet()
        let volume = (Computer.shared.shell("osascript -e 'output volume of (get volume settings)'")["output"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        _ = Computer.shared.shell("osascript -e 'set volume output volume 60'")
        defer { if Int(volume) != nil { _ = Computer.shared.shell("osascript -e 'set volume output volume \(volume)'") } }
        let sentence = "Here is a longer answer, so the echo canceller can learn this room. I keep talking for several seconds, and the microphone should not hear me at all."
        guard let speech = synthesize(sentence, voice: "Daniel", rate: 24000) else { return false }
        do { _ = try await Parakeet.shared.prepare() } catch {
            print("Parakeet did not load: \(error.localizedDescription)")
            return false
        }
        let io = AudioIO()
        let raw = AudioIO(listenOnly: true)
        var chunks = 0
        var bytes = 0
        var finished = false
        var measuring = false
        var rawLoudest: Float = 0
        var cleanedLoudest: Float = 0
        var rawSpeech = 0
        var cleanedSpeech = 0
        var counting = false
        var cleanedUser = 0
        var recordingOver = false
        var echoOnly = Data()
        var overHer = Data()
        io.onMicrophone = { pcm, level in
            DispatchQueue.main.async {
                chunks += 1
                bytes += pcm.count
                if counting, level > AudioIO.speechLevel { cleanedUser += 1 }
                if recordingOver { overHer.append(pcm) }
                if measuring {
                    echoOnly.append(pcm)
                    cleanedLoudest = max(cleanedLoudest, level)
                    if level > AudioIO.speechLevel { cleanedSpeech += 1 }
                }
            }
        }
        raw.onMicrophone = { _, level in
            DispatchQueue.main.async {
                guard measuring else { return }
                rawLoudest = max(rawLoudest, level)
                if level > AudioIO.speechLevel { rawSpeech += 1 }
            }
        }
        io.onPlaybackFinished = { finished = true }
        do { try io.start() } catch {
            print("audio start failed: \(error.localizedDescription)")
            return false
        }
        var tone = Data()
        for index in 0..<12000 {
            let sample = Int16(sin(Double(index) * 2 * .pi * 440 / 24000) * 1500)
            withUnsafeBytes(of: sample.littleEndian) { tone.append(contentsOf: $0) }
        }
        io.play(tone)
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        let beforeChange = chunks
        io.simulateDeviceChange()
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let afterChange = chunks - beforeChange
        do { try raw.start() } catch {
            print("raw microphone start failed: \(error.localizedDescription)")
            return false
        }
        for pass in 1...2 {
            finished = false
            io.play(speech)
            measuring = pass == 2
            let speechDeadline = Date().addingTimeInterval(20)
            while !finished, Date() < speechDeadline { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        measuring = false
        let userFile = FileManager.default.temporaryDirectory.appendingPathComponent("friday-user-\(getpid()).aiff").path
        _ = Computer.shared.shell("say -v Samantha -o '\(userFile)' 'Stop, what is two plus two? Tell me the answer right now, please.'")
        defer { try? FileManager.default.removeItem(atPath: userFile) }
        func userSpeaks() async -> Int {
            cleanedUser = 0
            counting = true
            await Task.detached { _ = Computer.shared.shell("afplay '\(userFile)'") }.value
            try? await Task.sleep(nanoseconds: 300_000_000)
            counting = false
            return cleanedUser
        }
        let userAlone = await userSpeaks()
        finished = false
        io.play(speech)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        recordingOver = true
        let userOver = await userSpeaks()
        recordingOver = false
        let overDeadline = Date().addingTimeInterval(20)
        while !finished, Date() < overDeadline { try? await Task.sleep(nanoseconds: 100_000_000) }
        print("a voice Friday doesn't know (you): \(userAlone) speech-loud chunks alone, \(userOver) while talking over her")
        func talkOvers(in audio: Data) async -> [String] {
            var found: [String] = []
            var listener = Agent.TalkOverListener()
            for start in stride(from: 0, to: audio.count, by: 3200) {
                guard let check = listener.add(audio.subdata(in: start..<min(start + 3200, audio.count))) else { continue }
                do {
                    let text = try await Parakeet.shared.transcribe(check.samples)
                    if listener.confirm(text, spoken: sentence, loud: check.loud) { found.append(text) }
                } catch {
                    print("Parakeet failed: \(error.localizedDescription)")
                }
            }
            return found
        }
        let falseAlarms = await talkOvers(in: echoOnly)
        let caught = await talkOvers(in: overHer)
        print("talk-over check on her echo alone (must stay empty): \(falseAlarms)")
        print("talk-over check while the other voice talks over her (must catch it): \(caught)")
        raw.stop()
        io.stop()
        let listener = AudioIO(listenOnly: true)
        do {
            async let first: Void = listener.startWhenReady()
            async let second: Void = listener.startWhenReady()
            _ = try await (first, second)
        } catch {
            print("wake listener start failed: \(error.localizedDescription)")
            return false
        }
        let deadline = Date().addingTimeInterval(3)
        var channelsAfter = channelsOthersGet()
        while channelsAfter != sharedChannels, Date() < deadline {
            try? await Task.sleep(nanoseconds: 200_000_000)
            channelsAfter = channelsOthersGet()
        }
        listener.stop()
        print("microphone chunks: \(chunks), bytes: \(bytes), playback finished: \(finished)")
        print("while Friday spoke a second time: raw microphone loudest \(String(format: "%.2f", rawLoudest)), after echo cancelling \(String(format: "%.2f", cleanedLoudest)); chunks loud enough to count as speech: \(rawSpeech) raw, \(cleanedSpeech) after echo cancelling")
        if rawLoudest <= AudioIO.speechLevel { print("the speakers were too quiet for the raw microphone to hear Friday; turn the volume up") }
        print("after a device change: \(io.deviceChanges) change notice(s), \(afterChange) microphone chunks in 4 s")
        print("microphone channels other apps get: \(sharedChannels) before, \(channelsAfter) with the wake listener started right after stop")
        return chunks > 20 && bytes > 40000 && finished && io.deviceChanges <= 2 && afterChange > 30 && channelsAfter == sharedChannels
            && rawSpeech >= 10 && falseAlarms.isEmpty && !caught.isEmpty
    }

    private func live() async -> Bool {
        guard await connect() else { return false }
        agent.say("Say hello in one short sentence.")
        guard let reply = await exchange(40) else { return false }
        print("audio bytes: \(agent.audioBytesReceived)")
        return agent.audioBytesReceived > 0 && !reply.assistant.isEmpty
    }

    private func webSearch() async -> Bool {
        guard await connect() else { return false }
        agent.say("Search the web right now for the latest released version of Bun and answer in one short sentence.")
        guard let searched = await exchange(45) else { return false }
        let queries = agent.webSearchQueries
        print("web search queries: \(queries)")
        agent.say("Check Friday's guide for how the talk key works and answer in one short sentence.")
        guard let guided = await exchange(45) else { return false }
        print("tools run: \(agent.toolsRun), audio bytes: \(agent.audioBytesReceived)")
        return agent.audioBytesReceived > 0 && !searched.assistant.isEmpty && !queries.isEmpty
            && !guided.assistant.isEmpty && agent.toolsRun.contains(Guide.name)
    }

    private func endMidTurn() async -> Bool {
        guard await connect() else { return false }
        agent.say("Tell me a long story about a fox who learns to sail.")
        guard case .firstSound(let milliseconds)? = await wait(30, for: { if case .firstSound = $0 { return true } else { return false } }) else {
            print("no reply sound arrived")
            return false
        }
        print("first sound after \(milliseconds) ms; closing the conversation mid-reply")
        var recorded: (user: String, assistant: String)?
        var reason = ""
        let previous = agent.observer
        agent.observer = { notice in
            if case .exchange(let user, let assistant) = notice { recorded = (user, assistant) }
            if case .ended(let why) = notice { reason = why }
            previous(notice)
        }
        agent.end()
        print("recorded: user=\(recorded?.user ?? "nothing") | friday=\(recorded?.assistant ?? "nothing")\nended: \(reason)")
        return milliseconds > 0 && recorded?.user.lowercased().contains("fox") == true && reason == "you closed it"
    }

    private func synthesize(_ text: String, voice: String? = nil, rate: Int = 16000) -> Data? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("friday-speech-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let spoken = folder.appendingPathComponent("q.aiff").path
        let converted = folder.appendingPathComponent("q.wav").path
        let voiceArg = voice.map { "-v '\($0)' " } ?? ""
        _ = Computer.shared.shell("say \(voiceArg)-o '\(spoken)' '\(text)' && afconvert -f WAVE -d LEI16@\(rate) -c 1 '\(spoken)' '\(converted)'")
        guard let wave = FileManager.default.contents(atPath: converted), let marker = wave.range(of: Data("data".utf8)) else {
            print("could not synthesize speech: \(text)")
            return nil
        }
        let leadingSilence = Data(count: rate * 2 * 6 / 10)
        return leadingSilence + wave.subdata(in: (marker.upperBound + 4)..<wave.count)
    }

    private func feed(_ pcm: Data, to send: ((Data) -> Void)? = nil) async {
        let send = send ?? agent.sendAudio
        let chunk = 3200
        var offset = 0
        while offset < pcm.count, !Task.isCancelled {
            send(pcm.subdata(in: offset..<min(offset + chunk, pcm.count)))
            offset += chunk
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func pushToTalk() async -> Bool {
        guard let hello = synthesize("Hello."),
              let quick = synthesize("What is the capital of Sweden?"),
              let first = synthesize("What is the capital of Norway?"),
              let chatter = synthesize("Martin, do you want some coffee? I will make a pot."),
              let second = synthesize("What is two plus two?") else { return false }
        var reason = ""
        let previous = agent.observer
        agent.observer = { notice in
            if case .ended(let why) = notice { reason = why }
            previous(notice)
        }

        func late(_ pcm: Data) -> Int {
            let start = stride(from: 0, to: pcm.count, by: 1600).first {
                AudioIO.level(of: pcm.subdata(in: $0..<min($0 + 1600, pcm.count))) > AudioIO.speechLevel
            } ?? 0
            return start + 8000
        }

        agent.talkKeyDown()
        agent.sendAudio(quick)
        let releasedEarly = agent.session?.isReady != true
        agent.talkKeyUp()
        let answered = await exchange(20)
        print("cold hold released before Live was ready (\(releasedEarly ? "not ready" : "already ready")): \(answered.map { "answered \"\($0.assistant)\"" } ?? "no answer")")
        agent.end()
        guard releasedEarly, let answered, answered.user.lowercased().contains("sweden"), !answered.assistant.isEmpty else { return false }

        let helloCut = late(hello)
        await feed(hello.prefix(helloCut))
        agent.talkKeyDown()
        await feed(Data(hello.dropFirst(helloCut)))
        while agent.isActive, agent.session?.isReady != true { await feed(Data(count: 3200)) }
        await feed(Data(count: 32000))
        agent.talkKeyUp()
        let greeted = await exchange(15)
        print("cold hold released 1 s after Live was ready: \(greeted.map { "answered \"\($0.assistant)\"" } ?? "no answer")")
        agent.end()
        guard greeted != nil else { return false }

        let firstCut = late(first)
        await feed(first.prefix(firstCut))
        agent.talkKeyDown()
        await feed(Data(first.dropFirst(firstCut)) + Data(count: 48000))
        let early = await exchange(4)
        print("while the key was held after a pause: \(early.map { "answered \"\($0.assistant)\"" } ?? "quiet")")
        agent.talkKeyUp()
        guard early == nil, let one = await exchange(30) else {
            print("no answer after the first hold")
            return false
        }
        let firstHeard = one.user.lowercased().contains("what") && one.user.lowercased().contains("norway")

        await feed(chatter + Data(count: 32000))
        let stray = await exchange(8)
        print("while the key was up: \(stray.map { "heard \"\($0.user)\"" } ?? "nothing heard")")

        let secondCut = late(second)
        await feed(second.prefix(secondCut))
        agent.talkKeyDown()
        await feed(Data(second.dropFirst(secondCut)))
        agent.talkKeyUp()
        guard let two = await exchange(30) else {
            print("no answer after the second hold")
            return false
        }

        agent.talkKeyDown()
        agent.talkKeyUp()
        print("after tap: \(agent.isActive ? "still open" : "closed (\(reason))")")
        return firstHeard && !one.assistant.isEmpty && stray == nil
            && two.user.lowercased().contains("what") && !two.assistant.isEmpty
            && !agent.isActive && reason == "you closed it"
    }

    private func talkOver() async -> Bool {
        let ownWords = !Agent.talksOver("digital", spoken: "Let me spin you a yarn about digital pioneers")
            && !Agent.talksOver("weaving a mad", spoken: "weaving tales of mainframes, a mad symphony of logic gates")
            && !Agent.talksOver("And the money up button should not get up.", spoken: "I keep talking for several seconds, and the microphone should not hear me at all.")
            && Agent.talksOver("Stop, what's two plus two?", spoken: "The fjords of Norway were carved by glaciers over thousands of years")
        func pcmChunk(amplitude: Int16, bytes: Int = 3200) -> Data {
            var data = Data(capacity: bytes)
            for _ in 0..<(bytes / 2) { withUnsafeBytes(of: amplitude.littleEndian) { data.append(contentsOf: $0) } }
            return data
        }
        let silent = pcmChunk(amplitude: 0)
        let quiet = pcmChunk(amplitude: 550)   // level ~0.10 (between voiceLevel 0.06 and speechLevel 0.15)
        let loud = pcmChunk(amplitude: 1400)   // level ~0.26 (> speechLevel 0.15)
        let spoken = "The fjords of Norway were carved by glaciers over thousands of years"
        var quietListener = Agent.TalkOverListener()
        var quietCheck: Agent.TalkOverListener.Check?
        for _ in 0..<5 { quietCheck = quietListener.add(quiet) }
        let quietNeedsTwo = (quietCheck?.loud == false)
            && !quietListener.confirm("Open it please.", spoken: spoken, loud: quietCheck?.loud ?? true)
            && quietListener.confirm("Open it please.", spoken: spoken, loud: quietCheck?.loud ?? true)
        quietListener.resetConfirmation()
        let resetWorks = !quietListener.confirm("Open it please.", spoken: spoken, loud: false)
        var loudListener = Agent.TalkOverListener()
        var loudCheck: Agent.TalkOverListener.Check?
        for chunk in [silent, loud, loud, silent, silent] { loudCheck = loudListener.add(chunk) }
        let loudStopsFirst = (loudCheck?.loud == true)
            && loudListener.confirm("Open it please.", spoken: spoken, loud: loudCheck?.loud ?? false)
        var straddleListener = Agent.TalkOverListener()
        for chunk in [silent, silent, silent, silent, loud] { _ = straddleListener.add(chunk) }
        var straddleCheck: Agent.TalkOverListener.Check?
        for _ in 0..<5 { straddleCheck = straddleListener.add(quiet) }
        let straddleLoud = straddleCheck?.loud == true
        for _ in 0..<5 { _ = straddleListener.add(silent) }
        var decayedCheck: Agent.TalkOverListener.Check?
        for _ in 0..<5 { decayedCheck = straddleListener.add(quiet) }
        let decayedQuiet = decayedCheck?.loud == false
        let listenerRules = quietNeedsTwo && resetWorks && loudStopsFirst && straddleLoud && decayedQuiet
        print("her own words ignored, other words count: \(ownWords), listener rules: \(listenerRules)")
        let logFile = Config.home.appendingPathComponent("friday.log")
        let cuts = { ((try? String(contentsOf: logFile, encoding: .utf8)) ?? "").components(separatedBy: "you talked over Friday").count }
        let cutsBefore = cuts()
        guard let stop = synthesize("Stop. What is two plus two?"), await connect() else { return false }
        do { _ = try await Parakeet.shared.prepare() } catch {
            print("Parakeet did not load: \(error.localizedDescription)")
            return false
        }
        agent.say("Tell me a long story about the fjords of Norway, at least twelve sentences, without stopping.")
        guard await wait(30, for: { if case .firstSound = $0 { return true } else { return false } }) != nil else {
            print("no reply started")
            return false
        }
        await feed(stop + Data(count: 64000))
        var answered = false
        for _ in 0..<4 {
            guard let next = await exchange(40) else { break }
            if next.assistant.lowercased().contains("four") || next.assistant.contains("4") {
                answered = true
                break
            }
        }
        let cut = cuts() > cutsBefore
        print("talked over: \(cut), answered two plus two: \(answered)")
        agent.end()
        return ownWords && listenerRules && cut && answered
    }

    private func openTalk() async -> Bool {
        guard let first = synthesize("What is the capital of Norway?"),
              let second = synthesize("What is two plus two?"),
              let third = synthesize("And what is the capital of Sweden?") else { return false }
        let pause = Data(count: 64000)
        var reason = ""
        let previous = agent.observer
        agent.observer = { notice in
            if case .ended(let why) = notice { reason = why }
            previous(notice)
        }

        guard await connect() else { return false }
        await feed(first + pause)
        guard let one = await exchange(30) else {
            print("no answer in the open conversation")
            return false
        }

        agent.talkKeyDown()
        await feed(second)
        agent.talkKeyUp()
        await feed(pause)
        guard let two = await exchange(30) else {
            print("no answer to speech while holding the key")
            return false
        }

        await feed(third + pause)
        let three = await exchange(30)
        print("after that hold, with the key up: \(three.map { "heard \"\($0.user)\"" } ?? "nothing heard")")

        agent.talkKeyDown()
        agent.talkKeyUp()
        print("after tap: \(agent.isActive ? "still open" : "closed (\(reason))")")
        return one.user.lowercased().contains("norway") && !two.assistant.isEmpty
            && three?.user.lowercased().contains("sweden") == true
            && !agent.isActive && reason == "you closed it"
    }

    private func wake() async -> Bool {
        guard let call = synthesize("Hey Friday, what time is it?"),
              let other = synthesize("We are going to the store on Friday after work."),
              let custom = synthesize("Hello computer, open my mail.") else { return false }
        print("engine: \(Config.speechEngine.label)")
        if Config.speechEngine == .parakeet {
            do { _ = try await Parakeet.shared.prepare() } catch { print("parakeet: \(error)"); return false }
        }
        let gateOK = WakeWord.gateSelftest()
        let woke = await wakes(on: call, phrase: Config.defaultWakePhrase)
        let stray = await wakes(on: other, phrase: Config.defaultWakePhrase)
        let changed = await wakes(on: custom, phrase: "Hello Computer")
        print("\"\(Config.defaultWakePhrase)\" heard: \(woke), triggered by \"on Friday\": \(stray), custom phrase heard: \(changed), gate: \(gateOK)")
        return gateOK && woke && !stray && changed
    }

    private func dictation() async -> Bool {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("friday-dictation-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let spoken = folder.appendingPathComponent("d.aiff").path, file = folder.appendingPathComponent("d.wav")
        _ = Computer.shared.shell("say -o '\(spoken)' 'Please move the meeting to Thursday afternoon.' && afconvert -f WAVE -d LEI16@16000 -c 1 '\(spoken)' '\(file.path)'")
        do {
            let started = Date()
            let text = try await WriterOverlay.transcribe(file)
            print("\(Config.speechEngine.label) heard in \(Int(Date().timeIntervalSince(started) * 1000)) ms: \(text)")
            return text.lowercased().contains("thursday")
        } catch {
            print("dictation failed: \(error)")
            return false
        }
    }

    private func wakes(on pcm: Data, phrase: String) async -> Bool {
        let wake = WakeWord()
        let (events, sink) = AsyncStream<Bool>.makeStream()
        wake.onWake = { sink.yield(true) }
        wake.start(phrase: phrase)
        let feeding = Task {
            await feed(pcm + Data(count: 96000), to: wake.feed)
            sink.yield(false)
        }
        defer {
            feeding.cancel()
            wake.stop()
        }
        for await heard in events { return heard }
        return false
    }

    private func idle() async -> Bool {
        agent.idleTimeout = 6
        guard await connect() else { return false }
        agent.say("Say hi in three words.")
        guard await exchange(40) != nil else { return false }
        let quiet = Date()
        guard case .ended(let reason)? = await wait(30, for: { if case .ended = $0 { return true } else { return false } }) else {
            print("still open 30 s after the last exchange")
            return false
        }
        let seconds = Date().timeIntervalSince(quiet)
        print("ended \(Int(seconds)) s after the last exchange: \(reason)")
        return reason.hasPrefix("nobody") && seconds >= 5
    }

    private func noise() async -> Bool {
        let lines = [
            "And the forecast for tomorrow shows heavy rain spreading across the west coast, with strong winds by the evening.",
            "Shares in the airline fell four percent today after the company warned about rising fuel costs.",
            "Back to you in the studio, Jennifer. Thanks Mark, and now let us look at the sports headlines.",
            "The home team scored twice in the second half to take the lead in the league.",
            "Coming up after the break, a recipe for the perfect autumn soup.",
        ]
        var reason = ""
        let previous = agent.observer
        agent.observer = { notice in
            if case .ended(let why) = notice { reason = why }
            previous(notice)
        }
        guard await connect() else { return false }
        for line in lines where agent.isActive {
            guard let speech = synthesize(line) else { return false }
            await feed(speech + Data(count: 64000))
            _ = await wait(20) {
                switch $0 {
                case .exchange, .ended: return true
                default: return false
                }
            }
        }
        print("after the broadcast: \(agent.isActive ? "still open" : "closed (\(reason))"), frames sent: \(agent.framesSent)")
        return !agent.isActive && reason == "only background noise"
    }

    private func voice() async -> Bool {
        guard let pcm = synthesize("Hey Friday, what is two plus two?") else { return false }
        print("speech: \(pcm.count) bytes of 16 kHz audio")
        guard await connect() else { return false }
        let speaking = Task {
            await feed(pcm)
            while !Task.isCancelled {
                agent.sendAudio(Data(count: 3200))
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        defer { speaking.cancel() }
        guard let reply = await exchange(40) else { return false }
        print("audio bytes: \(agent.audioBytesReceived)")
        return reply.user.lowercased().contains("friday") && agent.audioBytesReceived > 0 && !reply.assistant.isEmpty
    }

    private func drawAloud(_ request: String) async -> Bool {
        InkOverlay.shared.invisible = true
        guard await connect() else { return false }
        let asked = Date()
        agent.say(request)
        var turns: [String] = []
        let deadline = Date().addingTimeInterval(75)
        while Date() < deadline, turns.isEmpty || agent.visualNarration.active {
            guard let exchange = await exchange(deadline.timeIntervalSinceNow) else { break }
            let text = exchange.assistant.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { turns.append(text) }
            print(String(format: "turn ended %.1f s after asking", Date().timeIntervalSince(asked)))
        }
        let sentences = turns.joined(separator: " ").lowercased().split { ".!?".contains($0) }.map { $0.filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty }
        let repeated = sentences.count - Set(sentences).count
        let lines = Lessons.shared.heard
        print("drawing lines: \(lines)\nshe said in \(turns.count) turn(s): \(turns)\nrepeated sentences: \(repeated)")
        return !lines.isEmpty && turns.count == 1 && repeated == 0
    }

    private func lassoLive(saveMarked: String? = nil) async -> Bool {
        guard let display = Screen.displays().first else {
            print("lasso-live: no display")
            return false
        }
        let cards: [(label: String, rect: CGRect, color: NSColor)] = [
            ("MANGO 41", CGRect(x: 120, y: 120, width: 480, height: 220), NSColor(srgbRed: 0.96, green: 0.94, blue: 0.88, alpha: 1)),
            ("COPPER 82", CGRect(x: 1320, y: 120, width: 480, height: 220), NSColor(srgbRed: 0.90, green: 0.94, blue: 0.98, alpha: 1)),
            ("FALCON 19", CGRect(x: 120, y: 720, width: 480, height: 220), NSColor(srgbRed: 0.90, green: 0.97, blue: 0.92, alpha: 1)),
            ("QUARTZ 73", CGRect(x: 1320, y: 720, width: 480, height: 220), NSColor(srgbRed: 0.96, green: 0.91, blue: 0.96, alpha: 1)),
        ]
        let fixture = NSImage(size: NSSize(width: 1920, height: 1080), flipped: true) { rect in
            NSColor.white.setFill()
            rect.fill()
            for card in cards {
                card.color.setFill()
                let path = NSBezierPath(roundedRect: card.rect, xRadius: 20, yRadius: 20)
                path.fill()
                NSColor(white: 0.2, alpha: 0.35).setStroke()
                path.lineWidth = 3
                path.stroke()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.boldSystemFont(ofSize: 54),
                    .foregroundColor: NSColor.black,
                ]
                NSAttributedString(string: card.label, attributes: attrs).draw(at: NSPoint(x: card.rect.minX + 60, y: card.rect.minY + 76))
            }
            return true
        }
        guard let tiff = fixture.tiffRepresentation,
              let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.85]),
              let question = synthesize("What word and number did I draw under? Reply with only that word and number.", voice: "Daniel") else {
            print("lasso-live: failed to build fixture or speech")
            return false
        }
        let shotURL = FileManager.default.temporaryDirectory.appendingPathComponent("friday-lasso-live-\(getpid()).jpg")
        try? jpeg.write(to: shotURL)
        defer {
            try? FileManager.default.removeItem(at: shotURL)
            unsetenv("FRIDAY_SCREEN")
            Lasso.shared.invisible = false
            Lasso.shared.clear()
        }
        setenv("FRIDAY_SCREEN", shotURL.path, 1)
        Lasso.shared.invisible = true

        let frame = display.frame
        let underline = (0...24).map { step -> CGPoint in
            let t = Double(step) / 24.0
            let x = frame.minX + (150.0 + t * 420.0) / 1920.0 * frame.width
            let y = frame.minY + (905.0 + sin(t * .pi) * 14.0) / 1080.0 * frame.height
            return CGPoint(x: x, y: y)
        }
        if let saveMarked, let marked = Lasso.mark(jpeg, path: underline, frame: frame, quality: 0.8) {
            try? marked.write(to: URL(fileURLWithPath: saveMarked))
        }
        agent.talkKeyDown()
        while agent.isActive, agent.session?.isReady != true { await feed(Data(count: 3200)) }
        await feed(question + Data(count: 16000))
        Lasso.shared.open(at: underline[0])
        underline.dropFirst().forEach(Lasso.shared.add)
        agent.talkKeyUp(held: true)
        guard let reply = await exchange(30) else {
            print("lasso-live: no reply after drawn stroke (push-to-talk)")
            return false
        }
        let lower = reply.assistant.lowercased()
        let right = lower.contains("falcon") && lower.contains("19")
        let wrong = lower.contains("mango") || lower.contains("copper") || lower.contains("quartz")
        print("lasso-live (ptt): reply=\"\(reply.assistant)\" right=\(right) wrong=\(wrong)")
        agent.end()
        return right && !wrong
    }

    private func storeListing(_ id: String, _ repo: String?) -> Bool {
        let root = URL(fileURLWithPath: ((repo ?? "~/projects/friday-extensions") as NSString).expandingTildeInPath)
        guard let manifest = (try? Data(contentsOf: root.appendingPathComponent("extensions/\(id)/extension.json"))).flatMap({ decodeJSON($0) }),
              let version = manifest["version"] as? String,
              let dylib = try? Data(contentsOf: root.appendingPathComponent("build/\(id)-\(version).dylib")) else {
            print("\(id): pass the friday-extensions checkout and build it first with bun scripts/check.ts")
            return false
        }
        var entry = manifest
        entry["url"] = root.appendingPathComponent("build/\(id)-\(version).dylib").absoluteString
        entry["sha256"] = SHA256.hash(data: dylib).map { String(format: "%02x", $0) }.joined()
        let index = Config.home.appendingPathComponent("\(id)-index.json")
        guard (try? encodeJSON(["extensions": [entry]]).write(to: index)) != nil else { return false }
        UserDefaults.standard.set(index.absoluteString, forKey: "pluginIndexURL")
        return true
    }

    private func installFromCheckout(_ id: String, _ repo: String?) async -> Bool {
        guard storeListing(id, repo) else { return false }
        let plugins = Plugins.shared
        plugins.start(deliver: { _ in })
        await plugins.refreshStore()
        guard let listing = plugins.store.first else { print("\(id): \(plugins.storeProblem ?? "empty store")"); return false }
        await plugins.install(listing)
        if let problem = plugins.problems[id] { print("\(id): \(problem)") }
        return plugins.problems[id] == nil
    }

    private func extensionCall(_ arguments: [String]) async -> Bool {
        guard arguments.count >= 3, let input = decodeJSON(Data(arguments[2].utf8)) else {
            print("extension-call <id> <tool> <json arguments> [friday-extensions checkout]")
            return false
        }
        let id = arguments[0]
        defer {
            UserDefaults.standard.removeObject(forKey: "pluginIndexURL")
            Plugins.shared.uninstall(id)
        }
        guard await installFromCheckout(id, arguments.dropFirst(3).first) else { return false }
        let result = Tools.finished(await Plugins.shared.run(arguments[1], input) ?? ["error": "\(id) has no tool \(arguments[1])."])
        print("result: \(String(data: encodeJSON(result), encoding: .utf8) ?? "")")
        let passed = result["status"] as? String == "ok"
        if passed { try? await Task.sleep(for: .seconds(12)) }
        return passed
    }

    private func localModels(_ repo: String?) async -> Bool {
        defer {
            UserDefaults.standard.removeObject(forKey: "pluginIndexURL")
            Plugins.shared.uninstall("local-models")
        }
        guard await installFromCheckout("local-models", repo) else { return false }
        let ready = await withTaskGroup(of: Bool.self) { group in
            group.addTask { @MainActor in
                for await endpoint in Provider.shared.$endpoint.values where endpoint != nil { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(3600))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        guard ready else {
            print("local-models: no local endpoint within an hour; see ~/.friday-local/server.log")
            return false
        }
        let body: JSON = ["contents": [["role": "user", "parts": [["text": "Reply with one word: ready"]]]]]
        do {
            let reply = try await Vertex.generate(model: Config.memoryModel, body: body)
            let parts = (((reply["candidates"] as? [JSON])?.first?["content"] as? JSON)?["parts"] as? [JSON]) ?? []
            let text = parts.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            print("local endpoint \(Provider.shared.endpoint?.url.absoluteString ?? ""), reply: \(text)")
            return !text.isEmpty
        } catch {
            print("local-models: \((error as? FridayError)?.message ?? error.localizedDescription)")
            return false
        }
    }

    private func cloudHandoff(_ repo: String?) async -> Bool {
        defer {
            UserDefaults.standard.removeObject(forKey: "pluginIndexURL")
            Plugins.shared.uninstall("cloud-handoff")
        }
        guard await installFromCheckout("cloud-handoff", repo) else { return false }
        let subagents = Subagents.shared
        subagents.showsHeads = false
        subagents.summarizer = { _ in "Selftest summary" }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("friday-cloud-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data("hello".utf8).write(to: folder.appendingPathComponent("a.txt"))
        defer { try? FileManager.default.removeItem(at: folder) }
        let started = await Tools.run("cloud_handoff_start", ["goal": "Selftest: add b.txt", "folder": folder.path])
        print("started: \(String(data: encodeJSON(started), encoding: .utf8) ?? "")")
        let deadline = Date().addingTimeInterval(60)
        var job = subagents.jobs.last { $0.runner == "cloud-handoff" }
        while let current = job, current.stage == .working, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(200))
            job = subagents.jobs.first { $0.id == current.id }
        }
        defer { if let job { subagents.dismiss(job.id) } }
        let returned = FileManager.default.fileExists(atPath: folder.appendingPathComponent("b.txt").path)
        print("job: \(job?.stage.rawValue ?? "none"), thread \(job?.threadID ?? ""), summary \(job?.summary ?? ""), changed file came back: \(returned)")
        return started["status"] as? String == "ok" && job?.stage == .result && job?.threadID == "selftest-session" && returned
    }

    private func memoryWrite() async -> Bool {
        guard await connect() else { return false }
        agent.say("Please remember that my favourite code editor is Zed and that I live in Bergen.")
        guard await exchange(60) != nil else { return false }
        agent.end()
        await agent.settle()
        let stored = Memory.shared.recent(limit: 20)
        stored.forEach { print("stored: [\($0.kind)] \($0.text)") }
        print("core:\n\(Memory.shared.core)")
        return stored.contains { $0.text.contains("Zed") }
    }

    private func memoryRead() async -> Bool {
        guard await connect() else { return false }
        agent.say("What is my favourite code editor? Answer in one short sentence.")
        guard let reply = await exchange(60) else { return false }
        return reply.assistant.lowercased().contains("zed")
    }

    private func soak(seconds: Double) async -> Bool {
        let started = Date()
        guard await connect() else { return false }
        agent.say("The code word for this conversation is pineapple forty-two. Just say okay.")
        guard await exchange(40) != nil else { return false }
        try? await Task.sleep(nanoseconds: 30_000_000_000)
        print("dropping the connection at \(Int(Date().timeIntervalSince(started))) s")
        agent.session?.dropConnection()
        let back = await wait(30) { if case .ready = $0 { return true } else { return false } }
        guard case .ready(let resumed)? = back else {
            print("did not reconnect")
            return false
        }
        print("reconnected, resumed with handle: \(resumed)")
        let remaining = seconds - Date().timeIntervalSince(started)
        if remaining > 0 { try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
        agent.say("What was the code word I gave you at the start of this conversation?")
        guard let reply = await exchange(40) else { return false }
        let elapsed = Date().timeIntervalSince(started)
        print("elapsed: \(Int(elapsed)) s, frames sent: \(agent.framesSent), reconnects: \(agent.session?.reconnects ?? -1)")
        return resumed && elapsed >= seconds && agent.framesSent >= 1 && reply.assistant.lowercased().contains("pineapple")
    }
}
