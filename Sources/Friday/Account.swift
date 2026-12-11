import AppKit
import Combine
import FridayChat
import Security

@MainActor
final class Account: ObservableObject {
    static let shared = Account()
    @Published private(set) var email: String?
    @Published private(set) var waitlisted = false
    @Published private(set) var invitesLoaded = false
    @Published private(set) var invitesLeft: Int?
    @Published private(set) var sentInvites: [SentInvite] = []
    @Published private(set) var signingIn = false
    @Published private(set) var signInError: String?
    @Published private(set) var plan: Plan?

    struct Plan: Equatable {
        let key: String
        let used: Int
        let budget: Int
        let codingUsed: Int
        let codingBudget: Int
        let purchasable: Bool
        let trial: Bool
        let prices: [String: Int]
        var title: String { key.capitalized }
    }

    struct SentInvite: Identifiable, Equatable {
        let email: String
        let joined: Bool
        var id: String { email }
    }

    var isSignedIn: Bool { refreshToken != nil || Self.testIdentity != nil }
    var usageText: String {
        guard Config.gatewayURL != nil else { return "Friday gateway is not configured." }
        if !isSignedIn { return "Sign in to use Friday Cloud." }
        if waitlisted { return "You’re on the Friday Cloud list. We’ll email you when you’re in, or start a plan to skip it." }
        guard let plan else { return "Friday Cloud · Daily usage resets at midnight UTC." }
        let usd = { (micro: Int) in String(format: "$%.2f", Double(micro) / 1_000_000) }
        return "\(plan.title) · \(usd(plan.used)) of \(usd(plan.budget)) today · \(usd(plan.codingUsed)) of \(usd(plan.codingBudget)) coding this week"
    }

    private struct Credentials: Codable {
        let refreshToken: String
        let email: String?
    }

    private struct TokenReply: Decodable {
        let id_token: String
        let refresh_token: String
        let expires_in: String
    }

    private var refreshToken: String?
    private var pendingState: (value: String, expires: Date)?
    private var cached: (token: String, expires: Date)?
    private var refresh: Task<String, Error>?
    private var generation = 0

    private static var testIdentity: String? {
        guard Config.contextTestOverrides,
              Config.contextURL?.scheme == "http",
              let identity = UserDefaults.standard.string(forKey: "contextTestIdentity"), identity.hasPrefix("test:") else { return nil }
        return identity
    }

    private let file: URL
    nonisolated static var file: URL { Config.home.appendingPathComponent("account.json") }

    private init(file: URL = Account.file) {
        self.file = file
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode(Credentials.self, from: data) {
            refreshToken = saved.refreshToken
            email = saved.email
        }
    }

    /// Google sign-in on this Mac: the Google ID token signs in to Friday's Firebase project, and the same grant gives
    /// Friday the chosen services. Google's tokens never leave the Mac.
    func signIn(services: Set<GoogleAccounts.Service> = [.calendar]) {
        guard !signingIn else { return }
        signingIn = true
        signInError = nil
        Log.write("account: Google sign-in started")
        Task {
            defer { signingIn = false }
            do {
                let google = try await GoogleAccounts.shared.signIn(services)
                let (token, email) = try await firebaseSignIn(googleIDToken: google.idToken)
                try adopt(token: token, email: email ?? google.email)
            } catch {
                signInError = error.localizedDescription
                Log.write("account: Google sign-in failed: \(error.localizedDescription)")
            }
        }
    }

    func signInWithEmail() {
        signInError = nil
        func fail(_ message: String) {
            signInError = message
            Log.write("account: email sign-in failed: \(message)")
        }
        guard let gateway = Config.gatewayURL,
              var url = URLComponents(url: gateway.appendingPathComponent("signin"), resolvingAgainstBaseURL: false)
        else { return fail("Friday gateway is not configured.") }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return fail("Could not start the sign-in. Try again.") }
        let state = bytes.map { String(format: "%02x", $0) }.joined()
        url.queryItems = [URLQueryItem(name: "state", value: state)]
        guard let destination = url.url else { return fail("Could not start the sign-in. Try again.") }
        pendingState = (state, Date().addingTimeInterval(30 * 60))
        if NSWorkspace.shared.open(destination) {
            Log.write("account: email sign-in opened in the browser")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(destination.absoluteString, forType: .string)
        fail("Couldn't open your browser. The sign-in link is copied: paste it into your browser.")
    }

    func signOut() {
        do { try FileManager.default.removeItem(at: file) } catch CocoaError.fileNoSuchFile {} catch {
            Log.write("account: sign-out failed: \(error.localizedDescription)")
            return
        }
        pendingState = nil
        resetRefresh()
        refreshToken = nil
        email = nil
        waitlisted = false
        invitesLoaded = false
        invitesLeft = nil
        sentInvites = []
        plan = nil
        CloudContext.shared.accountChanged()
        CloudCoding.accountChanged()
    }

    func loadInvites() async throws {
        applyInvites(try await request("invites", timeout: 20))
    }

    func loadPlan() async throws {
        guard let reply = decodeJSON(try await request("plan", method: "GET", timeout: 20)) else { return }
        let coding = reply["coding"] as? JSON ?? [:]
        plan = Plan(key: reply["plan"] as? String ?? "free", used: reply["used"] as? Int ?? 0, budget: reply["budget"] as? Int ?? 0,
                    codingUsed: coding["used"] as? Int ?? 0, codingBudget: coding["budget"] as? Int ?? 0,
                    purchasable: reply["purchasable"] as? Bool ?? false, trial: reply["trial"] as? Bool ?? false,
                    prices: reply["prices"] as? [String: Int] ?? [:])
    }

    func openBilling(_ key: String) async throws {
        let reply = decodeJSON(try await request("plan", body: encodeJSON(["plan": key]), timeout: 30))
        guard let url = (reply?["url"] as? String).flatMap(URL.init(string:)) else { throw FridayError("Billing didn’t return a page") }
        NSWorkspace.shared.open(url)
    }

    func sendInvite(_ address: String) async throws {
        applyInvites(try await request("invites/send", body: encodeJSON(["email": address]), timeout: 30))
    }

    func reportDiscovery(channel: String, detail: String?) async {
        guard isSignedIn else { return }
        var payload: JSON = ["channel": channel]
        if let trimmed = detail?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            payload["detail"] = String(trimmed.prefix(200))
        }
        do {
            _ = try await request("account/discovery", body: encodeJSON(payload), timeout: 20)
        } catch {
            Log.write("account: discovery report failed: \(error.localizedDescription)")
        }
    }

    private func applyInvites(_ data: Data) {
        guard let reply = decodeJSON(data) else { return }
        invitesLeft = reply["left"] as? Int
        sentInvites = (reply["sent"] as? [JSON] ?? []).compactMap { item in
            (item["email"] as? String).map { SentInvite(email: $0, joined: item["joined"] as? Bool ?? false) }
        }
        invitesLoaded = true
    }

    func checkAccess() {
        guard isSignedIn else { return }
        Task {
            do {
                waitlisted = decodeJSON(try await request("access", timeout: 20))?["access"] as? String == "waitlist"
            } catch {
                Log.write("account: access check failed: \(error.localizedDescription)")
            }
        }
    }

    func handle(url: URL) -> Bool {
        guard url.scheme == "friday", url.host == "auth" else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        func value(_ name: String) -> String? {
            guard let matches = items?.filter({ $0.name == name }), matches.count == 1 else { return nil }
            return matches.first?.value
        }
        guard let pendingState, pendingState.expires > Date(), value("state") == pendingState.value,
              let token = value("refresh_token"), !token.isEmpty else { return false }
        do {
            try adopt(token: token, email: value("email").flatMap { $0.isEmpty ? nil : $0 })
            self.pendingState = nil
            return true
        } catch {
            Log.write("account: could not save the sign-in: \(error.localizedDescription)")
            return false
        }
    }

    private func adopt(token: String, email: String?) throws {
        try store(Credentials(refreshToken: token, email: email))
        signInError = nil
        resetRefresh()
        refreshToken = token
        self.email = email
        CloudContext.shared.accountChanged()
        CloudCoding.accountChanged()
        checkAccess()
    }

    private func firebaseSignIn(googleIDToken: String) async throws -> (token: String, email: String?) {
        guard let key = Config.firebaseAPIKey else { throw FridayError("Firebase API key is not configured") }
        var request = URLRequest(url: URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=\(key)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = encodeJSON(["postBody": "id_token=\(googleIDToken)&providerId=google.com", "requestUri": "http://localhost",
                                       "returnSecureToken": true, "returnIdpCredential": true])
        let (data, response) = try await URLSession.shared.data(for: request)
        let reply = decodeJSON(data) ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let token = reply["refreshToken"] as? String, !token.isEmpty else {
            throw FridayError("Friday Cloud didn't accept the Google sign-in: \(((reply["error"] as? JSON)?["message"] as? String) ?? "unknown")")
        }
        return (token, reply["email"] as? String)
    }

    func idToken() async throws -> String {
        if let identity = Self.testIdentity { return identity }
        if let cached, cached.expires > Date().addingTimeInterval(60) { return cached.token }
        if let refresh { return try await refresh.value }
        guard let refreshToken else { throw FridayError("Sign in to Friday first") }
        let generation = self.generation
        let task = Task<String, Error> {
            defer { if self.generation == generation { self.refresh = nil } }
            let reply = try await exchange(refreshToken)
            guard self.generation == generation else { throw CancellationError() }
            if reply.refresh_token != refreshToken {
                try store(Credentials(refreshToken: reply.refresh_token, email: email))
                self.refreshToken = reply.refresh_token
            }
            cached = (reply.id_token, Date().addingTimeInterval(Double(reply.expires_in) ?? 0))
            return reply.id_token
        }
        refresh = task
        return try await task.value
    }

    func request(_ path: String, method: String = "POST", body: Data? = nil, timeout: Double = 120) async throws -> Data {
        try await send(gatewayRequest(path, body, timeout, method: method))
    }

    func contextRequest(_ path: String, method: String = "GET", body: Data? = nil, contentType: String = "application/json") async throws -> Data {
        guard !Provider.shared.usesLocal else { throw FridayError("Cloud context is paused while using a local model.") }
        guard let base = Config.contextURL else { throw FridayError("Cloud context is not configured") }
        let token = try await idToken()
        guard !Provider.shared.usesLocal else { throw FridayError("Cloud context is paused while using a local model.") }
        return try await send(makeRequest(base, path, token, method, body, 60, contentType: contentType), service: "Cloud context")
    }

    private func send(_ request: URLRequest, service: String = "Friday gateway") async throws -> Data {
        try Task.checkCancellation()
        let (data, response) = try await sealed { try await Config.sealed.session.data(for: request) }
        try check(response, data, service: service)
        return data
    }

    /// A server running a build this app does not trust cancels the TLS challenge; say why instead of "cancelled".
    private func sealed<T>(_ call: () async throws -> T) async throws -> T {
        do {
            return try await call()
        } catch let error as URLError where error.code == .cancelled {
            guard let host = error.failingURL?.host, Config.sealed.refused(host) else { throw error }
            throw FridayError(Updater.outdatedForCloud)
        }
    }

    static let usageSpent = "You've used today's Friday Cloud usage. It resets at midnight UTC."

    func liveRequest() async throws -> URLRequest {
        guard let gateway = Config.gatewayURL,
              var address = URLComponents(url: gateway.appendingPathComponent("v1/live"), resolvingAgainstBaseURL: false)
        else { throw FridayError("Friday gateway is not configured") }
        address.scheme = address.scheme == "http" ? "ws" : "wss"
        guard let url = address.url else { throw FridayError("Invalid Friday gateway address") }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(try await idToken())", forHTTPHeaderField: "Authorization")
        return request
    }

    func stream(_ path: String, body: Data, timeout: Double = 120) async throws -> URLSession.AsyncBytes {
        let request = try await gatewayRequest(path, body, timeout)
        let (bytes, response) = try await sealed { try await Config.sealed.session.bytes(for: request) }
        if (response as? HTTPURLResponse)?.statusCode != 200 {
            var data = Data()
            for try await byte in bytes { data.append(byte) }
            try check(response, data)
        }
        return bytes
    }

    private func check(_ response: URLResponse, _ data: Data, service: String = "Friday gateway") throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw FridayError("\(service) returned an unreadable response")
        }
        guard (200..<300).contains(status) else {
            let message = (decodeJSON(data)?["error"] as? JSON)?["message"] as? String
            throw FridayError(message ?? "\(service) request failed (\(status))", status: status)
        }
    }

    private func gatewayRequest(_ path: String, _ body: Data?, _ timeout: Double, method: String = "POST") async throws -> URLRequest {
        guard let gateway = Config.gatewayURL else { throw FridayError("Friday gateway is not configured") }
        let token = try await idToken()
        try Task.checkCancellation()
        return try makeRequest(gateway, path, token, method, body, timeout)
    }

    private func makeRequest(_ base: URL, _ path: String, _ token: String, _ method: String, _ body: Data?,
                             _ timeout: Double, contentType: String = "application/json") throws -> URLRequest {
        let root = base.absoluteString.hasSuffix("/") ? base.absoluteString : base.absoluteString + "/"
        guard let url = URL(string: root + "v1/" + path) else { throw FridayError("Invalid service address") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    private func exchange(_ token: String) async throws -> TokenReply {
        guard let key = Config.firebaseAPIKey else { throw FridayError("Firebase API key is not configured") }
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "securetoken.googleapis.com"
        endpoint.path = "/v1/token"
        endpoint.queryItems = [URLQueryItem(name: "key", value: key)]
        guard let url = endpoint.url else { throw FridayError("Invalid Firebase endpoint") }
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: token),
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw FridayError("Firebase could not refresh the session. Try signing in again.")
        }
        return try JSONDecoder().decode(TokenReply.self, from: data)
    }

    private func resetRefresh() {
        generation += 1
        refresh?.cancel()
        refresh = nil
        cached = nil
    }

    private func store(_ credentials: Credentials) throws {
        let data = try JSONEncoder().encode(credentials)
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw FridayError("Could not write \(file.lastPathComponent)")
        }
    }

    static func sealedSelftest() async -> Bool {
        guard let gateway = URL(string: Config.defaultGatewayURL),
              let unsealed = URL(string: "https://friday-gateway-620690384067.europe-west1.run.app") else { return false }
        func reaches(_ base: URL, _ digests: Set<String>) async -> Bool {
            let cloud = SealedCloud(services: [SealedService(base: base, digests: digests)])
            let reply = try? await cloud.session.data(from: base.appendingPathComponent("health"))
            return (reply?.1 as? HTTPURLResponse)?.statusCode == 200
        }
        let released = SealedService.released("gateway")
        let cases: [(String, Bool, Bool)] = [
            ("released gateway build is trusted", await reaches(gateway, released), true),
            ("gateway with no released digests is refused", await reaches(gateway, []), false),
            ("a server that does not attest is refused", await reaches(unsealed, released), false),
        ]
        for (name, got, want) in cases { print("Sealed selftest: \(name): \(got == want ? "ok" : "FAILED")") }
        return cases.allSatisfy { $0.1 == $0.2 }
    }

    static func selftest() -> Bool {
        let file = Config.home.appendingPathComponent("account-selftest-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let account = Account(file: file)
        guard !account.isSignedIn, (try? account.store(Credentials(refreshToken: "token", email: "a@b.c"))) != nil else { return false }
        let mode = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.posixPermissions] as? Int
        let reloaded = Account(file: file)
        guard mode == 0o600, reloaded.isSignedIn, reloaded.email == "a@b.c" else { return false }
        reloaded.signOut()
        return !reloaded.isSignedIn && !FileManager.default.fileExists(atPath: file.path)
    }
}
