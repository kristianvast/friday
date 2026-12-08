import AppKit
import AVFoundation
import SwiftUI

public struct FridayWelcomeTourView: View {
    @ObservedObject private var state: FridayOnboardingState
    @StateObject private var micMonitor = FridayTourMicMonitor()

    @State private var eventMonitor: Any?
    @State private var wasComboHeld = false

    @State private var voiceHelloDraft = ""
    @State private var micSimTask: Task<Void, Never>?
    @FocusState private var dictationFocused: Bool
    @FocusState private var editFocused: Bool

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var currentStep: FridayTutorialStep {
        if case .tutorial(let step) = state.stage {
            return step
        }
        return .micCheck
    }

    private var accent: Color {
        state.pickedCursorColor.color
    }

    private var isStepCompleted: Bool {
        state.completedTutorialSteps.contains(currentStep)
    }

    public var body: some View {
        FridayDarkPanelSurface(cornerRadius: 22) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 14) {
                    topChromeBar

                    if let notice = state.outOfTurnNotice {
                        outOfTurnBanner(notice)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    stepBody
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(currentStep)
                        .transition(.opacity)

                    footerBar
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if state.showSkipWinBack {
                    Color.black.opacity(0.36)
                        .onTapGesture {
                            withAnimation(.spring(duration: 0.24, bounce: 0.18)) {
                                state.showSkipWinBack = false
                            }
                        }

                    FridaySkipWinBackView(state: state)
                        .padding(.top, 50)
                        .padding(.trailing, 14)
                        .transition(.scale(scale: 0.92, anchor: .topTrailing).combined(with: .opacity))
                }
            }
        }
        .frame(width: 500, height: 510)
        .foregroundStyle(Color.white)
        .animation(.spring(duration: 0.26, bounce: 0.14), value: currentStep)
        .animation(.spring(duration: 0.22, bounce: 0.2), value: state.showSkipWinBack)
        .animation(.easeOut(duration: 0.18), value: state.outOfTurnNotice)
        .onAppear {
            installEventMonitor()
            prepareForCurrentStep()
        }
        .onDisappear {
            removeEventMonitor()
            cancelAllStepTasks()
            micMonitor.stop()
            if currentStep == .fridayInterview || currentStep == .voiceHello {
                state.onStopLiveVoice?()
            }
        }
        .onChange(of: currentStep) { oldStep, _ in
            if oldStep == .fridayInterview || oldStep == .voiceHello {
                state.onStopLiveVoice?()
            }
            cancelAllStepTasks()
            micMonitor.stop()
            prepareForCurrentStep()
        }
    }

    private var topChromeBar: some View {
        ZStack {
            HStack(spacing: 0) {
                Button {
                    state.backTutorial()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Back")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.55))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(currentStep == .micCheck ? 0 : 1)
                .disabled(currentStep == .micCheck)

                Spacer(minLength: 8)

                HStack(spacing: 12) {
                    Button {
                        state.tourMusicMuted.toggle()
                        state.onToggleTourMusic?(!state.tourMusicMuted)
                    } label: {
                        Image(systemName: state.tourMusicMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.6))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(state.tourMusicMuted ? "Turn tour music on" : "Turn tour music off")
                    .accessibilityLabel(state.tourMusicMuted ? "Turn tour music on" : "Turn tour music off")

                    Button {
                        playSound("gel-pop-1.wav")
                        state.showSkipWinBack = true
                    } label: {
                        Text("Skip demo")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            progressDots
        }
        .frame(height: 22)
    }

    private var progressDots: some View {
        HStack(spacing: 5) {
            ForEach(state.tutorialSteps) { step in
                let isActive = step == currentStep
                let isReached = step.index <= state.furthestTutorialStepIndex || state.completedTutorialSteps.contains(step)
                Button {
                    if isReached {
                        state.enterTutorial(step)
                    }
                } label: {
                    Capsule()
                        .fill(
                            isActive
                                ? accent
                                : (isReached ? Color.white.opacity(0.55) : Color.white.opacity(0.18))
                        )
                        .frame(width: isActive ? 18 : 5, height: 5)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!isReached)
                .help("\(step.index + 1). \(step.shortLabel)")
                .accessibilityLabel(isReached ? "Go to step \(step.index + 1)" : "Step \(step.index + 1), not reached yet")
            }
        }
    }

    private func outOfTurnBanner(_ notice: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent)
            Text(notice)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.88))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                state.outOfTurnNotice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .padding(3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss notice")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(accent.opacity(0.35), lineWidth: 0.8)
                )
        )
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                if currentStep == .textMode {
                    FridayTutorialKeyCap(symbol: "⌃", name: "Ctrl ×2", isPressed: state.isControlPressed, accent: accent)
                } else {
                    FridayTutorialKeyCap(symbol: "⌥", name: "Right Option", isPressed: state.isOptionPressed, accent: accent)
                }
                Text(footerHint)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .lineLimit(1)
                    .padding(.leading, 2)
            }

            Spacer(minLength: 6)

            if currentStep == .finale {
                Button("You're all set") {
                    state.completedTutorialSteps.insert(.finale)
                    state.advanceTutorial()
                }
                .buttonStyle(
                    FridayGelButtonStyle(
                        fill: isStepCompleted ? accent : .white,
                        foreground: .black,
                        compact: true
                    )
                )
            } else {
                Button {
                    state.advanceTutorial()
                } label: {
                    HStack(spacing: 5) {
                        Text(isStepCompleted ? "Continue" : "Next")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                }
                .buttonStyle(
                    FridayGelButtonStyle(
                        fill: isStepCompleted ? accent : .white,
                        foreground: .black,
                        compact: true
                    )
                )
            }
        }
    }

    private var footerHint: String {
        switch currentStep {
        case .textMode: return "tap Ctrl twice, quickly"
        case .fridayDrive: return "Esc stops driving"
        case .emailDraft: return "double-tap, then tap again"
        case .dictation: return "double-tap, talk, tap to send"
        case .editText: return "double-tap, type, Return"
        case .drawToAsk: return "hold + drag circle"
        default: return "tap or hold to talk"
        }
    }

    @ViewBuilder
    private var stepBody: some View {
        switch currentStep {
        case .micCheck: micCheckPage
        case .speakerCheck: speakerCheckPage
        case .voiceHello: voiceHelloPage
        case .fridayInterview: fridayInterviewPage
        case .drawDemo: drawDemoPage
        case .drawHologram: drawHologramPage
        case .drawToAsk: drawToAskPage
        case .fridayDrive: fridayDrivePage
        case .textMode: textModePage
        case .emailDraft: emailDraftPage
        case .dictation: dictationPage
        case .editText: editTextPage
        case .finale: finalePage
        }
    }

    private func stepHeader(title: String, body: String? = nil) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let body {
                Text(body)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .lineSpacing(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func successPill(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(FridayPaperPalette.successGreen)
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(FridayPaperPalette.successGreen.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 999, style: .circular)
                        .strokeBorder(FridayPaperPalette.successGreen.opacity(0.32), lineWidth: 0.8)
                )
        )
    }

    private var micCheckPage: some View {
        VStack(spacing: 14) {
            stepHeader(
                title: "First, can I hear you?",
                body: "Say anything out loud. If the bars dance, your mic works. I hear best on built-in or wired mics: Bluetooth ones get flaky."
            )

            FridaySpokenBubble(text: "Testing, testing, 1, 2, 3", accent: accent)

            VStack(spacing: 14) {
                FridayMicLevelMeter(levels: state.micLevelsHistory, accent: accent)
                    .padding(.top, 4)

                Menu {
                    ForEach(state.availableMicNames, id: \.self) { name in
                        Button {
                            state.selectedMicName = name
                        } label: {
                            if name == state.selectedMicName {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(accent)
                        Text(state.selectedMicName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.92))
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.55))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8.5)
                    .frame(width: 264)
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                        )
                )
                .fixedSize()
                .accessibilityLabel("Select microphone")

                if state.cleanCaptureMode {
                    Button {
                        simulateMicSpeech()
                    } label: {
                        Label("Test mic (simulate speech)", systemImage: "waveform")
                    }
                    .buttonStyle(FridaySecondaryButtonStyle())
                }

                if state.micConfirmed {
                    successPill("loud and clear ٩(◕‿◕)۶")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
            )

            Spacer(minLength: 0)
        }
    }

    private var speakerCheckPage: some View {
        VStack(spacing: 14) {
            if state.speakerVolumePercent == 0 {
                stepHeader(
                    title: "Your volume is at zero",
                    body: "You'd see me talking and hear nothing. One click fixes it before we start."
                )
            } else {
                stepHeader(
                    title: "Can you hear me?",
                    body: "Your volume is at \(state.speakerVolumePercent)%. Play the test sound to check."
                )
            }

            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill((state.speakerConfirmed ? accent : Color.white).opacity(0.12))
                        .frame(width: 74, height: 74)
                        .overlay(
                            Circle()
                                .strokeBorder((state.speakerConfirmed ? accent : Color.white).opacity(0.24), lineWidth: 1)
                        )
                    Image(systemName: state.speakerConfirmed ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(state.speakerConfirmed ? accent : Color.white)
                        .shadow(color: (state.speakerConfirmed ? accent : Color.white).opacity(0.55), radius: 12)
                }

                HStack(spacing: 4) {
                    ForEach(0..<10, id: \.self) { idx in
                        let threshold = (idx + 1) * 10
                        let lit = state.speakerVolumePercent >= threshold
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(lit ? accent : Color.white.opacity(0.14))
                            .frame(width: 16, height: 8)
                            .animation(.spring(duration: 0.24, bounce: 0.2), value: state.speakerVolumePercent)
                    }
                    Text("\(state.speakerVolumePercent)%")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .frame(width: 36, alignment: .trailing)
                }

                HStack(spacing: 10) {
                    Button {
                        setSystemVolumeTo50()
                    } label: {
                        Label("Set volume to 50%", systemImage: "speaker.wave.3.fill")
                    }
                    .buttonStyle(
                        FridayGelButtonStyle(
                            fill: state.speakerConfirmed ? accent : .white,
                            foreground: .black
                        )
                    )

                    if state.speakerVolumePercent > 0 && !state.speakerConfirmed {
                        Button {
                            playSpeakerTestSound()
                        } label: {
                            Label("Play test sound", systemImage: "play.fill")
                        }
                        .buttonStyle(FridaySecondaryButtonStyle())
                    }
                }

                if state.speakerConfirmed {
                    successPill("much better. now you'll actually hear me ヽ(^o^)ノ")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
            )

            Spacer(minLength: 0)
        }
    }

    private var voiceHelloPage: some View {
        VStack(spacing: 12) {
            stepHeader(
                title: "This is how you talk to me",
                body: "Tap Right Option once and say hi or tell me your name. Tap again to stop. Or hold it while you talk and let go to send."
            )

            FridaySpokenBubble(text: "My name is \(state.signedInFirstName)", accent: accent)

            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(voiceHelloStatusColor)
                        .frame(width: 7, height: 7)
                        .shadow(color: voiceHelloStatusColor.opacity(0.7), radius: 4)
                    Text(voiceHelloBadgeLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.9))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 999, style: .circular)
                                .strokeBorder(voiceHelloStatusColor.opacity(0.35), lineWidth: 0.9)
                        )
                )

                HStack(spacing: 12) {
                    let isListening = state.voiceHelloState == "listening"
                    Text(isListening ? "Listening" : "Tap or Hold Right ⌥")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isListening ? Color.white : .black)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(
                            Capsule()
                                .fill(isListening ? FridayPaperPalette.successGreen : accent)
                        )
                        .shadow(color: (isListening ? FridayPaperPalette.successGreen : accent).opacity(0.35), radius: 8, y: 2)
                        .scaleEffect(isListening ? 0.96 : 1.0)
                        .animation(.spring(duration: 0.16, bounce: 0.25), value: state.voiceHelloState)

                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            state.voiceHelloUseTyping.toggle()
                        }
                    } label: {
                        Text("Not in the mood to talk? Type")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .underline()
                    }
                    .buttonStyle(.plain)
                }

                if state.voiceHelloUseTyping {
                    HStack(spacing: 8) {
                        TextField("Or type here", text: $voiceHelloDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.white.opacity(0.06))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                                    )
                            )
                            .onSubmit {
                                sendTypedVoiceHello()
                            }

                        Button("Send") {
                            sendTypedVoiceHello()
                        }
                        .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black, compact: true))
                    }
                }

                if !state.voiceHelloReply.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        FridayBrandMark(color: accent, size: 22, blinking: !state.cleanCaptureMode, glowing: true)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(state.voiceHelloReply)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                            if state.voiceHelloState == "done" {
                                successPill("nice to meet you (◠‿◠)")
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(11)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(accent.opacity(0.32), lineWidth: 1)
                            )
                    )
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
            )

            Spacer(minLength: 0)
        }
    }

    private var voiceHelloBadgeLabel: String {
        switch state.voiceHelloState {
        case "listening": return "listening…"
        case "thinking": return "thinking…"
        case "speaking": return "speaking…"
        case "done": return "nice to meet you (◠‿◠)"
        default: return "waiting for you…"
        }
    }

    private var voiceHelloStatusColor: Color {
        switch state.voiceHelloState {
        case "listening", "done": return FridayPaperPalette.successGreen
        case "thinking", "speaking": return accent
        default: return Color.white.opacity(0.4)
        }
    }

    private var fridayInterviewPage: some View {
        VStack(spacing: 10) {
            stepHeader(
                title: "I'm curious about you.",
                body: "A few quick questions about you, so I can make this whole thing actually useful for you."
            )

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: state.isOptionPressed ? "mic.fill" : "waveform")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(state.interviewTranscript.isEmpty ? "Friday is saying hello…" : "Getting to know you")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 999, style: .circular)
                                .strokeBorder(accent.opacity(0.34), lineWidth: 0.9)
                        )
                )

                Spacer()

                Button("Skip interview") {
                    state.skipInterview()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.48))
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(state.interviewTranscript) { line in
                            HStack(alignment: .top, spacing: 8) {
                                if line.fromFriday {
                                    FridayBrandMark(color: accent, size: 18, blinking: false, glowing: false)
                                        .padding(4)
                                        .background(Circle().fill(accent.opacity(0.16)))
                                    Text(line.text)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Color.white.opacity(0.88))
                                        .lineSpacing(1.5)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7.5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(Color.white.opacity(0.07))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
                                                )
                                        )
                                        .frame(maxWidth: 330, alignment: .leading)
                                    Spacer(minLength: 12)
                                } else {
                                    Spacer(minLength: 16)
                                    Text(line.text)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Color.black)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7.5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(accent)
                                        )
                                        .frame(maxWidth: 310, alignment: .trailing)
                                }
                            }
                            .id(line.id)
                        }
                    }
                    .padding(10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                        )
                )
                .onChange(of: state.interviewTranscript) { _, _ in
                    if let lastID = state.interviewTranscript.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }

            if state.interviewDone {
                HStack(spacing: 10) {
                    successPill("thanks for the chat (◕‿◕)")
                    Spacer()
                }
            } else {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            state.interviewUseTyping.toggle()
                        }
                    } label: {
                        Image(systemName: state.interviewUseTyping ? "mic.fill" : "keyboard")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.72))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .help(state.interviewUseTyping ? "Switch to voice" : "Switch to keyboard")

                    if state.interviewUseTyping {
                        TextField("Type your answer…", text: $state.interviewInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.white)
                            .onSubmit {
                                submitInterviewText()
                            }
                    } else {
                        Button {
                            startInterviewVoice()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "waveform")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(accent)
                                Text("Listening — speak or tap to repeat question")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.75))
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    gelSendDisc(
                        symbol: state.interviewUseTyping ? "arrow.up" : "mic.fill",
                        enabled: state.interviewUseTyping
                            ? !state.interviewInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            : true
                    ) {
                        if state.interviewUseTyping {
                            submitInterviewText()
                        } else {
                            startInterviewVoice()
                        }
                    }
                }
                .padding(.leading, 6)
                .padding(.trailing, 5)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 999, style: .circular)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                        )
                )
            }
        }
    }

    private func gelSendDisc(symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(enabled ? Color.black : Color.white.opacity(0.35))
                .frame(width: 26, height: 26)
                .background(
                    Circle()
                        .fill(enabled ? accent : Color.white.opacity(0.12))
                        .overlay(
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.white.opacity(enabled ? 0.28 : 0.06), Color.clear],
                                        startPoint: .top,
                                        endPoint: .center
                                    )
                                )
                        )
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func realStepPage(title: String, body: String, say: String?, done: String) -> some View {
        VStack(spacing: 14) {
            stepHeader(title: title, body: body)
            if let say {
                FridaySpokenBubble(text: say, accent: accent)
            }
            if isStepCompleted {
                successPill(done)
            }
            Spacer(minLength: 0)
        }
    }

    private var drawDemoPage: some View {
        realStepPage(
            title: "Ask me about your screen",
            body: "Hold Right Option, ask about anything you can see, then let go. I point and draw right on it.",
            say: "What is this on my screen?",
            done: "drawn on your screen"
        )
    }

    private var drawHologramPage: some View {
        realStepPage(
            title: "Now ask for a hologram",
            body: "Hold Right Option and ask how something works. I build it in 3D in front of you.",
            say: "How does a rocket work?",
            done: "that was a 3D hologram"
        )
    }

    private var drawToAskPage: some View {
        realStepPage(
            title: "Circle anything, ask about it",
            body: "Hold Right Option, circle something on your screen with the pointer, ask about it, then let go.",
            say: "What does this mean?",
            done: "circled and answered"
        )
    }

    private var fridayDrivePage: some View {
        realStepPage(
            title: "I can drive your computer too",
            body: "Hold Right Option and ask me to do something. I take the mouse while you watch. Press Esc or move the mouse and it's yours again.",
            say: "Open TextEdit and write a to-do list",
            done: "that was me on your mouse"
        )
    }

    private var textModePage: some View {
        realStepPage(
            title: "Text mode",
            body: "Double-tap Control and type to me instead of talking.",
            say: nil,
            done: "the composer is open in my drop"
        )
    }

    private func practiceBox<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
            )
    }

    private func practiceField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(Color.white)
            .lineLimit(3...6)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    )
            )
    }

    private var emailDraftPage: some View {
        VStack(spacing: 14) {
            stepHeader(
                title: "Three taps and I write the reply",
                body: "Click in the reply box and double-tap Right Option. Say nothing, just tap it once more: I read the message and write the reply at your cursor."
            )
            practiceBox {
                Text("Mom: Why is there a goat in the backyard? It's eating the patio chairs and looks proud of itself.")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                practiceField("Your reply…", text: $state.emailDraftText)
            }
            if isStepCompleted {
                successPill("written at your cursor")
            }
            Spacer(minLength: 0)
        }
    }

    private var dictationPage: some View {
        VStack(spacing: 14) {
            stepHeader(
                title: "Dictate anywhere",
                body: "Click in the box and double-tap Right Option. I start listening right away, so just talk, then tap Right Option to send."
            )
            practiceBox {
                practiceField("Your words land here…", text: $state.dictationText)
                    .focused($dictationFocused)
            }
            if isStepCompleted {
                successPill("typed from your voice")
            }
            Spacer(minLength: 0)
        }
    }

    private var editTextPage: some View {
        VStack(spacing: 14) {
            stepHeader(
                title: "Or just type",
                body: "Click in the box and double-tap Right Option. Start typing a change, like \"make it fancy\", and the listening stops. Press Return."
            )
            practiceBox {
                practiceField("Your words land here…", text: $state.editText)
                    .focused($editFocused)
            }
            if isStepCompleted {
                successPill("changed as you typed")
            }
            Spacer(minLength: 0)
        }
    }

    private var finalePage: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)

            FridayBrandMark(color: accent, size: 56, blinking: !state.cleanCaptureMode, glowing: true)
                .shadow(color: accent.opacity(0.5), radius: 18, x: 0, y: 0)
                .shadow(color: accent.opacity(0.28), radius: 34, x: 0, y: 0)

            stepHeader(
                title: "There's one more thing...",
                body: "Voice, drawing, text mode, agents: you've seen it all. But, hey, can I show you one more thing?"
            )

            if !state.finaleDrawingShown {
                Button {
                    withAnimation(.spring(duration: 0.32, bounce: 0.2)) {
                        state.finaleDrawingShown = true
                        state.completedTutorialSteps.insert(.finale)
                    }
                    playSound("home-reveal.wav")
                } label: {
                    Label("Show me", systemImage: "sparkles")
                }
                .buttonStyle(FridayGelButtonStyle(fill: accent, foreground: .black))
            } else {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(accent)
                        Text("Welcome home, \(state.signedInFirstName)!")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.white)
                        Image(systemName: "star.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(accent)
                    }

                    FridayPenUnderline(color: accent)
                        .frame(width: 170)

                    Text("All of this lives up in your Mac's notch. Hold Right Option anywhere to talk to me.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(accent.opacity(0.36), lineWidth: 1)
                        )
                )
                .transition(.scale(scale: 0.94).combined(with: .opacity))
            }

            Spacer(minLength: 0)
        }
    }

    private func playSound(_ fileName: String) {
        if let callback = state.onPlaySound {
            callback(fileName)
        } else {
            FridayAssetLoader.shared.playSound(fileName)
        }
    }

    private func prepareForCurrentStep() {
        switch currentStep {
        case .micCheck:
            refreshAvailableMicrophones()
            if !state.cleanCaptureMode && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                micMonitor.start { level in
                    state.noteMicLevel(level)
                }
            }
        case .speakerCheck:
            refreshSystemSpeakerVolume()
        case .fridayInterview:
            if !state.cleanCaptureMode && !state.interviewDone {
                state.interviewUseTyping = false
                startInterviewVoice()
            }
        case .dictation:
            if !state.cleanCaptureMode {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    dictationFocused = true
                }
            }
        case .editText:
            if !state.cleanCaptureMode {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    editFocused = true
                }
            }
        default:
            break
        }
    }

    private func refreshAvailableMicrophones() {
        guard !state.cleanCaptureMode else { return }
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        let names = FridayOnboardingState.micNames(from: discovery.devices.map(\.localizedName))
        if !names.isEmpty {
            state.availableMicNames = names
            let systemDefault = AVCaptureDevice.default(for: .audio)?.localizedName
            state.selectedMicName = systemDefault.flatMap { names.contains($0) ? $0 : nil } ?? names[0]
        }
    }

    private func simulateMicSpeech() {
        micSimTask?.cancel()
        playSound("gel-pop-1.wav")
        micSimTask = Task { @MainActor in
            let pattern: [Float] = [0.22, 0.48, 0.76, 0.61, 0.88, 0.54, 0.92, 0.70, 0.42, 0.65, 0.36, 0.14]
            for val in pattern {
                if Task.isCancelled { return }
                var history = state.micLevelsHistory
                if history.count >= 18 { history.removeFirst() }
                history.append(val)
                state.micLevel = val
                state.micLevelsHistory = history
                try? await Task.sleep(for: .milliseconds(80))
            }
            state.micConfirmed = true
            state.completedTutorialSteps.insert(.micCheck)
            playSound("ding-2.wav")
        }
    }

    private func refreshSystemSpeakerVolume() {
        guard !state.cleanCaptureMode else { return }
        if let output = FridaySystemAudio.readOutputVolume() {
            state.speakerVolumePercent = output.muted ? 0 : output.percent
        }
    }

    private func setSystemVolumeTo50() {
        _ = FridaySystemAudio.setOutputVolume(percent: 50, unmute: true)
        playSpeakerTestSound()
    }

    private func playSpeakerTestSound() {
        let output = FridaySystemAudio.readOutputVolume()
        let effectivePercent = output.map { $0.muted ? 0 : $0.percent } ?? state.speakerVolumePercent
        state.speakerVolumePercent = effectivePercent
        guard effectivePercent > 0 else { return }
        if FridayAssetLoader.shared.resourceURL(named: "ding-1.wav") != nil {
            playSound("ding-1.wav")
        } else {
            NSSound.beep()
        }
        state.speakerConfirmed = true
        state.completedTutorialSteps.insert(.speakerCheck)
    }

    private func sendTypedVoiceHello() {
        let text = voiceHelloDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        state.awaitVoiceHello(typed: text.isEmpty ? "My name is \(state.signedInFirstName)" : text)
        voiceHelloDraft = ""
    }

    private func submitInterviewText() {
        let trimmed = state.interviewInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        state.submitInterviewAnswer(trimmed)
    }

    private func startInterviewVoice() {
        guard !state.cleanCaptureMode, !state.interviewDone else { return }
        state.onStartLiveVoice?("[App] Greet the user and start the interview if you have not yet, otherwise repeat your last question briefly.")
    }

    private func cancelAllStepTasks() {
        micSimTask?.cancel()
        micSimTask = nil
    }

    private func installEventMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let ctrl = flags.contains(.control)
            let opt = flags.contains(.option)
            let cmd = flags.contains(.command)
            let shift = flags.contains(.shift)

            state.isControlPressed = ctrl
            state.isOptionPressed = opt
            state.isCommandPressed = cmd
            state.isShiftPressed = shift

            if event.keyCode == 61 {
                if opt && !wasComboHeld && !ctrl && !cmd && !shift {
                    wasComboHeld = true
                    handleComboPressed()
                } else if !opt && wasComboHeld {
                    wasComboHeld = false
                    handleComboReleased()
                }
            } else if wasComboHeld && !(opt && !ctrl && !cmd && !shift) {
                wasComboHeld = false
            }
            return event
        }
    }

    private func handleComboPressed() {
        guard currentStep == .voiceHello else { return }
        if state.voiceHelloState == "waiting" || state.voiceHelloState == "done" {
            state.voiceHelloState = "listening"
            playSound("gel-pop-1.wav")
        }
    }

    private func handleComboReleased() {
        guard currentStep == .voiceHello else { return }
        if state.voiceHelloState == "listening" {
            state.awaitVoiceHello()
        }
    }

    private func removeEventMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }
}

public struct FridaySkipWinBackView: View {
    @ObservedObject private var state: FridayOnboardingState
    @State private var hopOffset: CGFloat = 0

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var accent: Color {
        state.pickedCursorColor.color
    }

    public var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            FridayWinBackTailShape()
                .fill(Color.black)
                .frame(width: 18, height: 9)
                .overlay(
                    FridayWinBackTailShape(closed: false)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )
                .padding(.trailing, 26)
                .offset(y: 1)
                .zIndex(1)

            VStack(spacing: 12) {
                FridayBrandMark(
                    color: accent,
                    size: 30,
                    blinking: !state.cleanCaptureMode,
                    glowing: true
                )
                .offset(y: hopOffset)
                .onAppear {
                    guard !state.cleanCaptureMode else { return }
                    withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) {
                        hopOffset = -4
                    }
                }

                VStack(spacing: 5) {
                    Text("my lord, are you sure?")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .multilineTextAlignment(.center)

                    Text("you were destined for this onboarding. born for it. it won't disappoint you.")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .lineSpacing(1.5)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 6) {
                    Button {
                        state.showSkipWinBack = false
                    } label: {
                        Text("fine, i'll keep going")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black, compact: true))

                    Button {
                        state.confirmSkipTour()
                    } label: {
                        Text("nah, i'm good")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.5))
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }

                Rectangle()
                    .fill(Color.white.opacity(0.10))
                    .frame(height: 1)

                FridayWrapLayout(spacing: 5) {
                    ForEach(FridayOnboardingCatalog.skipPills, id: \.self) { pill in
                        Text(pill)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.62))
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule()
                                    .fill(Color.white.opacity(0.06))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 999, style: .circular)
                                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7)
                                    )
                            )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .frame(width: 288)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.black)
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.55), radius: 17, y: 7)
            )
        }
    }
}

private struct FridayWinBackTailShape: Shape {
    var closed = true

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        if closed { p.closeSubpath() }
        return p
    }
}

private struct FridayWrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 452
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
    }
}

@MainActor
private final class FridayTourMicMonitor: ObservableObject {
    private var engine: AVAudioEngine?

    func start(onLevel: @escaping @MainActor (Float) -> Void) {
        guard self.engine == nil else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return }

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let channelData = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            guard count > 0 else { return }
            var sum: Float = 0
            for i in 0..<count {
                let sample = channelData[i]
                sum += sample * sample
            }
            let rms = sqrt(sum / Float(count))
            let normalized = min(1.0, max(0.08, rms * 6.5))
            DispatchQueue.main.async {
                onLevel(normalized)
            }
        }

        do {
            engine.prepare()
            try engine.start()
            self.engine = engine
        } catch {
            input.removeTap(onBus: 0)
        }
    }

    func stop() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
    }
}
