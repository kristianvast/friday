import AppKit
import AVFoundation
import Combine
import SwiftUI

@MainActor
public final class FridayOnboardingState: ObservableObject {
    @Published public var stage: FridayOnboardingStage = .preSignIn(.whatIsFriday)

    @Published public var addedToDock = false
    @Published public var pickedDiscoveryChannel: FridayDiscoveryChannel?
    @Published public var otherDiscoveryDetail = ""
    @Published public var pickedAppLanguageCode = UserDefaults.standard.string(forKey: "appLanguage") ?? "en"
    @Published public var pickedVoiceLanguageCode = UserDefaults.standard.string(forKey: "voiceLanguage") ?? "auto"
    @Published public var voiceLanguageSearch = ""
    @Published public var pickedCursorColor = EyeColor.current
    @Published public var hatchCompleted = false
    @Published public var isHatchFlying = false
    @Published public var voicePickerVariant: FridayVoicePickerVariant = .slider
    @Published public var pickedVoiceID = UserDefaults.standard.string(forKey: "voice") ?? "Aoede"
    @Published public var selectedSkillIDs: Set<String> = Set(FridayOnboardingCatalog.skills.filter(\.preselected).map(\.id))
    @Published public var installsDone: Set<FridayOnboardingInstall> = []
    @Published public var installsSkipped: Set<FridayOnboardingInstall> = []
    @Published public var installsRunning = false
    @Published public var installStatus = ""
    @Published public var isSignedIn = false
    @Published public var signedInFirstName = NSFullUserName().split(separator: " ").first.map(String.init) ?? "friend"
    @Published public var signInError: String?
    @Published public var waitingForModel: FridayModelPath?
    @Published public var connectCalendar = true
    @Published public var connectMail = false

    @Published public var notchCardPhase: FridayNotchCardPhase = .permissionIntro
    @Published public var permissionSteps = FridayPermissionStepKind.friday
    @Published public var activePermissionStep: FridayPermissionStepKind = .microphone
    @Published public var grantedPermissions: Set<FridayPermissionStepKind> = []
    @Published public var screenRecordingNeedsReopen = false
    @Published public var showPermissionGuide = false
    @Published public var guideDragCompleted = false

    @Published public var tourMusicMuted = false
    @Published public var completedTutorialSteps: Set<FridayTutorialStep> = []
    @Published public var furthestTutorialStepIndex = 0
    @Published public var showSkipWinBack = false
    @Published public var skippedTour = false
    @Published public var outOfTurnNotice: String?

    @Published public var isControlPressed = false
    @Published public var isOptionPressed = false
    @Published public var isCommandPressed = false
    @Published public var isShiftPressed = false

    @Published public var micLevel: Float = 0
    @Published public var micLevelsHistory: [Float] = Array(repeating: 0.08, count: 18)
    @Published public var micConfirmed = false
    private var micSpeechRun = 0
    @Published public var selectedMicName = "MacBook Pro Microphone"
    @Published public var availableMicNames = ["MacBook Pro Microphone", "System Default"]

    @Published public var speakerVolumePercent: Int = 0
    @Published public var speakerConfirmed = false

    @Published public var voiceHelloState: String = "waiting"
    @Published public var voiceHelloUseTyping = false
    @Published public var voiceHelloReply = ""

    @Published public var interviewTranscript: [FridayInterviewLine] = []
    @Published public var interviewInput = ""
    @Published public var interviewUseTyping = true
    @Published public var interviewDone = false
    private var interviewSaved = false
    private var liveInterviewLines: [Bool: UUID] = [:]

    @Published public var emailDraftText = ""

    @Published public var dictationText = ""
    @Published public var editText = FridayOnboardingState.editTextSample
    public static let editTextSample = "hey can u send me the goat pics"

    @Published public var finaleDrawingShown = false

    @Published public var cleanCaptureMode = false
    @Published public var showStepJumper = true

    public var onPlaySound: ((String) -> Void)?
    public var onToggleTourMusic: ((Bool) -> Void)?
    public var onPreviewVoice: ((FridayVoiceOption) -> Void)?
    public var onStartLiveVoice: ((String?) -> Void)?
    public var onStopLiveVoice: (() -> Void)?
    public var onInterviewSpeak: ((String) -> Void)?
    public var onInterviewFinished: (([(question: String, answer: String)]) -> Void)?
    public var onDiscoveryPicked: ((String, String?) -> Void)?
    public var onSkillsChosen: (([String]) -> Void)?
    public var onInstallBackground: ((Set<FridayOnboardingInstall>) -> Void)?
    public var onSkipOnboarding: (() -> Void)?
    public var onDockChosen: ((Bool) -> Void)?
    public var onModelPath: ((FridayModelPath) -> Void)?
    public var onPermissionSteps: (() -> [FridayPermissionStepKind])?
    public var onRequestPermission: ((FridayPermissionStepKind) -> Void)?
    public var onPermissionsDone: (() -> Void)?
    public var canTalk: (() -> Bool)?
    public var canDrive: (() -> Bool)?

    public var tutorialSteps: [FridayTutorialStep] {
        FridayTutorialStep.allCases.filter { $0 != .fridayDrive || canDrive?() == true }
    }

    public var activeVoiceTutorialStep: FridayTutorialStep? {
        guard case .tutorial(let step) = stage else { return nil }
        switch step {
        case .voiceHello, .fridayInterview, .drawDemo, .drawHologram, .drawToAsk, .fridayDrive, .dictation:
            return step
        default:
            return nil
        }
    }

    public init() {
        refreshSystemAudioDefaults()
    }

    public func refreshSystemAudioDefaults() {
        let micAuth = AVCaptureDevice.authorizationStatus(for: .audio)
        if micAuth == .authorized { grantedPermissions.insert(.microphone) }
        if CGPreflightScreenCaptureAccess() { grantedPermissions.insert(.screenRecording) }
        if AXIsProcessTrusted() { grantedPermissions.insert(.accessibility) }
    }

    public var currentJumpStep: FridayJumpStep {
        if showSkipWinBack { return .skipWinBack }
        switch stage {
        case .preSignIn(let s): return FridayJumpStep(rawValue: s.rawValue) ?? .whatIsFriday
        case .notchPermissions: return .notchPermissions
        case .tourInvite: return .tourInvite
        case .tutorial(let t): return FridayJumpStep(rawValue: t.rawValue) ?? .micCheck
        case .completed: return .completed
        }
    }

    public func jump(to step: FridayJumpStep) {
        showSkipWinBack = false
        showPermissionGuide = false
        outOfTurnNotice = nil
        switch step {
        case .whatIsFriday: stage = .preSignIn(.whatIsFriday)
        case .whereFridayLives: stage = .preSignIn(.whereFridayLives)
        case .fridayGetsLost: stage = .preSignIn(.fridayGetsLost)
        case .whereHeardAbout: stage = .preSignIn(.whereHeardAbout)
        case .pickLanguage: stage = .preSignIn(.pickLanguage)
        case .pickVoiceLanguage: stage = .preSignIn(.pickVoiceLanguage)
        case .openFriday: stage = .preSignIn(.openFriday)
        case .hatched:
            hatchCompleted = true
            stage = .preSignIn(.hatched)
        case .skillSelection: stage = .preSignIn(.skillSelection)
        case .subagents: stage = .preSignIn(.subagents)
        case .readyToStart: stage = .preSignIn(.readyToStart)
        case .notchPermissions:
            isSignedIn = true
            notchCardPhase = .permissionActive
            grantedPermissions = [.microphone]
            activePermissionStep = .screenRecording
            showPermissionGuide = true
            stage = .notchPermissions
        case .tourInvite:
            stage = .tourInvite
        case .micCheck: enterTutorial(.micCheck)
        case .speakerCheck: enterTutorial(.speakerCheck)
        case .voiceHello: enterTutorial(.voiceHello)
        case .fridayInterview:
            interviewSaved = false
            enterTutorial(.fridayInterview)
        case .drawDemo: enterTutorial(.drawDemo)
        case .drawHologram: enterTutorial(.drawHologram)
        case .drawToAsk: enterTutorial(.drawToAsk)
        case .fridayDrive: enterTutorial(.fridayDrive)
        case .textMode: enterTutorial(.textMode)
        case .emailDraft: enterTutorial(.emailDraft)
        case .dictation: enterTutorial(.dictation)
        case .editText: enterTutorial(.editText)
        case .finale: enterTutorial(.finale)
        case .skipWinBack:
            enterTutorial(.voiceHello)
            showSkipWinBack = true
        case .completed:
            stage = .completed
        }
    }

    public func enterTutorial(_ step: FridayTutorialStep) {
        furthestTutorialStepIndex = max(furthestTutorialStepIndex, step.index)
        stage = .tutorial(step)
    }

    public func advancePreSignIn() {
        guard case .preSignIn(let current) = stage else { return }
        if current == .whereHeardAbout, let channel = pickedDiscoveryChannel {
            let trimmed = otherDiscoveryDetail.trimmingCharacters(in: .whitespacesAndNewlines)
            onDiscoveryPicked?(channel.rawValue, channel == .other && !trimmed.isEmpty ? trimmed : nil)
        } else if current == .skillSelection {
            onSkillsChosen?(selectedSkillIDs.sorted())
        } else if current == .subagents {
            let wanted = Set(FridayOnboardingInstall.allCases).subtracting(installsSkipped).subtracting(installsDone)
            if !wanted.isEmpty && !installsRunning {
                onInstallBackground?(wanted)
            }
        }
        onPlaySound?("button-appear-1.wav")
        let all = FridayPreSignInStep.allCases
        if let idx = all.firstIndex(of: current), idx + 1 < all.count {
            let next = all[idx + 1]
            stage = .preSignIn(next)
            if next == .hatched {
                triggerHatchAnimation()
            }
        } else {
            completeLocalSignIn()
        }
    }

    public func skipOnboarding() {
        onStopLiveVoice?()
        onToggleTourMusic?(false)
        onSkipOnboarding?()
    }

    public func backPreSignIn() {
        guard case .preSignIn(let current) = stage else { return }
        let all = FridayPreSignInStep.allCases
        if let idx = all.firstIndex(of: current), idx > 0 {
            stage = .preSignIn(all[idx - 1])
        }
    }

    public func triggerHatchAnimation() {
        hatchCompleted = false
        isHatchFlying = true
        onPlaySound?("hatching.wav")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { [weak self] in
            self?.isHatchFlying = false
            self?.hatchCompleted = true
        }
    }

    public func chooseModelPath(_ path: FridayModelPath) {
        guard let onModelPath else {
            completeLocalSignIn()
            return
        }
        signInError = nil
        waitingForModel = path
        onModelPath(path)
    }

    public func completeLocalSignIn() {
        signInError = nil
        waitingForModel = nil
        isSignedIn = true
        onPlaySound?("ding-1.wav")
        permissionSteps = onPermissionSteps?() ?? FridayPermissionStepKind.friday
        notchCardPhase = .permissionIntro
        activePermissionStep = permissionSteps[0]
        stage = .notchPermissions
    }

    public func requestActivePermission() {
        guard let onRequestPermission else { return advancePermissionFlow(simulateGrant: true) }
        onRequestPermission(activePermissionStep)
    }

    public func syncGrantedPermissions(_ granted: Set<FridayPermissionStepKind>) {
        let justGranted = granted.contains(activePermissionStep) && !grantedPermissions.contains(activePermissionStep)
        grantedPermissions = granted
        guard justGranted, notchCardPhase == .permissionActive, case .notchPermissions = stage else { return }
        onPlaySound?("ding-1.wav")
        nextPermission()
    }

    /// Moves past `step` once its macOS dialog was answered, granted or not, or the user chose Later.
    public func permissionAnswered(_ step: FridayPermissionStepKind) {
        guard step == activePermissionStep, notchCardPhase == .permissionActive else { return }
        nextPermission()
    }

    private func nextPermission() {
        let start = (permissionSteps.firstIndex(of: activePermissionStep) ?? -1) + 1
        guard let next = permissionSteps.dropFirst(start).first(where: { !grantedPermissions.contains($0) }) else {
            showPermissionGuide = false
            notchCardPhase = .ready
            stage = .tourInvite
            onPermissionsDone?()
            return
        }
        activePermissionStep = next
        showPermissionGuide = next.isFriday
    }

    public func advancePermissionFlow(simulateGrant: Bool = true) {
        switch notchCardPhase {
        case .signedOut:
            isSignedIn = true
            notchCardPhase = .permissionIntro
        case .permissionIntro:
            notchCardPhase = .permissionActive
            activePermissionStep = permissionSteps[0]
            if grantedPermissions.contains(activePermissionStep) { nextPermission() } else { showPermissionGuide = true }
        case .permissionActive:
            if simulateGrant {
                grantedPermissions.insert(activePermissionStep)
                onPlaySound?("ding-1.wav")
            }
            nextPermission()
        case .ready:
            showPermissionGuide = false
            stage = .tourInvite
            onPermissionsDone?()
        }
    }

    public func startWelcomeTour() {
        skippedTour = false
        showSkipWinBack = false
        onPlaySound?("gel-pop-1.wav")
        if !tourMusicMuted { onToggleTourMusic?(true) }
        enterTutorial(.micCheck)
    }

    public func advanceTutorial() {
        guard case .tutorial(let current) = stage else { return }
        let all = tutorialSteps
        if let idx = all.firstIndex(of: current), idx + 1 < all.count {
            enterTutorial(all[idx + 1])
        } else {
            onToggleTourMusic?(false)
            stage = .completed
        }
    }

    public func backTutorial() {
        guard case .tutorial(let current) = stage else { return }
        let all = tutorialSteps
        if let idx = all.firstIndex(of: current), idx > 0 {
            stage = .tutorial(all[idx - 1])
        }
    }

    public func confirmSkipTour() {
        showSkipWinBack = false
        skippedTour = true
        onToggleTourMusic?(false)
        onPlaySound?("whoosh-2.wav")
        stage = .completed
    }

    public func triggerOutOfTurnShortcutGuard() {
        outOfTurnNotice = "sorry, let me finish the tour first. you can send this right after!"
        onPlaySound?("nope-1.wav")
    }

    public static func micNames(from devices: [String]) -> [String] {
        devices.filter { !$0.isEmpty && !$0.hasPrefix("CADefaultDeviceAggregate") }
    }

    public func noteMicLevel(_ level: Float) {
        var history = micLevelsHistory
        if history.count >= 18 { history.removeFirst() }
        history.append(level)
        micLevel = level
        micLevelsHistory = history
        micSpeechRun = level > 0.24 ? micSpeechRun + 1 : max(0, micSpeechRun - 1)
        if micSpeechRun >= 15 && !micConfirmed {
            micConfirmed = true
            completedTutorialSteps.insert(.micCheck)
        }
    }

    public func awaitVoiceHello(typed: String? = nil) {
        guard canTalk?() != false else {
            voiceHelloReply = "I can't answer yet. Sign in or turn on local models first."
            voiceHelloState = "done"
            completedTutorialSteps.insert(.voiceHello)
            return
        }
        voiceHelloState = "thinking"
        if let typed {
            onPlaySound?("friday-text-send.wav")
            onStartLiveVoice?("[App] The user typed this instead of speaking, answer it out loud: \(typed)")
        }
    }

    public func noteVoiceHello(heard: String, reply: String) {
        let reply = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { return }
        voiceHelloReply = reply
        voiceHelloState = "done"
        completedTutorialSteps.insert(.voiceHello)
    }

    public func answeredInterviewPairs() -> [(question: String, answer: String)] {
        var pairs: [(question: String, answer: String)] = []
        var lastQuestion: String?
        for line in interviewTranscript {
            if line.fromFriday {
                lastQuestion = line.text
            } else {
                pairs.append((question: lastQuestion ?? "", answer: line.text))
            }
        }
        return pairs
    }

    private func notifyInterviewSavedIfNeeded() {
        guard !interviewSaved else { return }
        let pairs = answeredInterviewPairs()
        guard !pairs.isEmpty else { return }
        interviewSaved = true
        onInterviewFinished?(pairs)
    }

    public func submitInterviewAnswer(_ answer: String) {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !interviewDone else { return }
        interviewTranscript.append(FridayInterviewLine(fromFriday: false, text: trimmed))
        interviewInput = ""
        onPlaySound?("friday-text-send.wav")
        onInterviewSpeak?(trimmed)
    }

    public func streamInterview(fromFriday: Bool, text: String) {
        guard stage == .tutorial(.fridayInterview), !interviewDone else { return }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("[App]") else { return }
        settleInterviewLine(fromFriday: fromFriday, text: text)
    }

    public func noteInterviewExchange(user: String, friday: String) {
        guard !interviewDone else { return }
        let user = user.trimmingCharacters(in: .whitespacesAndNewlines)
        let friday = friday.trimmingCharacters(in: .whitespacesAndNewlines)
        if !user.isEmpty, !user.hasPrefix("[App]") {
            settleInterviewLine(fromFriday: false, text: user)
        }
        if !friday.isEmpty {
            settleInterviewLine(fromFriday: true, text: friday)
        }
        liveInterviewLines = [:]
    }

    private func settleInterviewLine(fromFriday: Bool, text: String) {
        if let id = liveInterviewLines[fromFriday], let index = interviewTranscript.firstIndex(where: { $0.id == id }) {
            interviewTranscript[index].text = text
            return
        }
        let line = FridayInterviewLine(fromFriday: fromFriday, text: text)
        liveInterviewLines[fromFriday] = line.id
        interviewTranscript.append(line)
        if fromFriday { onPlaySound?("friday-text-receive.wav") }
    }

    public func finishInterview() {
        guard !interviewDone, interviewTranscript.contains(where: { !$0.fromFriday }) else { return }
        interviewDone = true
        completedTutorialSteps.insert(.fridayInterview)
        notifyInterviewSavedIfNeeded()
        onPlaySound?("tada-1.wav")
    }

    public func skipInterview() {
        notifyInterviewSavedIfNeeded()
        interviewDone = true
        onStopLiveVoice?()
        completedTutorialSteps.insert(.fridayInterview)
        enterTutorial(.drawDemo)
    }

    public func triggerTextModeDoubleTap() {
        guard stage == .tutorial(.textMode) else { return }
        completedTutorialSteps.insert(.textMode)
        onPlaySound?("friday-text-open.wav")
    }

    public func replayFromBeginning() {
        stage = .preSignIn(.whatIsFriday)
        addedToDock = false
        installsSkipped = []
        installsRunning = false
        installStatus = ""
        hatchCompleted = false
        isHatchFlying = false
        isSignedIn = false
        notchCardPhase = .permissionIntro
        permissionSteps = FridayPermissionStepKind.friday
        activePermissionStep = .microphone
        showPermissionGuide = false
        completedTutorialSteps = []
        furthestTutorialStepIndex = 0
        showSkipWinBack = false
        skippedTour = false
        outOfTurnNotice = nil
        micConfirmed = false
        speakerConfirmed = false
        voiceHelloState = "waiting"
        voiceHelloReply = ""
        interviewTranscript = []
        liveInterviewLines = [:]
        micSpeechRun = 0
        interviewDone = false
        interviewSaved = false
        emailDraftText = ""
        dictationText = ""
        editText = Self.editTextSample
        finaleDrawingShown = false
        onToggleTourMusic?(false)
    }

    public static func selftest() -> Bool {
        let state = FridayOnboardingState()
        guard case .preSignIn(.whatIsFriday) = state.stage else { return false }
        for expected in FridayPreSignInStep.allCases.dropFirst() {
            state.advancePreSignIn()
            guard case .preSignIn(let actual) = state.stage, actual == expected else { return false }
        }
        state.backPreSignIn()
        guard case .preSignIn(.subagents) = state.stage else { return false }
        state.advancePreSignIn()
        state.advancePreSignIn()
        guard case .notchPermissions = state.stage, state.isSignedIn else { return false }
        state.grantedPermissions = []
        state.advancePermissionFlow(simulateGrant: true)
        state.advancePermissionFlow(simulateGrant: true)
        state.advancePermissionFlow(simulateGrant: true)
        state.advancePermissionFlow(simulateGrant: true)
        guard case .tourInvite = state.stage,
              state.grantedPermissions.contains(.microphone),
              state.grantedPermissions.contains(.screenRecording),
              state.grantedPermissions.contains(.accessibility) else { return false }
        state.startWelcomeTour()
        guard case .tutorial(.micCheck) = state.stage else { return false }

        state.noteMicLevel(0.9)
        for _ in 0..<40 { state.noteMicLevel(0.08) }
        guard !state.micConfirmed else { return false }
        for _ in 0..<15 { state.noteMicLevel(0.5) }
        guard state.micConfirmed,
              micNames(from: ["CADefaultDeviceAggregate-1234-0", "MacBook Pro Microphone", ""]) == ["MacBook Pro Microphone"] else { return false }

        state.jump(to: .voiceHello)
        state.noteVoiceHello(heard: "hi", reply: "")
        guard state.voiceHelloState != "done" else { return false }
        state.noteVoiceHello(heard: "hi", reply: "Hello there")
        guard state.voiceHelloState == "done", state.voiceHelloReply == "Hello there" else { return false }

        state.jump(to: .micCheck)
        state.triggerOutOfTurnShortcutGuard()
        guard state.outOfTurnNotice?.contains("finish the tour first") == true else { return false }

        state.jump(to: .fridayInterview)
        state.submitInterviewAnswer("Building a macOS Swift code assistant")
        state.submitInterviewAnswer("Writing docs and PR reviews")
        state.submitInterviewAnswer("Xcode, Terminal, and Chrome")
        state.submitInterviewAnswer("Reviewing PRs automatically")
        state.finishInterview()
        guard state.interviewDone, state.completedTutorialSteps.contains(.fridayInterview) else { return false }

        state.jump(to: .subagents)
        var started: Set<FridayOnboardingInstall>?
        state.onInstallBackground = { started = $0 }
        state.installsSkipped = Set(FridayOnboardingInstall.allCases)
        state.advancePreSignIn()
        guard case .preSignIn(.readyToStart) = state.stage, started == nil else { return false }
        state.backPreSignIn()
        state.installsSkipped = [.fridayChat]
        state.advancePreSignIn()
        guard case .preSignIn(.readyToStart) = state.stage, started == [.notch, .line] else { return false }
        state.onInstallBackground = nil

        state.jump(to: .readyToStart)
        var asked: FridayModelPath?
        state.onModelPath = { asked = $0 }
        state.chooseModelPath(.ownKey)
        guard asked == .ownKey, state.waitingForModel == .ownKey, case .preSignIn(.readyToStart) = state.stage else { return false }
        state.completeLocalSignIn()
        guard state.waitingForModel == nil, case .notchPermissions = state.stage else { return false }

        state.jump(to: .textMode)
        state.triggerTextModeDoubleTap()
        guard state.completedTutorialSteps.contains(.textMode) else { return false }

        state.jump(to: .skipWinBack)
        guard state.showSkipWinBack else { return false }
        state.confirmSkipTour()
        guard case .completed = state.stage, state.skippedTour, !state.showSkipWinBack else { return false }

        for step in FridayJumpStep.screenshotMatrix {
            state.jump(to: step)
            guard state.currentJumpStep == step else { return false }
        }

        let expectedMatrix: [FridayJumpStep] = [
            .whatIsFriday, .whereFridayLives, .fridayGetsLost, .whereHeardAbout,
            .pickLanguage, .pickVoiceLanguage, .openFriday, .hatched,
            .skillSelection, .subagents, .readyToStart, .notchPermissions,
            .tourInvite, .micCheck, .speakerCheck, .voiceHello,
            .fridayInterview, .drawDemo, .drawHologram, .drawToAsk,
            .fridayDrive, .textMode, .emailDraft, .dictation,
            .editText, .finale, .skipWinBack, .completed,
        ]
        guard FridayJumpStep.screenshotMatrix == expectedMatrix,
              FridayPreSignInStep.allCases.count == 11,
              FridayTutorialStep.allCases.count == 13 else { return false }

        let islandRect = CGRect(x: 620, y: 860, width: 200, height: 34)
        let flightEnd = FridayOnboardingCoordinator.flightFrame(
            from: CGPoint(x: 720, y: 420),
            to: islandRect,
            progress: 1.0
        )
        guard islandRect.contains(CGPoint(x: flightEnd.midX, y: flightEnd.midY)) else { return false }

        state.replayFromBeginning()
        guard case .preSignIn(.whatIsFriday) = state.stage, !state.isSignedIn, state.completedTutorialSteps.isEmpty else { return false }
        var skipped = false
        state.onSkipOnboarding = { skipped = true }
        state.skipOnboarding()
        return skipped
    }
}
