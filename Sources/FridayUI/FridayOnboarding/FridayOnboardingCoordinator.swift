import AppKit
import Combine
import SwiftUI

private final class FridayFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
public final class FridayOnboardingCoordinator {
    public static let shared = FridayOnboardingCoordinator()

    public let state = FridayOnboardingState()
    public var onComplete: (() -> Void)?
    private var window: NSWindow?
    private var stageWatch: AnyCancellable?
    private var winBackWatch: AnyCancellable?
    private var closeObserver: NSObjectProtocol?
    private var flightPanel: NSPanel?
    private var flightTask: Task<Void, Never>?

    public init() {
        state.onPlaySound = { name in
            if !FridayOnboardingCoordinator.shared.state.cleanCaptureMode {
                FridayAssetLoader.shared.playSound(name)
            }
        }
        state.onToggleTourMusic = { playing in
            FridayAssetLoader.shared.setTourMusicPlaying(
                playing && !FridayOnboardingCoordinator.shared.state.cleanCaptureMode
            )
        }
    }

    public func show(
        initialStep: FridayJumpStep? = nil,
        clean: Bool = false,
        jumper: Bool = true
    ) {
        state.cleanCaptureMode = clean
        state.showStepJumper = jumper && !clean
        if let step = initialStep {
            state.jump(to: step)
        }
        if window == nil {
            let size = preferredSize(for: state.stage, showJumper: state.showStepJumper)
            let created = FridayFloatingPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.title = "Friday"
            created.isFloatingPanel = true
            created.level = .floating
            created.isOpaque = false
            created.hasShadow = false
            created.backgroundColor = .clear
            created.isMovableByWindowBackground = true
            created.acceptsMouseMovedEvents = true
            created.isReleasedWhenClosed = false
            created.appearance = NSAppearance(named: .darkAqua)
            created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            let root = FridayOnboardingRootView(state: state)
            let host = NSHostingView(rootView: root)
            host.sizingOptions = []
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            created.contentView = host
            window = created
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: created,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.cleanupResources()
                }
            }
            positionWindow(created, for: state.stage, showJumper: state.showStepJumper, animate: false)
        }
        stageWatch = state.$stage.receive(on: DispatchQueue.main).sink { [weak self] stage in
            guard let self, let win = self.window else { return }
            if stage == .completed && !self.state.cleanCaptureMode {
                self.flyMarkToIsland()
                return
            }
            self.positionWindow(win, for: stage, showJumper: self.state.showStepJumper, animate: !self.state.cleanCaptureMode)
        }
        winBackWatch = state.$showSkipWinBack.receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self, let win = self.window else { return }
            self.positionWindow(win, for: self.state.stage, showJumper: self.state.showStepJumper, animate: false)
        }
        if clean {
            window?.orderFrontRegardless()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        }
    }

    public func close() {
        let win = window
        cleanupResources()
        win?.close()
    }

    private func cleanupResources() {
        FridayAssetLoader.shared.stopAllAudio()
        stageWatch?.cancel()
        stageWatch = nil
        winBackWatch?.cancel()
        winBackWatch = nil
        flightTask?.cancel()
        flightTask = nil
        flightPanel?.close()
        flightPanel = nil
        if let observer = closeObserver {
            NotificationCenter.default.removeObserver(observer)
            closeObserver = nil
        }
        window?.contentView = nil
        window = nil
    }

    public nonisolated static func flightFrame(from start: CGPoint, to island: CGRect, progress t: Double) -> CGRect {
        let clamped = min(1, max(0, t))
        let end = CGPoint(x: island.midX, y: island.midY)
        let u = 1.0 - clamped
        let bend = CGPoint(x: start.x + 128, y: start.y + (end.y - start.y) * 0.66)
        let cx = u * u * start.x + 2 * u * clamped * bend.x + clamped * clamped * end.x
        let cy = u * u * start.y + 2 * u * clamped * bend.y + clamped * clamped * end.y
        let w = 68 * u + min(30, max(20, island.width * 0.25)) * clamped + 18 * sin(clamped * .pi)
        let h = 52 * u + min(22, max(16, island.height * 0.65)) * clamped + 12 * sin(clamped * .pi)
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }

    public func flyMarkToIsland(pausedAt: Double? = nil, duration: Double = 0.78, keepWindow: Bool = false, completion: (() -> Void)? = nil) {
        guard flightPanel == nil else { return }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let rawIsland = IslandController.shared.currentFrame
        let island = rawIsland.isEmpty
            ? CGRect(x: screen.frame.midX - 96, y: screen.frame.maxY - 38, width: 192, height: 34)
            : rawIsland
        let source = window?.frame ?? CGRect(x: screen.visibleFrame.midX - 220, y: screen.visibleFrame.midY - 220, width: 440, height: 440)
        let start = CGPoint(x: source.midX, y: source.maxY - 96)
        let accent = state.pickedCursorColor.color

        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        flightPanel = panel

        let paint: (Double) -> Void = { [weak self, weak panel] t in
            guard let self, let panel else { return }
            let current = Self.flightFrame(from: start, to: island, progress: t)
            let trail = (1...5).map { idx in
                Self.flightFrame(from: start, to: island, progress: max(0, t - Double(idx) * 0.032))
            }
            let bounds = trail.reduce(current) { $0.union($1) }.insetBy(dx: -36, dy: -36)
            panel.setFrame(bounds, display: true)
            panel.contentView = NSHostingView(rootView: FridayMarkFlightView(
                current: current,
                trail: trail,
                bounds: bounds,
                accent: accent
            ))
            if !keepWindow { self.window?.alphaValue = pausedAt != nil ? 0.42 : CGFloat(max(0, 1.0 - t * 1.8)) }
        }

        paint(pausedAt ?? 0)
        panel.orderFrontRegardless()

        if let pausedAt {
            let cur = Self.flightFrame(from: start, to: island, progress: pausedAt)
            print(String(format: "ONBOARDING_FLIGHT t=%.2f mark=(%.1f,%.1f) island=(%.1f,%.1f,%.1f,%.1f)",
                         pausedAt, cur.midX, cur.midY, island.minX, island.minY, island.width, island.height))
            fflush(stdout)
            return
        }

        flightTask = Task { @MainActor [weak self] in
            let clock = ContinuousClock()
            let began = clock.now
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                while began.duration(to: clock.now) < .seconds(duration) {
                    let comp = began.duration(to: clock.now).components
                    let raw = (Double(comp.seconds) + Double(comp.attoseconds) / 1e18) / duration
                    let smooth = raw * raw * (3 - 2 * raw)
                    paint(smooth)
                    do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
                }
            }
            paint(1)
            self?.flightPanel?.close()
            self?.flightPanel = nil
            if keepWindow { completion?(); return }
            self?.onComplete?()
            completion?()
            self?.close()
            IslandController.shared.openCompose(focus: false)
        }
    }

    public func captureCurrentWindow(to url: URL) async -> Bool {
        guard let win = window else { return false }
        win.displayIfNeeded()
        win.contentView?.layoutSubtreeIfNeeded()
        let windowID = String(win.windowNumber)
        let captured = await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l", windowID, url.path]
            process.standardError = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0,
                      let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue,
                      size > 1000 else { return false }
                return true
            } catch {
                return false
            }
        }.value
        if captured { return true }
        guard let view = win.contentView else { return false }
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return false }
        view.cacheDisplay(in: bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try png.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    public func captureAllMatrix(into directory: URL) async -> Bool {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        show(initialStep: .whatIsFriday, clean: true)
        var allOK = true
        for step in FridayJumpStep.screenshotMatrix {
            state.jump(to: step)
            if let win = window {
                positionWindow(win, for: state.stage, showJumper: false, animate: false)
            }
            let delayMs: UInt64 = step == .drawToAsk ? 650 : 320
            try? await Task.sleep(for: .milliseconds(delayMs))
            let target = directory.appendingPathComponent("\(step.rawValue).png")
            let ok = await captureCurrentWindow(to: target)
            print("FRIDAY_SHOT \(ok ? "PASS" : "FAIL") \(step.rawValue) \(target.path)")
            fflush(stdout)
            if !ok { allOK = false }
        }
        return allOK
    }

    private func preferredSize(for stage: FridayOnboardingStage, showJumper: Bool) -> NSSize {
        let apron: CGFloat = 56
        let extraH: CGFloat = showJumper ? 52 : 0
        switch stage {
        case .preSignIn(let step):
            let h: CGFloat
            switch step {
            case .whatIsFriday: h = 420
            case .whereFridayLives, .fridayGetsLost: h = 440
            case .whereHeardAbout, .openFriday, .hatched, .subagents, .readyToStart: h = 500
            case .pickLanguage, .pickVoiceLanguage, .skillSelection: h = 560
            }
            return NSSize(width: 440 + apron, height: h + apron + extraH)
        case .notchPermissions:
            return NSSize(width: 480 + apron, height: 530 + apron + extraH)
        case .tourInvite:
            return NSSize(width: 420 + apron, height: 310 + apron + extraH)
        case .tutorial:
            return NSSize(width: 500 + apron, height: 510 + apron + extraH)
        case .completed:
            return NSSize(width: 460 + apron, height: 420 + apron + extraH)
        }
    }

    private func positionWindow(_ win: NSWindow, for stage: FridayOnboardingStage, showJumper: Bool, animate: Bool) {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let area = screen.visibleFrame
        let size = preferredSize(for: stage, showJumper: showJumper)
        let originY: CGFloat = switch stage {
        case .notchPermissions, .tourInvite:
            max(area.minY + 24, area.maxY - size.height + 16)
        default:
            area.midY - size.height / 2
        }
        let frame = NSRect(x: area.midX - size.width / 2, y: originY, width: size.width, height: size.height)
        if animate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.34
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                win.animator().setFrame(frame, display: true)
            }
        } else {
            win.setFrame(frame, display: true, animate: false)
        }
        win.backgroundColor = .clear
        win.appearance = NSAppearance(named: .darkAqua)
    }

}

public struct FridayOnboardingRootView: View {
    @ObservedObject public var state: FridayOnboardingState

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var isTutorialStage: Bool {
        if case .tutorial = state.stage { return true }
        return false
    }

    public var body: some View {
        VStack(spacing: 10) {
            ZStack {
                stageContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if state.showSkipWinBack && !isTutorialStage {
                    Color.black.opacity(0.45)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .onTapGesture { state.showSkipWinBack = false }
                    FridaySkipWinBackView(state: state)
                        .transition(.scale(scale: 0.94).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.28, bounce: 0.14), value: state.showSkipWinBack)

            if state.showStepJumper && !state.cleanCaptureMode {
                stepJumperBar
            }
        }
        .padding(28)
        .background(Color.clear)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var stageContent: some View {
        switch state.stage {
        case .preSignIn:
            FridayPreSignInIntroView(state: state)
        case .notchPermissions:
            FridayNotchPermissionsView(state: state)
        case .tourInvite:
            FridayTourInviteView(state: state)
        case .tutorial:
            FridayWelcomeTourView(state: state)
        case .completed:
            FridayCompletedView(state: state)
        }
    }

    private var stepJumperBar: some View {
        HStack(spacing: 8) {
            FridayBrandMark(color: state.pickedCursorColor.color, size: 15, blinking: false, glowing: false)
                .padding(.leading, 8)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(FridayJumpStep.allCases) { step in
                        let selected = state.currentJumpStep == step
                        Button {
                            state.jump(to: step)
                        } label: {
                            Text(step.label)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.6))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(selected ? state.pickedCursorColor.color : Color.white.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            Button {
                state.replayFromBeginning()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .padding(6)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help("Replay from A1")
            Button {
                FridayOnboardingCoordinator.shared.close()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .padding(6)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help("Close")
            .padding(.trailing, 6)
        }
        .frame(height: 36)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.88))
                .overlay(RoundedRectangle(cornerRadius: 999, style: .circular).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        )
        .shadow(color: Color.black.opacity(0.45), radius: 12, y: 6)
    }
}

private struct FridayMarkFlightView: View {
    let current: CGRect
    let trail: [CGRect]
    let bounds: CGRect
    let accent: Color

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(trail.enumerated()), id: \.offset) { idx, rect in
                let alpha = max(0.06, 0.34 - Double(idx) * 0.055)
                let size = max(12, min(rect.width, rect.height) * 0.72)
                Circle()
                    .fill(accent.opacity(alpha))
                    .frame(width: size, height: size)
                    .blur(radius: 6 + CGFloat(idx) * 1.5)
                    .position(
                        x: rect.midX - bounds.minX,
                        y: bounds.maxY - rect.midY
                    )
            }

            FridayBrandMark(
                color: accent,
                size: max(20, min(current.width, current.height)),
                blinking: false,
                glowing: true
            )
            .position(
                x: current.midX - bounds.minX,
                y: bounds.maxY - current.midY
            )
        }
        .frame(width: bounds.width, height: bounds.height)
        .background(Color.clear)
    }
}
