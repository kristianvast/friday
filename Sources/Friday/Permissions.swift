import AppKit
import ApplicationServices
import AVFoundation
import EventKit
import ScreenCaptureKit

@MainActor
final class Permissions: ObservableObject {
    static let shared = Permissions()

    enum Kind: String, CaseIterable {
        case microphone, screen, accessibility

        var title: String {
            switch self {
            case .microphone: return "Microphone"
            case .screen: return "Screen Recording"
            case .accessibility: return "Accessibility"
            }
        }

        var settings: URL {
            let pane = switch self {
            case .microphone: "Microphone"
            case .screen: "ScreenCapture"
            case .accessibility: "Accessibility"
            }
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!
        }
    }

    enum State: String { case granted, restart, missing }

    @Published private(set) var states: [Kind: State] = [:]
    var changed: (Kind, State) -> Void = { _, _ in }
    var keepPolling = false {
        didSet {
            if keepPolling { ensurePolling() }
            else if missing.isEmpty { stopPolling() }
        }
    }
    private var polling: Task<Void, Never>?
    private var refreshing = false
    private var needsRefresh = false

    init(watchActivation: Bool = true) {
        guard watchActivation else { return }
        let notifications: [(NotificationCenter, Notification.Name)] = [
            (NotificationCenter.default, NSApplication.didBecomeActiveNotification),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification),
        ]
        for (center, name) in notifications {
            _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.keepPolling || !self.missing.isEmpty else { return }
                    await self.refresh()
                }
            }
        }
    }

    subscript(kind: Kind) -> State { states[kind] ?? .missing }
    var missing: [Kind] { Kind.allCases.filter { self[$0] != .granted } }

    func refresh() async {
        if refreshing {
            needsRefresh = true
            return
        }
        refreshing = true
        defer { refreshing = false }
        repeat {
            needsRefresh = false
            let screen = await Self.screen(probe: !Onboarding.shared.beforePermissions)
            set(.microphone, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? .granted : .missing)
            if let screen { set(.screen, screen) }
            set(.accessibility, Computer.isTrusted ? .granted : .missing)
        } while needsRefresh
        if missing.isEmpty && !keepPolling {
            stopPolling()
        } else {
            ensurePolling()
        }
    }

    private func ensurePolling() {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                let delay: Duration = self?.keepPolling == true ? .seconds(1) : .seconds(2)
                do { try await Task.sleep(for: delay) } catch { return }
                guard let self else { return }
                await self.refresh()
            }
        }
    }

    private func stopPolling() {
        polling?.cancel()
        polling = nil
    }

    func failed(_ kind: Kind) async {
        let before = self[kind]
        await refresh()
        if self[kind] == before, before != .granted { changed(kind, before) }
    }

    func request(_ kind: Kind) {
        switch kind {
        case .microphone:
            if register(.microphone) { NSWorkspace.shared.open(kind.settings) }
        case .screen:
            CGRequestScreenCaptureAccess()
            Task {
                _ = try? await withDeadline(seconds: 1) {
                    _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    return true
                }
                try? await Task.sleep(for: .milliseconds(350))
                NSWorkspace.shared.open(kind.settings)
                await refresh()
            }
        case .accessibility:
            _ = register(.accessibility)
            Task {
                try? await Task.sleep(for: .milliseconds(250))
                NSWorkspace.shared.open(kind.settings)
                await refresh()
            }
        }
    }

    @discardableResult func register(_ kind: Kind) -> Bool {
        switch kind {
        case .microphone:
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return true }
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                Task { @MainActor in await Permissions.shared.refresh() }
            }
            return false
        case .screen:
            CGRequestScreenCaptureAccess()
            Task.detached {
                _ = try? await withDeadline(seconds: 1) {
                    _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    return true
                }
            }
        case .accessibility:
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }
        return true
    }

    private func set(_ kind: Kind, _ state: State) {
        guard states[kind] != state else { return }
        states[kind] = state
        changed(kind, state)
    }

    enum ScreenProbe: Equatable { case granted, emptyDisplays, failed }

    nonisolated static var screenAvailable: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true else { return false }
        return CGDisplayIsAsleep(CGMainDisplayID()) == 0
    }

    nonisolated static func resolveScreenState(sck: ScreenProbe, preflight: Bool, windowTitlesVisible: Bool, screenAvailable: Bool = true) -> State? {
        guard screenAvailable else { return nil }
        if sck == .emptyDisplays && preflight { return nil }
        let sckWorks = sck == .granted
        if sckWorks && preflight { return .granted }
        if sckWorks || preflight || windowTitlesVisible { return .restart }
        return .missing
    }

    /// The capture probe makes macOS ask for Screen Recording, so before onboarding's permission step only the preflight runs.
    private nonisolated static func screen(probe: Bool) async -> State? {
        guard screenAvailable else { return nil }
        let preflight = Screen.hasPermission
        guard probe else { return preflight ? .granted : .missing }
        let sck: ScreenProbe = (try? await withDeadline(seconds: 3) {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return content.displays.isEmpty ? ScreenProbe.emptyDisplays : .granted
        }) ?? .failed
        guard screenAvailable else { return nil }
        let titles = (sck == .granted && preflight) ? false : grantedSinceLaunch
        return resolveScreenState(sck: sck, preflight: preflight, windowTitlesVisible: titles)
    }

    // This process keeps the answer it got at launch; other apps' window titles show up as soon as the grant exists.
    private nonisolated static var grantedSinceLaunch: Bool {
        let selfPID = getpid()
        let windows = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        return windows?.contains { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? Int32, owner != selfPID,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let name = window[kCGWindowName as String] as? String else { return false }
            return !name.isEmpty
        } ?? false
    }

    /// Permissions extensions name in their store listing (`permissions`): `system_audio`, `calendar`, `input_monitoring`, `automation:<bundle id>`.
    nonisolated static func declaredGranted(_ id: String) -> Bool {
        switch id {
        case "calendar": return EKEventStore.authorizationStatus(for: .event) == .fullAccess
        case "input_monitoring": return CGPreflightListenEventAccess()
        default: return automationTarget(id).map { automate($0, ask: false) == noErr } ?? false
        }
    }

    static func requestDeclared(_ id: String) async {
        switch id {
        case "system_audio":
            if #available(macOS 14.2, *) {
                let audio = SystemAudio()
                try? audio.start()
                audio.stop()
            }
        case "calendar": _ = try? await EKEventStore().requestFullAccessToEvents()
        case "input_monitoring": CGRequestListenEventAccess()
        default:
            guard let bundle = automationTarget(id) else { return }
            _ = await Task.detached { automate(bundle, ask: true) }.value
        }
    }

    nonisolated static func automationTarget(_ id: String) -> String? {
        id.hasPrefix("automation:") ? String(id.dropFirst("automation:".count)) : nil
    }

    private nonisolated static func automate(_ bundle: String, ask: Bool) -> OSStatus {
        var target = AEAddressDesc()
        let made = bundle.withCString { AECreateDesc(DescType(typeApplicationBundleID), $0, strlen($0), &target) }
        guard made == noErr else { return OSStatus(made) }
        defer { AEDisposeDesc(&target) }
        return AEDeterminePermissionToAutomateTarget(&target, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
    }

    static func selftest() async -> Bool {
        let permissions = Permissions(watchActivation: false)
        var seen: [Kind: State] = [:]
        permissions.changed = { seen[$0] = $1 }
        await permissions.refresh()
        permissions.stopPolling()
        for kind in Kind.allCases { print("\(kind.rawValue): \(permissions[kind].rawValue)") }
        let captured = (try? await Screen.capture()) != nil
        print("screen capture works: \(captured)")
        let truthful = (permissions[.screen] == .granted) == captured && seen == permissions.states
        let matrix =
            resolveScreenState(sck: .granted, preflight: true, windowTitlesVisible: false) == .granted &&
            resolveScreenState(sck: .failed, preflight: true, windowTitlesVisible: false) == .restart &&
            resolveScreenState(sck: .failed, preflight: false, windowTitlesVisible: true) == .restart &&
            resolveScreenState(sck: .granted, preflight: false, windowTitlesVisible: false) == .restart &&
            resolveScreenState(sck: .failed, preflight: false, windowTitlesVisible: false) == .missing &&
            resolveScreenState(sck: .emptyDisplays, preflight: true, windowTitlesVisible: false) == nil &&
            resolveScreenState(sck: .emptyDisplays, preflight: false, windowTitlesVisible: false) == .missing &&
            resolveScreenState(sck: .failed, preflight: true, windowTitlesVisible: false, screenAvailable: false) == nil

        let now = Date()
        let restartGuard =
            AppDelegate.shouldAutoRestart(now: now, lastRestart: nil) &&
            !AppDelegate.shouldAutoRestart(now: now, lastRestart: now.addingTimeInterval(-10)) &&
            AppDelegate.shouldAutoRestart(now: now, lastRestart: now.addingTimeInterval(-61))

        let responses: [JSON] = [["name": "click", "response": ["status": "ok"]], ["name": "look_at_screen", "response": ["status": "ok"]]]
        let blind = Agent.withoutScreen(responses)
        let last = blind.last?["response"] as? JSON
        let told = last?["status"] as? String == "error" && last?["screen"] != nil
            && (blind.first?["response"] as? JSON)?["status"] as? String == "ok"
        let action = Agent.withoutScreen([responses[0]]).last?["response"] as? JSON
        let kept = action?["status"] as? String == "ok" && action?["screen"] != nil

        let account = Account.selftest()
        print("truthful: \(truthful), matrix: \(matrix), restart guard: \(restartGuard), model told: \(told && kept), account file: \(account)")
        return truthful && matrix && restartGuard && told && kept && account
    }
}
