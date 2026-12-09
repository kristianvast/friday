import AppKit
import AVFoundation
import FridayUI

struct HeldKey {
    var pushToTalk = false
    var keyHeld = false
    var keyPressedAt: Date?
    var activeAtPress = false
    var pendingAudio = Data()
    var pendingDrawing: Data?
    var capturingDrawing = false
    var pendingStreamEnd = false
}

@MainActor
extension Agent {
    func wakeSettingsChanged() {
        wakeTask?.cancel()
        wakeTask = nil
        wake.stop()
        recentAudio = Data()
        if Config.wakeWord, !IdleMonitor.shared.isScreenLocked {
            listenForWakeWord()
        } else {
            listener.stop()
        }
    }

    func listenForWakeWord() {
        wakeTask?.cancel()
        wakeTask = nil
        guard !headless, session == nil, Config.wakeWord, !IdleMonitor.shared.isScreenLocked,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        wakeTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await listener.startWhenReady()
            } catch is CancellationError {
                return
            } catch {
                Log.write("wake: microphone could not start: \(error.localizedDescription)")
                if state.nudge.isEmpty { state.nudge = "I can't listen right now: \(error.localizedDescription)" }
                return
            }
            guard !Task.isCancelled else { return }
            guard session == nil else { return listener.stop() }
            if Config.wakeWord { wake.start(phrase: Config.wakePhrase) }
        }
    }

    func woke() {
        guard session == nil else { return }
        let preroll = recentAudio
        start()
        key.pendingAudio = preroll
    }

    func toggle() {
        if isActive { end(because: "you closed it") } else { start() }
    }

    var micOpen: Bool { !key.pushToTalk || key.keyHeld }

    func showMicrophone() {
        state.micClosed = isActive && !micOpen
    }

    func talkKeyDown() {
        guard !key.keyHeld else { return }
        Task { await Plugins.shared.stop("you started talking") }
        Lasso.shared.begin()
        key.keyHeld = true
        key.pendingStreamEnd = false
        defer { showMicrophone() }
        key.keyPressedAt = Date()
        key.activeAtPress = isActive
        lastActivityAt = Date()
        noiseTurns = 0
        let preroll = Data(recentAudio.suffix(Agent.keyPreroll))
        recentAudio = Data()
        if !isActive {
            start()
            key.pendingAudio = preroll
        } else {
            visualNarration = VisualNarration()
            if key.pushToTalk {
                if replying {
                    audio.flush()
                    resumePlaybackWaiters()
                    cutOff = true
                    state.phase = .listening
                }
                stream(preroll, level: 0)
            }
        }
    }

    func talkKeyUp(held: Bool = false) {
        guard key.keyHeld, let pressedAt = key.keyPressedAt else { return }
        key.keyHeld = false
        key.keyPressedAt = nil
        defer { showMicrophone() }
        let held = held || Date().timeIntervalSince(pressedAt) >= Agent.holdThreshold
        let drawing = Lasso.shared.end()
        if !key.activeAtPress {
            guard isActive else { return }
            key.pushToTalk = true
            Log.write("agent: hold-to-talk conversation (started by holding the key)")
            finishHeldSpeech(drawing: drawing, endStream: true)
        } else if !held {
            end(because: "you closed it")
        } else if key.pushToTalk {
            finishHeldSpeech(drawing: drawing, endStream: true)
        } else if let drawing {
            finishHeldSpeech(drawing: drawing, endStream: false)
        }
    }

    func talkKeyCancelled() {
        guard key.keyHeld else { return }
        _ = Lasso.shared.end()
        key.keyHeld = false
        key.keyPressedAt = nil
        if !key.activeAtPress { end(because: "the talk key was part of a shortcut") }
        showMicrophone()
    }

    func finishHeldSpeech(drawing: [CGPoint]?, endStream: Bool) {
        guard let drawing, let first = drawing.first, let display = Screen.display(at: first) else {
            if endStream { finishHeldSpeech() }
            return
        }
        Log.write("agent: the user drew on screen while holding the key")
        Onboarding.shared.noteGesture("circle")
        frames?.cancel()
        key.capturingDrawing = true
        frames = Task { [weak self] in
            guard let self else { return }
            defer { self.key.capturingDrawing = false }
            do {
                let captured = try await Screen.captureImage(maxWidth: 1920, displayID: display.id)
                guard !Task.isCancelled else { return }
                self.framesSent += 1
                if let marked = Lasso.mark(captured.image, path: drawing, frame: captured.frame, quality: 0.8) {
                    ActivityStore.shared.keep(shot: marked, from: "circle")
                    Lasso.shared.remember(path: drawing, frame: captured.frame, displayID: captured.displayID)
                    if self.session?.isReady == true {
                        self.flushPendingAudio()
                        self.session?.sendImage(marked, note: Agent.drawingNote)
                    } else {
                        self.key.pendingDrawing = marked
                    }
                }
            } catch {
                Log.write("screen: no drawn frame sent: \((error as? FridayError)?.message ?? error.localizedDescription)")
                Task { await Permissions.shared.failed(.screen) }
            }
            if endStream { self.finishHeldSpeech() }
        }
    }

    func finishHeldSpeech() {
        guard let session else {
            key.pendingStreamEnd = false
            return
        }
        guard session.isReady else {
            key.pendingStreamEnd = true
            return
        }
        key.pendingStreamEnd = false
        flushPendingAudio()
        session.endAudioStream()
        Log.write("agent: talk key released")
    }

    func flushPendingAudio() {
        guard let session, session.isReady, !key.pendingAudio.isEmpty else { return }
        session.sendAudio(key.pendingAudio)
        key.pendingAudio = Data()
    }
}
