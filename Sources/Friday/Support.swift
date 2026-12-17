import Foundation
import FridayChat

typealias JSON = [String: Any]

struct FridayError: LocalizedError {
    let message: String
    var status: Int?
    init(_ message: String, status: Int? = nil) {
        self.message = message
        self.status = status
    }
    var errorDescription: String? { message }
}

func encodeJSON(_ value: Any) -> Data {
    (try? JSONSerialization.data(withJSONObject: value)) ?? Data("{}".utf8)
}

func decodeJSON(_ data: Data) -> JSON? {
    (try? JSONSerialization.jsonObject(with: data)) as? JSON
}

func plainText(fromHTML html: String) -> String {
    var text = html.replacingOccurrences(of: "<(script|style|noscript|svg)[^>]*>[\\s\\S]*?</\\1>", with: "", options: [.regularExpression, .caseInsensitive])
    text = text.replacingOccurrences(of: "<br\\s*/?>|</p>|</div>|</li>|</h[1-6]>", with: "\n", options: [.regularExpression, .caseInsensitive])
    text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    for (entity, character) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
        text = text.replacingOccurrences(of: entity, with: character)
    }
    text = text.replacingOccurrences(of: "[ \t]+", with: " ", options: .regularExpression)
    return text.replacingOccurrences(of: "\\s*\n\\s*\n\\s*", with: "\n\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
}

enum Config {

    static var gatewayURL: URL? {
        serviceURL("gatewayURL", plist: "FridayGatewayURL", fallback: defaultGatewayURL)
    }

    static var contextURL: URL? {
        serviceURL("contextURL", plist: "FridayContextURL", fallback: defaultContextURL)
    }

    static var testFlightURL: URL? {
        serviceURL("testFlightURL", plist: "FridayTestFlightURL", fallback: defaultTestFlightURL)
    }

    static var updateURL: URL? {
        serviceURL("updateURL", plist: "FridayUpdateURL", fallback: defaultUpdateURL)
    }

    static var repoURL: String {
        infoString("FridayRepoURL") ?? defaultRepoURL
    }

    static var expectedTeamID: String {
        infoString("FridayTeamID") ?? defaultTeamID
    }

    /// AUDIT F1: Ed25519 public key (32 raw bytes, hex) that release manifests are signed with.
    /// Info.plist in production; FRIDAY_RELEASE_PUBKEY env for selftests. Nil -> verification is skipped
    /// (same nil-skip precedent as expectedTeamID in the live selftest).
    static var releasePublicKey: String? {
        infoString("FridayReleasePublicKey") ?? ProcessInfo.processInfo.environment["FRIDAY_RELEASE_PUBKEY"]
    }

    static var customGatewayURL: String {
        get { UserDefaults.standard.string(forKey: "gatewayURL") ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { UserDefaults.standard.removeObject(forKey: "gatewayURL") }
            else { UserDefaults.standard.set(trimmed, forKey: "gatewayURL") }
        }
    }

    static var customFirebaseAPIKey: String {
        get { UserDefaults.standard.string(forKey: "firebaseAPIKey") ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { UserDefaults.standard.removeObject(forKey: "firebaseAPIKey") }
            else { UserDefaults.standard.set(trimmed, forKey: "firebaseAPIKey") }
        }
    }

    static var usingCustomGateway: Bool { !customGatewayURL.isEmpty }

    static func validServiceURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { return nil }
        return parts.url
    }

    #if DEBUG
    static let contextTestOverrides = true
    #else
    static let contextTestOverrides = false
    #endif

    static let sealed = SealedCloud(services: sealedServices, jwks: contextTestOverrides
        ? UserDefaults.standard.string(forKey: "attestationJWKS").flatMap(URL.init(string:)) : nil)

    private static var sealedServices: [SealedService] {
        func services(_ name: String, plist: String, fallback: String, override: URL?) -> [SealedService] {
            let urls = [validServiceURL(infoString(plist) ?? fallback)] + (contextTestOverrides ? [override] : [])
            let digests = contextTestOverrides
                ? UserDefaults.standard.stringArray(forKey: "\(name)Digests").map(Set.init) ?? SealedService.released(name)
                : SealedService.released(name)
            return urls.compactMap { $0 }.map { SealedService(base: $0, digests: digests, list: SealedService.list(name)) }
        }
        return services("gateway", plist: "FridayGatewayURL", fallback: defaultGatewayURL, override: gatewayURL)
            + services("context", plist: "FridayContextURL", fallback: defaultContextURL, override: contextURL)
    }

    private static func infoString(_ key: String) -> String? {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func serviceURL(_ key: String, plist: String, fallback: String) -> URL? {
        let candidate = UserDefaults.standard.string(forKey: key).flatMap { $0.isEmpty ? nil : $0 }
            ?? infoString(plist)
            ?? fallback
        return validServiceURL(candidate)
    }

    /// Friday's Desktop OAuth client for Google, written into Info.plist by scripts/bundle.sh from the Keychain.
    static var googleClientID: String { infoString("FridayGoogleClientID") ?? "" }
    static var googleClientSecret: String { infoString("FridayGoogleClientSecret") ?? "" }

    static var firebaseAPIKey: String? {
        UserDefaults.standard.string(forKey: "firebaseAPIKey").flatMap { $0.isEmpty ? nil : $0 }
            ?? infoString("FirebaseAPIKey")
            ?? defaultFirebaseAPIKey
    }

    @MainActor static var signedIn: Bool { gatewayURL != nil && Account.shared.isSignedIn }
    @MainActor static var ready: Bool { Provider.shared.isReady }

    private static let visionDetailKeywords = [
        "read", "error", "code", "text", "line", "click", "button",
        "small", "tiny", "number", "table", "email", "message",
        "diff", "log", "terminal", "url", "link", "type", "spell",
    ]

    static func visionMaxWidth(for request: String) -> Double {
        let lower = request.lowercased()
        return visionDetailKeywords.contains { lower.contains($0) } ? 1024 : 768
    }

    static let home: URL = {
        let base: URL
        if let override = Env.home {
            base = URL(fileURLWithPath: override)
        } else {
            base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Friday")
        }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    static var voice: String {
        get { UserDefaults.standard.string(forKey: "voice") ?? "Aoede" }
        set { UserDefaults.standard.set(newValue, forKey: "voice") }
    }

    static var appLanguage: String {
        get { UserDefaults.standard.string(forKey: "appLanguage") ?? "en" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed.isEmpty ? "en" : trimmed, forKey: "appLanguage")
        }
    }

    static var voiceLanguage: String {
        get { UserDefaults.standard.string(forKey: "voiceLanguage") ?? "auto" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed.isEmpty ? "auto" : trimmed, forKey: "voiceLanguage")
            NotificationCenter.default.post(name: wakeChanged, object: nil)
        }
    }

    static var spokenLanguage: String {
        voiceLanguage.lowercased() == "auto" ? appLanguage : voiceLanguage
    }

    static func languageName(for code: String) -> String? {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "auto" else { return nil }
        return Locale(identifier: "en").localizedString(forIdentifier: trimmed) ?? trimmed
    }

    static var showInDock: Bool {
        get { UserDefaults.standard.bool(forKey: "showInDock") }
        set { UserDefaults.standard.set(newValue, forKey: "showInDock") }
    }

    static let wakeChanged = Notification.Name("FridayWakeChanged")
    static let defaultWakePhrase = "Hey Friday"

    static var launchAtLogin: Bool {
        get { UserDefaults.standard.object(forKey: "launchAtLogin") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "launchAtLogin") }
    }

    static var githubUsername: String {
        get { UserDefaults.standard.string(forKey: "githubUsername") ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "@"))
            if trimmed.isEmpty { UserDefaults.standard.removeObject(forKey: "githubUsername") }
            else { UserDefaults.standard.set(trimmed, forKey: "githubUsername") }
        }
    }

    static var autoUpdate: Bool {
        UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true
    }

    static var wakeWord: Bool {
        get { UserDefaults.standard.object(forKey: "wakeWord") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "wakeWord")
            NotificationCenter.default.post(name: wakeChanged, object: nil)
        }
    }

    static var meetingNotes: Bool {
        get { UserDefaults.standard.object(forKey: "meetingNotes") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "meetingNotes") }
    }

    static var relayAutomatic: Bool {
        get { UserDefaults.standard.bool(forKey: "relayAutomatic") }
        set { UserDefaults.standard.set(newValue, forKey: "relayAutomatic") }
    }

    static var agentsPath: String {
        UserDefaults.standard.string(forKey: "deskPath") ?? "~/projects/friday-chat"
    }

    static var agentsHome: String {
        UserDefaults.standard.string(forKey: "deskHome") ?? "~/.friday-agents"
    }

    static var agentBridgeEnabled: Bool {
        UserDefaults.standard.object(forKey: "agentBridgeEnabled") as? Bool ?? true
    }

    static var agentIdleThresholdSeconds: TimeInterval {
        let stored = UserDefaults.standard.double(forKey: "agentIdleThresholdSeconds")
        return stored > 0 ? stored : 120
    }

    static var wakePhrase: String {
        get { UserDefaults.standard.string(forKey: "wakePhrase") ?? defaultWakePhrase }
        set {
            let phrase = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(phrase.isEmpty ? defaultWakePhrase : phrase, forKey: "wakePhrase")
            NotificationCenter.default.post(name: wakeChanged, object: nil)
        }
    }

    static var writerEditRules: String {
        get { UserDefaults.standard.string(forKey: "writerEditRules") ?? defaultWriterEditRules }
        set { storeRules(newValue, default: defaultWriterEditRules, key: "writerEditRules") }
    }
    static var writerTapRules: String {
        get { UserDefaults.standard.string(forKey: "writerTapRules") ?? defaultWriterTapRules }
        set { storeRules(newValue, default: defaultWriterTapRules, key: "writerTapRules") }
    }
    private static func storeRules(_ rules: String, default fallback: String, key: String) {
        let trimmed = rules.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == fallback { UserDefaults.standard.removeObject(forKey: key) }
        else { UserDefaults.standard.set(trimmed, forKey: key) }
    }

    enum SpeechEngine: String, CaseIterable, Identifiable {
        case parakeet, apple
        var id: String { rawValue }
        var label: String { self == .parakeet ? "Parakeet" : "Apple" }
    }

    enum CursorSpeed: String, CaseIterable, Identifiable {
        case slow, normal, fast
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        var rate: Double { [.slow: 0.4, .normal: 1, .fast: 3][self] ?? 1 }
    }

    static var cursorSpeed: CursorSpeed {
        get { UserDefaults.standard.string(forKey: "cursorSpeed").flatMap(CursorSpeed.init) ?? .normal }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "cursorSpeed") }
    }

    static var speechEngine: SpeechEngine {
        get { UserDefaults.standard.string(forKey: "speechEngine").flatMap(SpeechEngine.init) ?? .parakeet }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "speechEngine")
            NotificationCenter.default.post(name: wakeChanged, object: nil)
        }
    }

}

enum Log {
    private static let queue = DispatchQueue(label: "friday.log")
    private static let file: FileHandle? = {
        let url = Config.home.appendingPathComponent("friday.log")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
        return handle
    }()
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static func write(_ text: String) {
        queue.sync {
            let line = Data("\(formatter.string(from: Date())) \(text)\n".utf8)
            FileHandle.standardError.write(line)
            file?.write(line)
        }
    }
}

enum Addon: String, CaseIterable, Identifiable {
    case agents

    var id: String { rawValue }
    var key: String { "agentBridgeEnabled" }
    var defaultAdded: Bool { true }
    var added: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? defaultAdded }
    var name: String { "Agent Sessions" }
    var summary: String { "Your open coding agents by Friday's eyes: their questions, finishes and follow-ups." }
}
