import AppKit
import AVFoundation
import Combine
import FridayUI

@MainActor
final class Onboarding {
    static let shared = Onboarding(file: Config.home.appendingPathComponent("onboarding.json"))

    private struct Progress: Codable {
        var memorySeeded = false
        var completedAt: Date?
        var step: String?
    }

    private static let gestureForStep: [FridayTutorialStep: String] = [
        .drawDemo: "draw", .drawHologram: "draw", .drawToAsk: "circle", .fridayDrive: "drive",
        .emailDraft: "tap", .dictation: "dictate", .editText: "twice",
    ]

    private let file: URL
    private let presents: Bool
    private var progress: Progress
    private var permissionWatch: AnyCancellable?
    private var stageWatch: AnyCancellable?
    private var seeding: Task<Void, Never>?
    private var previewPlayer: AVAudioPlayer?
    private var modelWait: Timer?
    private var discovery: (channel: String, detail: String?)?
    private var installTask: Task<Void, Never>?
    private var installing: Set<String> = []

    init(file: URL, presents: Bool = true) {
        self.file = file
        self.presents = presents
        progress = (try? JSONDecoder().decode(Progress.self, from: Data(contentsOf: file))) ?? Progress()
    }

    var isNeeded: Bool { progress.completedAt == nil }
    /// Where an unfinished onboarding left off, so a restart (Screen Recording's Quit & Reopen) continues there.
    var resumeStep: FridayJumpStep? { progress.step.flatMap(FridayJumpStep.init(rawValue:)) }

    func note(_ stage: FridayOnboardingStage) {
        guard isNeeded, stage != .completed else { return }
        let step = FridayJumpStep(stage).rawValue
        guard step != progress.step else { return }
        progress.step = step
        save()
    }
    /// Before sign-in nothing may make macOS ask for a permission; the permission step after it asks for each one.
    var beforePermissions: Bool {
        guard isNeeded, case .preSignIn = FridayOnboardingCoordinator.shared.state.stage else { return false }
        return true
    }
    var practicing: Bool {
        let stage = FridayOnboardingCoordinator.shared.state.stage
        guard isNeeded, case .tutorial(let step) = stage else { return false }
        return [.emailDraft, .dictation, .editText].contains(step)
    }

    func allows(_ actions: [TalkKey.Action]) -> Bool {
        guard isNeeded else { return true }
        return practicing || FridayOnboardingCoordinator.shared.state.activeVoiceTutorialStep != nil
    }

    func optionKey(_ event: NSEvent) {
        guard isNeeded else { return }
        let flags = event.modifierFlags
        let state = FridayOnboardingCoordinator.shared.state
        state.isControlPressed = flags.contains(.control)
        state.isOptionPressed = flags.contains(.option)
        state.isCommandPressed = flags.contains(.command)
        state.isShiftPressed = flags.contains(.shift)
    }

    func noteGesture(_ id: String) {
        let tour = FridayOnboardingCoordinator.shared.state
        guard case .tutorial(let step) = tour.stage, Self.gestureForStep[step] == id else { return }
        tour.completedTutorialSteps.insert(step)
    }

    func start(
        state: AppState,
        signIn: @escaping (Set<GoogleAccounts.Service>) -> Void,
        isSignedIn: @escaping () -> Bool,
        endConversation: @escaping () -> Void,
        startVoice: @escaping (String?) -> Void = { _ in },
        speakPrompt: @escaping (String) -> Void = { _ in }
    ) {
        if !progress.memorySeeded { seedIdentity() }
        bindPermissions()
        let coordinator = FridayOnboardingCoordinator.shared
        coordinator.state.isSignedIn = isSignedIn()
        coordinator.state.onPreviewVoice = { [weak self] voice in
            self?.previewVoice(voice)
        }
        coordinator.state.onStartLiveVoice = startVoice
        coordinator.state.onStopLiveVoice = endConversation
        coordinator.state.onInterviewSpeak = { answer in
            speakPrompt("[App] The user typed this answer instead of speaking, carry on with the interview: \(answer)")
        }
        coordinator.state.canTalk = { Provider.shared.canTalk }
        coordinator.state.canDrive = { !Plugins.shared.narrated.isEmpty }
        coordinator.state.onModelPath = { [weak self] path in
            Log.write("onboarding: chose \(path)")
            switch path {
            case .signIn:
                let services: [GoogleAccounts.Service: Bool] = [.calendar: coordinator.state.connectCalendar, .mail: coordinator.state.connectMail]
                if !isSignedIn() { signIn(Set(services.filter(\.value).keys)) }
            case .signInEmail: if !isSignedIn() { Account.shared.signInWithEmail() }
            case .local: DashboardWindow.shared.show(page: .store)
            case .ownKey: DashboardWindow.shared.show(page: .account)
            }
            self?.modelWait?.invalidate()
            self?.modelWait = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
                Task { @MainActor in
                    guard coordinator.state.waitingForModel != nil else { return timer.invalidate() }
                    let path = coordinator.state.waitingForModel
                    if path == .signIn || path == .signInEmail, !Account.shared.signingIn, let error = Account.shared.signInError {
                        coordinator.state.signInError = error
                        if path == .signIn {
                            timer.invalidate()
                            coordinator.state.waitingForModel = nil
                            return
                        }
                    }
                    guard isSignedIn() || Provider.shared.canTalk else { return }
                    timer.invalidate()
                    coordinator.state.completeLocalSignIn()
                }
            }
        }
        coordinator.state.onDockChosen = { inDock in
            Config.showInDock = inDock
            NSApp.setActivationPolicy(FridayAgents.dockPolicy(chatOpen: FridayAgents.runningApp != nil))
        }
        coordinator.state.onInterviewFinished = { pairs in
            Self.saveInterviewToMemory(pairs)
        }
        coordinator.state.onSkillsChosen = { ids in
            Skills.shared.setEnabled(ids)
        }
        coordinator.state.installsDone = Self.installedNow
        coordinator.state.onPermissionSteps = { [weak self] in self?.permissionSteps() ?? FridayPermissionStepKind.friday }
        coordinator.state.onRequestPermission = { step in
            if let kind = Permissions.Kind(rawValue: step.id) {
                Permissions.shared.keepPolling = true
                Permissions.shared.request(kind)
                return
            }
            Task { @MainActor in
                await Permissions.requestDeclared(step.id)
                coordinator.state.permissionAnswered(step)
            }
        }
        coordinator.state.onPermissionsDone = { Plugins.shared.release() }
        coordinator.state.onInstallBackground = { [weak self] items in
            self?.startBackgroundInstall(items)
        }
        coordinator.state.onDiscoveryPicked = { [weak self] channel, detail in
            self?.discovery = (channel, detail)
            self?.sendDiscovery()
        }
        coordinator.onComplete = { [weak self] in
            self?.sendDiscovery()
            self?.markCompleted()
        }
        coordinator.state.onSkipOnboarding = { [weak self] in
            coordinator.onComplete?()
            coordinator.close()
            guard !isSignedIn(), !Provider.shared.canTalk else { return }
            self?.offerModel(signIn: signIn)
        }
        stageWatch = coordinator.state.$stage.dropFirst().sink { [weak self] stage in self?.note(stage) }
        let args = CommandLine.arguments
        let forced = args.contains("--friday-onboarding")
        if forced && !isNeeded { reset() }
        guard isNeeded else { return }
        Account.shared.checkAccess()
        if presents {
            let stepArg = args.firstIndex(of: "--friday-step").flatMap { idx in
                idx + 1 < args.count ? FridayJumpStep(rawValue: args[idx + 1]) : nil
            }
            let resume = stepArg ?? (forced ? nil : resumeStep)
            if let resume { Log.write("onboarding: resuming at \(resume.rawValue)") }
            coordinator.show(initialStep: resume, clean: forced && args.contains("--friday-clean"), jumper: forced)
            syncPermissionsFromSystem()
        }
    }

    private func offerModel(signIn: @escaping (Set<GoogleAccounts.Service>) -> Void) {
        Task {
            let answer = await AgentBridge.shared.askQuestion(questions: [PromptQuestion(
                id: "model", header: "Friday is asleep",
                question: "I can't speak, think or do anything until I have a model. Sign in, or run local models on this Mac?",
                options: [
                    PromptOption(label: "Sign in", description: "Friday Cloud, in your browser."),
                    PromptOption(label: "Local models", description: "Private, on this Mac, after a download."),
                    PromptOption(label: "Later", description: "Both are in the dashboard, with permissions under Privacy & Permissions."),
                ]
            )])
            let picked = ((answer["answers"] as? JSON)?["model"] as? JSON)?["selected"] as? [String]
            if picked == ["Sign in"] { signIn([.calendar]) }
            if picked == ["Local models"] { DashboardWindow.shared.show(page: .store) }
        }
    }

    private static var installedNow: Set<FridayOnboardingInstall> {
        Set(FridayOnboardingInstall.allCases.filter { item in
            item == .fridayChat
                ? FridayAgents.installed && FridayAgents.omoInstalled
                : Plugins.shared.installed.contains { $0.listing.id == item.rawValue }
        })
    }

    private static func install(_ item: FridayOnboardingInstall) async -> Bool {
        guard item == .fridayChat, FridayAgents.installed else { return await Plugins.shared.install(id: item.rawValue) }
        return await OmoInstaller.shared.install()
    }

    private func startBackgroundInstall(_ items: Set<FridayOnboardingInstall>) {
        guard installTask == nil else { return }
        installing.formUnion(items.map(\.rawValue))
        let state = FridayOnboardingCoordinator.shared.state
        state.installsRunning = true
        state.installStatus = "Installing in the background…"
        installTask = Task { @MainActor [weak self] in
            defer {
                self?.installTask = nil
                state.installsRunning = false
            }
            var failed: [String] = []
            for item in FridayOnboardingInstall.allCases where items.contains(item) {
                if !(await Self.install(item)) { failed.append(item.title) }
                state.installsDone = Self.installedNow
            }
            if failed.isEmpty {
                state.installStatus = ""
                Log.write("onboarding: background install finished: \(items.map(\.rawValue).sorted())")
            } else {
                state.installStatus = "Could not finish installing \(failed.joined(separator: " and ")). You can install from Extensions later."
                Log.write("onboarding: background install incomplete: \(failed.joined(separator: ", "))")
            }
        }
    }

    private func sendDiscovery() {
        guard let discovery, Account.shared.isSignedIn else { return }
        Task { await Account.shared.reportDiscovery(channel: discovery.channel, detail: discovery.detail) }
    }

    func replay() {
        reset()
        let coordinator = FridayOnboardingCoordinator.shared
        coordinator.state.replayFromBeginning()
        if presents {
            coordinator.show(initialStep: .whatIsFriday, clean: false, jumper: false)
        }
    }

    static func saveInterviewToMemory(_ pairs: [(question: String, answer: String)], memory: Memory = .shared) {
        for (idx, pair) in pairs.enumerated() {
            let answer = pair.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty else { continue }
            memory.add(
                kind: "fact",
                text: "Onboarding question: \(pair.question)\nAnswer: \(answer)",
                title: "Onboarding interview \(idx + 1)"
            )
        }
    }

    func markCompleted() {
        stopVoicePreview()
        progress.completedAt = Date()
        progress.step = nil
        save()
        Permissions.shared.keepPolling = false
        Plugins.shared.release()
        Self.rememberLanguage()
    }

    /// Friday's own three, then what installed extensions and the ones onboarding installs name in their listing; Automation only for apps running now, since macOS cannot ask for one that is not.
    private func permissionSteps() -> [FridayPermissionStepKind] {
        let plugins = Plugins.shared
        let listings = plugins.installed.map(\.listing) + plugins.store.filter { installing.contains($0.id) }
        var steps = FridayPermissionStepKind.friday
        for listing in listings {
            for id in listing.permissions ?? [] where !steps.contains(where: { $0.id == id }) {
                let app = Permissions.automationTarget(id).flatMap { bundle in
                    NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundle }?.localizedName
                }
                if let step = FridayPermissionStepKind.declared(id, by: listing.name, app: app) { steps.append(step) }
            }
        }
        return steps
    }

    static func rememberLanguage() {
        guard let name = Config.languageName(for: Config.spokenLanguage) else { return }
        let memory = Memory.shared
        memory.core = memory.core.split(separator: "\n").filter { !$0.hasPrefix("- Language:") }.joined(separator: "\n")
        memory.add(kind: "core", text: "Language: the user speaks \(name). Always reply in \(name) and never switch languages unless they ask.")
    }

    func previewVoice(_ voice: FridayVoiceOption) {
        guard !FridayOnboardingCoordinator.shared.state.cleanCaptureMode else { return }
        stopVoicePreview()
        guard let url = voice.previewURL else {
            Log.write("voice preview: no sample for \(voice.id)")
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = 0.85
            player.prepareToPlay()
            player.play()
            previewPlayer = player
        } catch {
            Log.write("voice preview: playback failed: \(error.localizedDescription)")
        }
    }

    static func previewSelftest() -> Bool {
        var ok = true
        for voice in FridayOnboardingCatalog.voices {
            shared.previewVoice(voice)
            let seconds = shared.previewPlayer?.duration ?? 0
            let playing = shared.previewPlayer?.isPlaying == true
            print("voice preview: \(voice.id) \(String(format: "%.1f", seconds)) s, playing \(playing)")
            ok = ok && seconds > 1 && playing
        }
        shared.stopVoicePreview()
        return ok
    }

    func stopVoicePreview() {
        previewPlayer?.stop()
        previewPlayer = nil
    }

    private func reset() {
        progress.completedAt = nil
        progress.step = nil
        save()
    }

    private func bindPermissions() {
        permissionWatch?.cancel()
        syncPermissionsFromSystem()
        permissionWatch = Permissions.shared.$states
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncPermissionsFromSystem()
            }
    }

    func syncPermissionsFromSystem() {
        let p = Permissions.shared
        var granted: Set<FridayPermissionStepKind> = []
        if p[.microphone] == .granted { granted.insert(.microphone) }
        if p[.screen] == .granted { granted.insert(.screenRecording) }
        if p[.accessibility] == .granted { granted.insert(.accessibility) }
        let state = FridayOnboardingCoordinator.shared.state
        for step in state.permissionSteps where !step.isFriday && Permissions.declaredGranted(step.id) { granted.insert(step) }
        state.syncGrantedPermissions(granted)
        state.screenRecordingNeedsReopen = (p[.screen] == .restart)
    }

    private func seedIdentity() {
        guard seeding == nil else { return }
        seeding = Task { [weak self] in
            await Task.detached(priority: .utility) { Self.seedMemory() }.value
            guard let self else { return }
            self.seeding = nil
            self.progress.memorySeeded = true
            self.save()
        }
    }

    private func save() {
        do { try JSONEncoder().encode(progress).write(to: file, options: .atomic) }
        catch { Log.write("onboarding: save failed: \(error.localizedDescription)") }
    }

    private nonisolated static func seedMemory() {
        func git(_ key: String) -> String {
            let command = Process()
            let output = Pipe()
            command.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            command.arguments = ["config", "--global", "--get", key]
            command.standardOutput = output
            command.standardError = FileHandle.nullDevice
            guard (try? command.run()) != nil else { return "" }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let ghDir = ProcessInfo.processInfo.environment["GH_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/gh")
        let gh = (try? String(contentsOf: ghDir.appendingPathComponent("hosts.yml"), encoding: .utf8)) ?? ""
        let ghUser = gh.split(separator: "\n").first { $0.hasPrefix("    user: ") }
            .map { String($0.dropFirst(10)).trimmingCharacters(in: .whitespaces) } ?? ""
        let signals = [("Mac account name", NSFullUserName()), ("Git name", git("user.name")),
                       ("Git email", git("user.email")), ("GitHub user", ghUser)]
        let core = Memory.shared.core
        let lines = signals.filter { !$0.1.isEmpty }.map { "- \($0.0): \(String($0.1.prefix(200)))" }.filter { !core.contains($0) }
        guard !lines.isEmpty else { return }
        Memory.shared.core = (core.isEmpty ? "" : core.trimmingCharacters(in: .whitespacesAndNewlines) + "\n") + lines.joined(separator: "\n")
    }

    static func selftest() -> Bool {
        let file = Config.home.appendingPathComponent("onboarding-selftest-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let onboarding = Onboarding(file: file, presents: false)
        guard onboarding.isNeeded else { return false }
        onboarding.markCompleted()
        guard !onboarding.isNeeded else { return false }
        let reloaded = Onboarding(file: file, presents: false)
        guard !reloaded.isNeeded else { return false }
        reloaded.replay()
        guard reloaded.isNeeded, reloaded.resumeStep == nil else { return false }
        reloaded.note(.notchPermissions)
        guard Onboarding(file: file, presents: false).resumeStep == .notchPermissions else { return false }
        reloaded.markCompleted()
        guard Onboarding(file: file, presents: false).resumeStep == nil else { return false }
        let languageLines = Memory.shared.core.split(separator: "\n").filter { $0.hasPrefix("- Language:") }
        guard languageLines.count == 1, languageLines[0].contains("Always reply in") else {
            print("onboarding: language memory lines \(languageLines)")
            return false
        }
        return true
    }
}
