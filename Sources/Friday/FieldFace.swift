import AppKit
import ApplicationServices
import Combine
import FridayChat
import FridayUI
import SwiftUI

@MainActor final class FieldFace {
    static let shared = FieldFace()
    static let enabledKey = "friday.face.besideFields"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    struct Target {
        let bundleID: String
        let appName: String
        let isOwnProcess: Bool
        let role: String
        let subrole: String
        let label: String
        let webHost: String?
        let inWebArea: Bool
    }

    final class Model: ObservableObject {
        @Published var inputs = FaceInputs(phase: .idle, awake: true, startAwake: true)
        var center = CGPoint.zero
        var target: CGPoint?
    }

    nonisolated private static let chatApps: Set<String> = [
        "com.apple.mobilesms",
        "net.whatsapp.whatsapp", "desktop.whatsapp",
        "com.tinyspeck.slackmacgap",
        "com.hnc.discord", "com.hnc.discordptb", "com.hnc.discordcanary",
        "ru.keepcoder.telegram", "org.telegram.desktop",
        "org.whispersystems.signal-desktop",
        "com.microsoft.teams", "com.microsoft.teams2",
        "com.facebook.archon", "com.facebook.archon.developerid",
        "im.beeper.desktop", "com.automattic.beeper.desktop",
        "us.zoom.xos",
        "im.riot.app", "org.zulip.zulip-electron", "mattermost.desktop",
        "com.tencent.xinwechat", "jp.naver.line.mac", "com.viber.osx", "com.kakao.kakaotalkmac"
    ]

    nonisolated private static let mailApps: Set<String> = [
        "com.apple.mail",
        "com.microsoft.outlook",
        "com.superhuman.superhuman",
        "com.readdle.smartemail-mac", "com.readdle.sparkdesktop",
        "com.postbox-inc.postbox", "org.mozilla.thunderbird",
        "com.freron.mailmate", "com.mimestream.mimestream",
        "com.hey.app.desktop", "ch.protonmail.desktop"
    ]

    nonisolated private static let browserApps: Set<String> = [
        "com.google.chrome", "com.google.chrome.canary", "com.google.chrome.beta", "org.chromium.chromium",
        "com.apple.safari", "com.apple.safaritechnologypreview",
        "company.thebrowser.browser", "company.thebrowser.dia",
        "com.brave.browser", "com.microsoft.edgemac", "org.mozilla.firefox",
        "app.zen-browser.zen", "com.operasoftware.opera", "com.vivaldi.vivaldi",
        "com.kagi.kagimacos", "com.officecommun.search"
    ]

    nonisolated private static let webmailHosts: Set<String> = [
        "mail.google.com", "outlook.live.com", "outlook.office.com", "outlook.office365.com",
        "mail.proton.me", "fastmail.com", "app.hey.com", "mail.yahoo.com"
    ]

    nonisolated private static let webChatHosts: Set<String> = [
        "web.whatsapp.com", "slack.com", "discord.com", "web.telegram.org",
        "messenger.com", "teams.microsoft.com", "teams.live.com",
        "chat.google.com", "messages.google.com", "app.element.io", "app.beeper.com",
        "chatgpt.com", "chat.openai.com", "claude.ai", "gemini.google.com",
        "perplexity.ai", "grok.com", "chat.deepseek.com", "chat.mistral.ai",
        "poe.com", "aistudio.google.com",
        "x.com", "twitter.com", "instagram.com", "linkedin.com",
        "facebook.com", "bsky.app", "threads.net"
    ]

    nonisolated private static let composerPrefixes = [
        "message ", "melding ", "opprett melding", "reply ", "svar ",
        "write a message", "type a message", "send a message", "skriv en melding", "meldingstekst"
    ]

    nonisolated private static let chatLabelMarkers = [
        "message", "melding", "meldingstekst", "chat", "reply", "svar",
        "imessage", "tekstmelding", "ask chatgpt", "ask anything", "ask claude",
        "forespørsel", "skriv en melding", "write a message", "send a message",
        "type a message", "compose message", "opprett melding"
    ]

    nonisolated private static let excludedLabelTokens = [
        "search", "søk", "find", "filter", "jump to", "gå til", "quick switcher",
        "address", "adresse", "terminal", "navn, nummer", "name, number",
        "e-post eller telefon", "email or phone", "username", "brukernavn",
        "password", "passord", "subject", "emne"
    ]

    nonisolated private static let recipientLabels: Set<String> = [
        "to", "to:", "til", "til:", "cc", "cc:", "bcc", "bcc:", "kopi", "kopi:", "blindkopi", "blindkopi:"
    ]

    private let size = CGSize(width: 28, height: 18)
    private let model = Model()
    private var panel: NSPanel?
    private var state: AppState?
    private var timer: Timer?
    private var keys: Any?
    private var lastKey = Date.distantPast
    private var caret: CGPoint?
    private var cachedCheck: (el: AXUIElement, allowed: Bool, at: Date)?

    func start(state: AppState) {
        self.state = state
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { _ in
            MainActor.assumeIsolated { FieldFace.shared.tick() }
        }
        keys = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection([.command, .control]).isEmpty else { return }
            MainActor.assumeIsolated {
                FieldFace.shared.lastKey = Date()
                FieldFace.shared.tick()
            }
        }
    }

    private func tick() {
        let overlay = Writer.shared.overlay
        guard Self.enabled, !overlay.busy else { return hide() }
        if let bar = overlay.editorFrame {
            caret = CGPoint(x: bar.minX + 40, y: bar.midY)
            let recording = overlay.micLevel
            show(beside: bar, inputs: FaceInputs(phase: recording == nil ? .idle : .listening,
                                                 micLevel: recording ?? 0, awake: true, startAwake: true))
            return
        }
        guard let el = Writer.shared.focused(), !el.secure, isAllowed(el) else { return hide() }
        let field = el.frame
        guard field.width > 0, field.height > 0 else { return hide() }
        let anchor = el.anchor
        caret = anchor == field ? nil : CGPoint(x: anchor.maxX, y: anchor.midY)
        show(beside: field, inputs: inputs())
    }

    private func isAllowed(_ el: AXUIElement) -> Bool {
        let now = Date()
        if let cached = cachedCheck, CFEqual(cached.el, el), now.timeIntervalSince(cached.at) < 1.0 {
            return cached.allowed
        }
        let allowed = target(for: el).map(Self.allows) ?? false
        cachedCheck = (el, allowed, now)
        return allowed
    }

    private func target(for el: AXUIElement) -> Target? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(el, &pid) == .success else { return nil }
        let isOwn = pid == getpid()
        let app = isOwn ? nil : NSRunningApplication(processIdentifier: pid)
        let bundleID = (app?.bundleIdentifier ?? "").lowercased()
        let appName = app?.localizedName ?? ""
        let role = el.read(kAXRoleAttribute, as: String.self) ?? ""
        let subrole = el.read(kAXSubroleAttribute, as: String.self) ?? ""
        let label = [kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue", "AXHelp"]
            .compactMap { el.read($0, as: String.self) }
            .joined(separator: " ")
        let web = Self.isBrowser(bundleID: bundleID, appName: appName)
            ? Self.webAreaInfo(for: el)
            : (inWebArea: false, host: nil)
        return Target(
            bundleID: bundleID,
            appName: appName,
            isOwnProcess: isOwn,
            role: role,
            subrole: subrole,
            label: label,
            webHost: web.host,
            inWebArea: web.inWebArea
        )
    }

    private static func webAreaInfo(for el: AXUIElement) -> (inWebArea: Bool, host: String?) {
        var current: AXUIElement? = el
        for _ in 0..<25 {
            guard let node = current else { break }
            if node.read(kAXRoleAttribute, as: String.self) == "AXWebArea" {
                let raw = node.read("AXURL", as: URL.self)?.absoluteString
                    ?? node.read("AXURL", as: String.self)
                let host = raw.flatMap { URLComponents(string: $0)?.host?.lowercased() }
                return (true, host)
            }
            current = node.parent
        }
        return (false, nil)
    }

    nonisolated static func allows(_ target: Target) -> Bool {
        if target.isOwnProcess { return false }
        let id = target.bundleID.lowercased()
        let name = target.appName.lowercased()
        if id == FridayAgents.bundleID || id.hasPrefix("com.kristianvastveit.friday")
            || ["friday", "friday chat", "friday agents chat"].contains(name) {
            return false
        }
        if Capture.terminalApps.contains(id) { return false }
        if target.role == "AXSearchField" || target.subrole == "AXSearchField" || target.role == "AXComboBox" {
            return false
        }
        let label = normalize(target.label)
        if isExcludedLabel(label) { return false }

        if chatApps.contains(id) {
            return true
        }
        if mailApps.contains(id) {
            return target.role != "AXTextField"
        }
        if isBrowser(bundleID: id, appName: name) {
            guard target.inWebArea else { return false }
            let multiline = target.role != "AXTextField"
            if let host = target.webHost?.lowercased(), !host.isEmpty {
                if matchesHost(host, in: webmailHosts) { return multiline }
                if matchesHost(host, in: webChatHosts) { return multiline || isChatLabel(label) }
            }
            return multiline && isChatLabel(label)
        }
        return false
    }

    nonisolated private static func isBrowser(bundleID: String, appName: String) -> Bool {
        if browserApps.contains(bundleID) { return true }
        let key = "\(bundleID) \(appName)"
        return ["chrome", "chromium", "safari", "firefox", "browser"].contains { key.contains($0) }
    }

    nonisolated private static func matchesHost(_ host: String, in hosts: Set<String>) -> Bool {
        hosts.contains(host) || hosts.contains { host.hasSuffix("." + $0) }
    }

    nonisolated private static func normalize(_ raw: String) -> String {
        raw.unicodeScalars
            .filter { !CharacterSet(charactersIn: "\u{200E}\u{200F}\u{200B}\u{FEFF}").contains($0) }
            .map(String.init).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    nonisolated private static func isExcludedLabel(_ label: String) -> Bool {
        guard !label.isEmpty else { return false }
        if composerPrefixes.contains(where: { label.hasPrefix($0) }) { return false }
        if recipientLabels.contains(label) || recipientLabels.contains(where: { $0.hasSuffix(":") && label.hasPrefix($0) }) {
            return true
        }
        return excludedLabelTokens.contains(where: { label.contains($0) })
    }

    nonisolated private static func isChatLabel(_ label: String) -> Bool {
        guard !label.isEmpty else { return false }
        return chatLabelMarkers.contains(where: { label.contains($0) })
    }

    private func inputs() -> FaceInputs {
        if let state, state.phase != .idle {
            return FaceInputs(phase: state.phase.facePhase, micClosed: state.micClosed,
                              micLevel: state.micLevel, outLevel: state.outLevel, awake: true, startAwake: true)
        }
        let sinceKey = Date().timeIntervalSince(lastKey)
        guard sinceKey < 1.5 else { return FaceInputs(phase: .idle, awake: true, startAwake: true) }
        return FaceInputs(phase: .speaking, outLevel: sinceKey < 0.12 ? 0.7 : 0, awake: true, startAwake: true)
    }

    private func show(beside rect: CGRect, inputs: FaceInputs) {
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: rect.minX, y: rect.midY)) }?.visibleFrame
            ?? NSScreen.main?.visibleFrame ?? .zero
        let line = min(rect.height, 30)
        let origin = CGPoint(x: max(screen.minX + 2, rect.minX - size.width - 5),
                             y: rect.maxY - line / 2 - size.height / 2)
        let panel = self.panel ?? makePanel()
        let typing = Date().timeIntervalSince(lastKey) < 1.5 || Writer.shared.overlay.editorFrame != nil
        model.target = typing ? caret : nil
        model.center = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        if model.inputs != inputs { model.inputs = inputs }
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible {
            panel.alphaValue = 0; panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = 1 }
        }
    }

    private func hide() {
        caret = nil
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false; panel.hasShadow = false; panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let face = NSHostingView(rootView: FieldFaceView(model: model))
        face.wantsLayer = true
        face.layer?.backgroundColor = NSColor.clear.cgColor
        face.frame = CGRect(origin: .zero, size: size)
        panel.contentView = face
        self.panel = panel
        return panel
    }

    nonisolated static func selftest() -> Bool {
        let cases: [(String, Target, Bool)] = [
            ("Messages composer", Target(bundleID: "com.apple.MobileSMS", appName: "Meldinger", isOwnProcess: false, role: "AXTextField", subrole: "", label: "Melding Alex iMessage", webHost: nil, inWebArea: false), true),
            ("Messages search", Target(bundleID: "com.apple.MobileSMS", appName: "Meldinger", isOwnProcess: false, role: "AXTextField", subrole: "", label: "Søk", webHost: nil, inWebArea: false), false),
            ("Messages To field", Target(bundleID: "com.apple.MobileSMS", appName: "Meldinger", isOwnProcess: false, role: "AXTextField", subrole: "", label: "Til:", webHost: nil, inWebArea: false), false),
            ("WhatsApp composer", Target(bundleID: "net.whatsapp.WhatsApp", appName: "WhatsApp", isOwnProcess: false, role: "AXTextArea", subrole: "", label: "\u{200E}Opprett melding", webHost: nil, inWebArea: false), true),
            ("WhatsApp contact search", Target(bundleID: "net.whatsapp.WhatsApp", appName: "WhatsApp", isOwnProcess: false, role: "AXTextField", subrole: "", label: "\u{200E}Navn, nummer, @brukernavn", webHost: nil, inWebArea: false), false),
            ("Slack #search-team composer", Target(bundleID: "com.tinyspeck.slackmacgap", appName: "Slack", isOwnProcess: false, role: "AXTextArea", subrole: "", label: "Message #search-team", webHost: nil, inWebArea: false), true),
            ("Slack search", Target(bundleID: "com.tinyspeck.slackmacgap", appName: "Slack", isOwnProcess: false, role: "AXTextField", subrole: "", label: "Search workspace", webHost: nil, inWebArea: false), false),
            ("Mail compose body", Target(bundleID: "com.apple.mail", appName: "Mail", isOwnProcess: false, role: "AXWebArea", subrole: "", label: "", webHost: nil, inWebArea: false), true),
            ("Mail recipient field", Target(bundleID: "com.apple.mail", appName: "Mail", isOwnProcess: false, role: "AXTextField", subrole: "", label: "bruker@example.com", webHost: nil, inWebArea: false), false),
            ("Gmail compose body", Target(bundleID: "com.google.Chrome", appName: "Google Chrome", isOwnProcess: false, role: "AXTextArea", subrole: "", label: "Meldingstekst", webHost: "mail.google.com", inWebArea: true), true),
            ("Gmail search", Target(bundleID: "com.google.Chrome", appName: "Google Chrome", isOwnProcess: false, role: "AXTextField", subrole: "", label: "Søk i e-post", webHost: "mail.google.com", inWebArea: true), false),
            ("Chrome address bar", Target(bundleID: "com.google.Chrome", appName: "Google Chrome", isOwnProcess: false, role: "AXTextField", subrole: "", label: "Adresse- og søkefelt", webHost: nil, inWebArea: false), false),
            ("Google search textarea", Target(bundleID: "com.google.Chrome", appName: "Google Chrome", isOwnProcess: false, role: "AXTextArea", subrole: "", label: "Søk", webHost: "www.google.com", inWebArea: true), false),
            ("Reddit search textarea", Target(bundleID: "com.google.Chrome", appName: "Google Chrome", isOwnProcess: false, role: "AXTextArea", subrole: "", label: "Search Reddit", webHost: "www.reddit.com", inWebArea: true), false),
            ("ChatGPT prompt", Target(bundleID: "com.google.Chrome", appName: "Google Chrome", isOwnProcess: false, role: "AXTextArea", subrole: "", label: "Ask ChatGPT", webHost: "chatgpt.com", inWebArea: true), true),
            ("Gemini prompt", Target(bundleID: "com.google.Chrome", appName: "Google Chrome", isOwnProcess: false, role: "AXTextArea", subrole: "", label: "Skriv inn en forespørsel til Gemini", webHost: "gemini.google.com", inWebArea: true), true),
            ("Web terminal", Target(bundleID: "com.google.Chrome", appName: "Google Chrome", isOwnProcess: false, role: "AXTextField", subrole: "", label: "Terminal input", webHost: "ssh.vastveit.dev", inWebArea: true), false),
            ("Friday own window", Target(bundleID: "com.kristianvastveit.friday", appName: "Friday", isOwnProcess: true, role: "AXTextArea", subrole: "", label: "Message", webHost: nil, inWebArea: false), false),
            ("Friday Agents Chat", Target(bundleID: "com.kristianvastveit.friday.complex", appName: "Friday Agents Chat", isOwnProcess: false, role: "AXTextArea", subrole: "", label: "Message Ask anything.", webHost: nil, inWebArea: false), false),
            ("Ghostty terminal", Target(bundleID: "com.mitchellh.ghostty", appName: "Ghostty", isOwnProcess: false, role: "AXTextArea", subrole: "", label: "Terminal content area", webHost: nil, inWebArea: false), false),
            ("Notes", Target(bundleID: "com.apple.Notes", appName: "Notater", isOwnProcess: false, role: "AXTextArea", subrole: "", label: "", webHost: nil, inWebArea: false), false),
            ("Xcode", Target(bundleID: "com.apple.dt.Xcode", appName: "Xcode", isOwnProcess: false, role: "AXTextArea", subrole: "", label: "", webHost: nil, inWebArea: false), false),
        ]
        var ok = true
        for (name, target, expected) in cases {
            let actual = allows(target)
            if actual != expected {
                print("field-face selftest failed: \(name) expected \(expected), got \(actual)")
                ok = false
            }
        }
        return ok
    }
}

private struct FieldFaceView: View {
    @ObservedObject var model: FieldFace.Model
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(FaceSettings.colorKey) private var colorRaw = EyeColor.white.rawValue

    private var isLight: Bool { colorScheme == .light }
    private var darkEyes: Bool { isLight && colorRaw == EyeColor.white.rawValue }

    var body: some View {
        ZStack {
            Capsule()
                .fill((isLight ? Color.white : Color.black).opacity(0.12))
            Capsule()
                .strokeBorder((isLight ? Color.black : Color.white).opacity(0.08), lineWidth: 0.5)
            FridayFace(
                inputs: model.inputs,
                isLight: isLight,
                gaze: { _ in look(at: model.target ?? NSEvent.mouseLocation) }
            )
            .padding(.horizontal, 2)
            .padding(.vertical, 1)
            .shadow(color: (darkEyes ? Color.white : Color.black).opacity(0.35), radius: 1.2, y: 0.4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func look(at point: CGPoint) -> CGPoint {
        let dx = point.x - model.center.x, dy = model.center.y - point.y
        let distance = max(1, hypot(dx, dy)), reach = min(1, distance / 180)
        return CGPoint(x: dx / distance * reach, y: dy / distance * reach)
    }
}
