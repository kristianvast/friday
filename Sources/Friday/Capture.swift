import AppKit
import ApplicationServices
import CryptoKit

final class Capture: @unchecked Sendable {
    static let shared = Capture()

    struct Reading: Equatable {
        let app: String, title: String, url: String, domain: String, content: String
        let focusRole: String, focusName: String
        var fingerprint: String {
            SHA256.hash(data: encodeJSON([app, title, url, domain, content])).map { String(format: "%02x", $0) }.joined()
        }
    }

    private struct Settings: Codable {
        var ignored: [String] = []
        var pausedUntil: Date?
    }

    private let queue = DispatchQueue(label: "friday.capture", qos: .utility)
    private let lock = NSLock()
    private let settingsFile = Config.home.appendingPathComponent("capture.json")
    private var settings: Settings
    private var timer: DispatchSourceTimer?
    private var generation = 0
    private var previous: (Reading, Date)?
    private var testFixture: String?
    private var tickAfter = Date.distantPast

    private init() {
        settings = (try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: settingsFile))) ?? Settings()
    }

    var paused: Bool { lock.withLock { (settings.pausedUntil ?? .distantPast) > Date() } }

    var ignoreList: [String] {
        get { lock.withLock { settings.ignored } }
        set {
            lock.withLock {
                settings.ignored = newValue.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                saveSettings()
            }
        }
    }

    func pause(minutes: Int?) {
        lock.withLock {
            settings.pausedUntil = minutes.map { Date().addingTimeInterval(Double(max(0, $0)) * 60) } ?? .distantFuture
            saveSettings()
        }
    }

    private func saveSettings() {
        generation += 1
        previous = nil
        do { try JSONEncoder().encode(settings).write(to: settingsFile, options: .atomic) }
        catch { Log.write("Could not persist capture settings") }
    }

    func start() { start(testFixture: nil) }

    private func start(testFixture: String?) {
        lock.withLock {
            guard timer == nil else { return }
            self.testFixture = testFixture
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now(), repeating: .seconds(testFixture == nil ? 6 : 1), leeway: .milliseconds(400))
            source.setEventHandler { [weak self] in self?.sample() }
            timer = source
            source.resume()
        }
    }

    func stop() {
        lock.withLock {
            timer?.cancel()
            timer = nil
            generation += 1
            previous = nil
        }
    }

    private func sample() {
        let now = Date()
        let state: (Int, [String], String?)? = lock.withLock {
            guard timer != nil, (settings.pausedUntil ?? .distantPast) <= now else { return nil }
            if testFixture == nil, now >= tickAfter {
                tickAfter = now.addingTimeInterval(60)
                Task(priority: .utility) {
                    await Chronicle.tick()
                    ActivityStore.shared.prune()
                }
            }
            return (generation, settings.ignored, testFixture)
        }
        guard let (version, ignored, testFixture) = state else { return }
        let reading = Self.read(ignoring: ignored, testFixture: testFixture)
        lock.withLock {
            guard timer != nil, version == generation else { return }
            guard let reading, Self.unlocked else { previous = nil; return }
            let since = previous.flatMap { old, date -> Date? in
                guard old.app == reading.app, old.domain == reading.domain, old.title == reading.title,
                      old.url == reading.url, (0...9).contains(now.timeIntervalSince(date)) else { return nil }
                return date
            }
            ActivityStore.shared.record(app: reading.app, title: reading.title, url: reading.url, domain: reading.domain,
                                        content: reading.content, focusRole: reading.focusRole, focusName: reading.focusName,
                                        fingerprint: reading.fingerprint, at: now, since: since,
                                        sameContent: previous?.0 == reading)
            previous = (reading, now)
        }
    }

    static func front() -> Reading? {
        shared.paused ? nil : read(ignoring: shared.ignoreList, testFixture: nil)
    }

    private static var unlocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? JSON,
              session[kCGSessionOnConsoleKey as String] as? Bool == true else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool != true
    }

    private static let meetingApps: Set<String> = [
        "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2", "com.apple.facetime",
        "com.cisco.webexmeetingsapp", "com.google.meet", "com.apple.tv", "com.apple.quicktimeplayerx",
        "org.videolan.vlc", "com.colliderli.iina"
    ]
    private static let passwordApps = ["1password", "bitwarden", "keychain", "lastpass", "dashlane", "keepass",
                                       "protonpass", "proton pass", "com.apple.passwords", "enpass", "keeper password"]
    static let terminalApps: Set<String> = [
        "com.mitchellh.ghostty", "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper"
    ]
    private static let browserNames = ["chrome", "chromium", "safari", "firefox", "brave", "edge", "opera",
                                       "vivaldi", "browser", "waterfox", "duckduckgo"]
    private static let sensitive = try! NSRegularExpression(pattern: #"(?i)\b(?:incognito|inkognito|inprivate|private (?:browsing|window)|sign[\s_-]*in|log[\s_-]*in|log[\s_-]*on|auth(?:enticate|entication)?|oauth2?|sso|passwords?|passcode|checkout|payments?|wallet|online[\s_-]*banking)\b"#)
    private static let finance = try! NSRegularExpression(pattern: #"(?i)(?:bank|creditunion|paypal|stripe|venmo|klarna|affirm|mastercard|visa\.|amex|americanexpress|chase\.|fidelity|schwab|citi\.|capitalone|wellsfargo|discover\.|dnb\.|nordea|sparebank|wise\.|revolut|adyen|cash\.app|applecash|squareup|zellepay|vipps|coinbase|robinhood|bnymellon|barclays|sofi\.|santander|hsbc|monzo|lloyds|natwest|starling)"#)

    private static func read(ignoring ignored: [String], testFixture: String?) -> Reading? {
        guard Computer.isTrusted, unlocked, let front = NSWorkspace.shared.frontmostApplication,
              front.activationPolicy == .regular, front.processIdentifier != getpid(),
              let name = front.localizedName, let id = front.bundleIdentifier?.lowercased(),
              testFixture == nil || ["com.apple.textedit", "com.apple.finder"].contains(id) else { return nil }
        let appKey = "\(id) \(name.lowercased())"
        guard !passwordApps.contains(where: appKey.contains),
              !ignored.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame || $0.caseInsensitiveCompare(name) == .orderedSame })
        else { return nil }
        if testFixture == nil,
           CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: UInt32.max)!) > 300 {
            guard meetingApps.contains(id), Screen.displayKeptAwake else { return nil }
        }
        let application = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.25)
        guard let window = element(application, kAXFocusedWindowAttribute) else { return nil }
        let rawTitle = attribute(window, kAXTitleAttribute) as? String ?? ""
        if let testFixture, !rawTitle.hasPrefix(testFixture) { return nil }
        let focus = element(application, kAXFocusedUIElementAttribute)
        let role = focus.flatMap { attribute($0, kAXRoleAttribute) as? String } ?? ""
        let subrole = focus.flatMap { attribute($0, kAXSubroleAttribute) as? String } ?? ""
        let label = focus.map { node in
            [kAXTitleAttribute, kAXDescriptionAttribute, "AXHelp", "AXPlaceholderValue"]
                .compactMap { attribute(node, $0) as? String }.joined(separator: " ")
        } ?? ""
        guard !role.localizedCaseInsensitiveContains("secure"), !subrole.localizedCaseInsensitiveContains("secure"),
              !matches(sensitive, "\(rawTitle) \(label)") else { return nil }
        var url = ""; var domain = ""; var content = ""
        if browserNames.contains(where: appKey.contains) {
            guard id == "com.google.chrome" else { return nil }
            let chrome = chromeWindow(window)
            guard !chrome.isPrivate, let address = chromeAddress(title: rawTitle) ?? chrome.address,
                  let safe = safeAddress(address, ignoring: ignored) else { return nil }
            (url, domain) = safe
            content = chrome.page.map(windowText) ?? ""
        } else {
            if let document = attribute(window, kAXDocumentAttribute) as? String,
               let scheme = URLComponents(string: document)?.scheme?.lowercased(), scheme != "file" {
                guard let safe = safeAddress(document, ignoring: ignored) else { return nil }
                (url, domain) = safe
            }
            content = windowText(window)
            if terminalApps.contains(id) { content = String(content.suffix(4000)) }
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front.processIdentifier,
              let current = element(application, kAXFocusedWindowAttribute), CFEqual(window, current),
              (attribute(current, kAXTitleAttribute) as? String ?? "") == rawTitle else { return nil }
        return Reading(app: clean(name, limit: 200), title: clean(rawTitle, limit: 500),
                       url: clean(url, limit: 1500), domain: clean(domain, limit: 300),
                       content: clean(content, limit: 12000), focusRole: clean(role, limit: 60),
                       focusName: clean(label, limit: 200))
    }

    private static func chromeWindow(_ window: AXUIElement) -> (address: String?, page: AXUIElement?, isPrivate: Bool) {
        var address: String?
        var page: AXUIElement?
        var queue = [window]
        var index = 0
        while index < queue.count, index < 800 {
            let node = queue[index]
            index += 1
            let role = attribute(node, kAXRoleAttribute) as? String ?? ""
            if role == "AXWebArea" {
                if page == nil {
                    page = node
                    let location = attribute(node, "AXURL")
                    if let link = (location as? URL)?.absoluteString ?? location as? String { address = link }
                }
                continue
            }
            if role.hasSuffix("Button") {
                let label = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { attribute(node, $0) as? String }.joined(separator: " ")
                if label.range(of: "incognito|inkognito", options: [.regularExpression, .caseInsensitive]) != nil {
                    return (nil, nil, true)
                }
            }
            if address == nil, role == "AXTextField",
               let value = (attribute(node, kAXValueAttribute) as? String)?.trimmingCharacters(in: .whitespaces),
               !value.isEmpty, !value.contains(" ") {
                let full = value.contains("://") ? value : "https://" + value
                if URLComponents(string: full)?.host?.contains(".") == true { address = full }
            }
            if let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] { queue.append(contentsOf: children.prefix(120)) }
        }
        return (address, page, false)
    }

    private static func windowText(_ window: AXUIElement) -> String {
        var lines: [String] = []
        var seen = Set<String>()
        var length = 0
        var visited = 0
        var stack = [window]
        let deadline = Date().addingTimeInterval(0.4)
        while let node = stack.popLast(), visited < 1200, length < 12000, Date() < deadline {
            visited += 1
            let role = attribute(node, kAXRoleAttribute) as? String ?? ""
            let subrole = attribute(node, kAXSubroleAttribute) as? String ?? ""
            if role.localizedCaseInsensitiveContains("secure") || subrole.localizedCaseInsensitiveContains("secure") { continue }
            for name in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute] {
                guard let text = (attribute(node, name) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      text.count > 1, seen.insert(text).inserted else { continue }
                lines.append(text)
                length += text.count + 1
            }
            if let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] {
                stack.append(contentsOf: children.prefix(300).reversed())
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(parent, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func chromeAddress(title: String) -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", """
            with timeout of 2 seconds
                tell application id "com.google.Chrome"
                    if (count windows) is 0 then return ""
                    if mode of front window is not "normal" then return ""
                    tell active tab of front window to return title & linefeed & URL
                end tell
            end timeout
            """]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        guard (try? process.run()) != nil else { return nil }
        guard finished.wait(timeout: .now() + 3) == .success else { process.terminate(); return nil }
        guard process.terminationStatus == 0,
              let reply = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) else { return nil }
        let fields = reply.trimmingCharacters(in: .newlines).split(separator: "\n")
        guard fields.count == 2, !fields[0].isEmpty,
              title == fields[0] || title == "\(fields[0]) - Google Chrome" else { return nil }
        return String(fields[1])
    }

    private static func safeAddress(_ raw: String, ignoring ignored: [String]) -> (String, String)? {
        let dots = CharacterSet(charactersIn: ".")
        guard var parts = URLComponents(string: raw), ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host?.lowercased().trimmingCharacters(in: dots),
              !host.isEmpty, parts.user == nil, parts.password == nil,
              !matches(sensitive, parts.string?.removingPercentEncoding ?? raw), !matches(finance, host),
              !ignored.contains(where: {
                  let key = $0.lowercased().trimmingCharacters(in: dots)
                  return host == key || host.hasSuffix("." + key)
              }) else { return nil }
        parts.query = nil
        parts.fragment = nil
        parts.path = maskSecrets(parts.path)
        parts.host = host
        return (parts.string ?? "", host)
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static let secrets = [
        #"(?s)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|\z)"#,
        #"\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b"#,
        #"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b"#,
        #"\b(?:gh[pousr]_|github_pat_)[A-Za-z0-9_]{10,}\b"#,
        #"\bxox[a-zA-Z0-9]*-[A-Za-z0-9-]{10,}\b"#,
        #"\bAIza[A-Za-z0-9_-]{35}\b"#,
        #"\bya29\.[A-Za-z0-9_.-]{10,}"#,
        #"\b[A-Z]{2}\d{2}(?:[ -]?[A-Z0-9]){11,30}\b"#,
        #"\b[0-9a-fA-F]{64}\b"# // AUDIT F2: bare 64-hex secrets (cloud-coding key, generic digests)
    ].map { try! NSRegularExpression(pattern: $0) }
    private static let cards = try! NSRegularExpression(pattern: #"(?<![0-9])(?:[0-9][ -]?){12,18}[0-9](?![0-9])"#)

    static func maskSecrets(_ text: String) -> String {
        var result = text
        for regex in secrets {
            result = regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                                    withTemplate: "[redacted]")
        }
        let original = result as NSString
        for match in cards.matches(in: result, range: NSRange(location: 0, length: original.length)).reversed() {
            let digits = original.substring(with: match.range).compactMap(\.wholeNumberValue)
            let total = digits.reversed().enumerated().reduce(0) { sum, pair in
                let value = pair.offset.isMultiple(of: 2) ? pair.element : pair.element * 2
                return sum + (value > 9 ? value - 9 : value)
            }
            if total.isMultiple(of: 10), let range = Range(match.range, in: result) {
                result.replaceSubrange(range, with: "[redacted]")
            }
        }
        return result
    }

    private static func clean(_ text: String, limit: Int) -> String {
        String(maskSecrets(text.replacingOccurrences(of: "\0", with: "")).prefix(limit))
    }

    @MainActor
    static func selftest() async -> Bool {
        guard Env.home != nil else {
            print("Capture selftest needs a scratch FRIDAY_HOME")
            return false
        }
        let samples = [
            "JWT eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJkdW1teSJ9.fakeSignature",
            "AWS AKIAABCDEFGHIJKLMNOP",
            "GitHub ghp_abcd1234efgh5678 github_pat_abcd1234efgh5678",
            "Slack xoxb-1234567890-sample",
            "Google AIza" + String(repeating: "A", count: 35) + " ya29.fakeToken123456",
            "Key -----BEGIN PRIVATE KEY-----\nfixture\n-----END PRIVATE KEY-----",
            "Card 4111 1111 1111 1111",
            "IBAN GB82 WEST 1234 5698 7654 32"
        ]
        let expected = ["JWT", "AWS", "GitHub", "Slack", "Google", "Key", "Card", "IBAN"]
        var maskingOK = true
        for (before, label) in zip(samples, expected) {
            let after = maskSecrets(before)
            print("mask before: \(before)\nmask after:  \(after)")
            let second = ["GitHub", "Google"].contains(label) ? " [redacted]" : ""
            maskingOK = maskingOK && after == "\(label) [redacted]\(second)"
        }
        let control = "Not a card: 4111 1111 1111 1112"
        print("mask control: \(maskSecrets(control))")
        maskingOK = maskingOK && maskSecrets(control) == control
        let fixtureName = "Friday Capture Fixture \(UUID().uuidString.prefix(8))"
        let readings = [
            Reading(app: "TextEdit", title: "\(fixtureName).txt", url: "", domain: "",
                    content: """
                        Capture verification with synthetic activity.
                        TODO: Audit the fixture snapshots tomorrow.
                        I committed to sending the capture verification report Friday.
                        """, focusRole: "AXTextArea", focusName: ""),
            Reading(app: "Finder", title: fixtureName, url: "", domain: "", content: "\(fixtureName).txt",
                    focusRole: "AXOutline", focusName: "")
        ]
        let start = Date().addingTimeInterval(-30)
        for (index, reading) in readings.enumerated() {
            for step in 0..<3 {
                let at = start.addingTimeInterval(Double(index * 12 + step * 4))
                ActivityStore.shared.record(app: reading.app, title: reading.title, url: reading.url, domain: reading.domain,
                                            content: reading.content, focusRole: reading.focusRole, focusName: reading.focusName,
                                            fingerprint: reading.fingerprint, at: at,
                                            since: step > 0 ? at.addingTimeInterval(-4) : nil, sameContent: step > 0)
            }
        }
        let recorded = storeReport()
        let results = Chronicle.searchActivity(query: fixtureName)
        let hits = (results["snapshots"] as? [JSON])?.count ?? 0
        print("FTS snapshot matches: \(hits)")
        let summarized = await Chronicle.tickForSelftest()
        let summaries = ActivityStore.shared.rows("SELECT summary_text FROM chronicle WHERE level='day' ORDER BY period_key")
        for row in summaries { print("summary: \(row["summary_text"] ?? "")") }
        print("masking=\(maskingOK) summarized=\(summarized)")
        let store = ActivityStore.shared
        let old = Date().addingTimeInterval(-8 * 86_400)
        store.record(app: "Archive", title: "\(fixtureName) old", url: "", domain: "", content: "old fixture", focusRole: "",
                     focusName: "", fingerprint: "old", at: old, since: nil, sameContent: false)
        store.keep(shot: Data([0xFF, 0xD8]), from: "selftest", at: old)
        store.keep(shot: Data([0xFF, 0xD8]), from: "selftest")
        let oldHits = { (Chronicle.searchActivity(query: "\(fixtureName) old")["snapshots"] as? [JSON])?.count ?? 0 }
        let before = (oldHits(), store.shots(since: .distantPast).count)
        store.prune()
        let after = (oldHits(), store.shots(since: .distantPast).count)
        let cleared = store.clear()
        let left = (store.rows("SELECT count(*) AS n FROM snapshots").first?["n"] as? Int ?? -1,
                    store.rows("SELECT count(*) AS n FROM chronicle").first?["n"] as? Int ?? -1,
                    store.shots(since: .distantPast).count)
        print("retention before=\(before) after prune=\(after) after clear=\(left)")
        let retained = before == (1, 2) && after == (0, 1) && cleared && left == (0, 0, 0)
        return maskingOK && recorded && hits >= 2 && summarized && !summaries.isEmpty && retained
    }

    static func liveSelftest() async -> Bool {
        guard Env.home != nil else {
            print("Capture selftest needs a scratch FRIDAY_HOME")
            return false
        }
        guard Computer.isTrusted, unlocked else {
            print("Capture selftest requires Accessibility and an unlocked console (AX=\(Computer.isTrusted), unlocked=\(unlocked))")
            return false
        }
        let ws = NSWorkspace.shared
        let original = ws.frontmostApplication
        let fixtureName = "Friday Capture Fixture \(UUID().uuidString.prefix(8))"
        let folder = Config.home.appendingPathComponent(fixtureName)
        let document = folder.appendingPathComponent("\(fixtureName).txt")
        defer {
            shared.stop()
            _ = closeFixture(bundle: "com.apple.TextEdit", title: fixtureName)
            _ = closeFixture(bundle: "com.apple.finder", title: fixtureName)
            try? FileManager.default.removeItem(at: folder)
            original?.activate()
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try """
                Capture verification with synthetic activity.
                TODO: Audit the fixture snapshots tomorrow.
                I committed to sending the capture verification report Friday.
                """.write(to: document, atomically: true, encoding: .utf8)
            guard let editor = ws.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
                throw FridayError("TextEdit not found")
            }
            let app = try await ws.open([document], withApplicationAt: editor, configuration: .init())
            shared.start(testFixture: fixtureName)
            try await holdFixture(app, title: fixtureName)
            guard let finderURL = ws.urlForApplication(withBundleIdentifier: "com.apple.finder") else {
                throw FridayError("Finder not found")
            }
            let finder = try await ws.open([folder], withApplicationAt: finderURL, configuration: .init())
            try await holdFixture(finder, title: fixtureName)
        } catch {
            print("Capture fixture failed: \(error.localizedDescription)")
            return false
        }
        shared.stop()
        let editorClosed = closeFixture(bundle: "com.apple.TextEdit", title: fixtureName)
        _ = closeFixture(bundle: "com.apple.finder", title: fixtureName)
        print("TextEdit fixture closed without saving: \(editorClosed)")
        original?.activate()
        return storeReport() && editorClosed
    }

    private static func storeReport() -> Bool {
        let store = ActivityStore.shared
        let snapshots = store.rows("SELECT app,window_title AS title,sighting_count,duration_s FROM snapshots ORDER BY snapshot_id")
        print("snapshots:")
        for row in snapshots { print(String(decoding: encodeJSON(row), as: UTF8.self)) }
        let apps = Set(snapshots.compactMap { $0["app"] as? String })
        let deduped = snapshots.contains { ($0["sighting_count"] as? Int ?? 0) > 1 }
        print("distinct_apps=\(apps.count) deduped=\(deduped)")
        return apps.count >= 2 && deduped
    }

    @MainActor
    private static func holdFixture(_ app: NSRunningApplication, title: String) async throws {
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.25)
        app.activate()
        var foreground = 0
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(500))
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                  let fixture = fixtureWindows(application, title: title).first else { continue }
            if element(application, kAXFocusedWindowAttribute).map({ CFEqual($0, fixture) }) == true {
                foreground += 1
            } else {
                _ = AXUIElementPerformAction(fixture, kAXRaiseAction as CFString)
            }
        }
        print("\(app.localizedName ?? "App") confirmed foreground fixture checks: \(foreground)/8")
    }

    private static func fixtureWindows(_ application: AXUIElement, title: String) -> [AXUIElement] {
        (attribute(application, kAXWindowsAttribute) as? [AXUIElement] ?? []).filter {
            (attribute($0, kAXTitleAttribute) as? String)?.hasPrefix(title) == true
        }
    }

    private static func closeFixture(bundle: String, title: String) -> Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return true }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.25)
        for window in fixtureWindows(application, title: title) {
            guard let button = element(window, kAXCloseButtonAttribute),
                  AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else { return false }
        }
        return fixtureWindows(application, title: title).isEmpty
    }
}
