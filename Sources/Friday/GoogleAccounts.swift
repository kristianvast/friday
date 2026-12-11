import AppKit
import CryptoKit
import Foundation
import Network

/// Google accounts through Friday's own Desktop OAuth client (`Config.googleClientID`). One browser sign-in per email
/// grants identity plus the services the user turned on (Calendar on by default, Mail off); the same sign-in also signs
/// in to Friday (`Account.signIn`). Refresh tokens stay in `Secrets` on this Mac: `google-accounts` lists the emails,
/// `google-refresh:<email>`, `google-scopes:<email>` (what Google granted) and `google-services:<email>` (what is on).
@MainActor
final class GoogleAccounts {
    nonisolated static let shared = GoogleAccounts()
    nonisolated init() {}

    enum Service: String, CaseIterable {
        case calendar, mail
        var scopes: [String] {
            switch self {
            case .calendar: return ["https://www.googleapis.com/auth/calendar.events"]
            case .mail: return ["https://www.googleapis.com/auth/gmail.readonly", "https://www.googleapis.com/auth/gmail.compose"]
            }
        }
        var label: String { self == .calendar ? "Google Calendar" : "Gmail" }
    }

    struct SignIn { let email: String; let idToken: String }

    nonisolated static let accountsKey = "google-accounts"
    nonisolated static func refreshKey(_ email: String) -> String { "google-refresh:" + email }
    nonisolated static func scopesKey(_ email: String) -> String { "google-scopes:" + email }
    nonisolated static func servicesKey(_ email: String) -> String { "google-services:" + email }

    var http: (URLRequest) async throws -> (Data, Int) = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
    nonisolated(unsafe) var secret: (String) -> String? = { Secrets.read($0) }
    var store: (String, String) -> Void = { Secrets.write($0, $1) }
    var now: () -> Date = { Date() }
    private var access: [String: (token: String, expires: Date)] = [:]

    nonisolated private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    nonisolated static func escape(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value }
    nonisolated static func csv(_ value: String?) -> [String] {
        (value ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }

    nonisolated var known: [String] { Self.csv(secret(Self.accountsKey)) }
    nonisolated var accounts: [String] { known.filter { secret(Self.refreshKey($0))?.isEmpty == false } }
    nonisolated func services(_ email: String) -> Set<Service> {
        guard secret(Self.refreshKey(email))?.isEmpty == false else { return [] }
        return Set(Self.csv(secret(Self.servicesKey(email))).compactMap(Service.init))
    }
    nonisolated func accounts(for service: Service) -> [String] { accounts.filter { services($0).contains(service) } }

    private func granted(_ email: String) -> Set<String> { Set((secret(Self.scopesKey(email)) ?? "").split(separator: " ").map(String.init)) }
    private func setServices(_ services: Set<Service>, _ email: String) {
        store(Service.allCases.filter(services.contains).map(\.rawValue).joined(separator: ","), Self.servicesKey(email))
    }
    private func remember(_ email: String) {
        var list = known
        if !list.contains(email) { list.append(email) }
        store(list.joined(separator: ","), Self.accountsKey)
    }

    /// Opens Google's consent page for identity plus `services` and saves the account. Earlier grants are kept
    /// (`include_granted_scopes`); a service whose box the user unticked stays off.
    func signIn(_ services: Set<Service>, account: String? = nil) async throws -> SignIn {
        guard !Config.googleClientID.isEmpty else { throw FridayError("This build of Friday has no Google sign-in client.") }
        let verifier = Self.randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let state = Self.randomString(24)
        guard let (port, codeTask) = await Task.detached(operation: { Self.waitForCode(state: state) }).value else {
            throw FridayError("Could not listen for Google's reply on this Mac.")
        }
        let redirect = "http://127.0.0.1:\(port)"
        let scopes = ["openid", "email"] + Service.allCases.filter(services.contains).flatMap(\.scopes)
        var link = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        link.queryItems = [URLQueryItem(name: "client_id", value: Config.googleClientID), URLQueryItem(name: "redirect_uri", value: redirect),
                           URLQueryItem(name: "response_type", value: "code"), URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
                           URLQueryItem(name: "code_challenge", value: challenge), URLQueryItem(name: "code_challenge_method", value: "S256"),
                           URLQueryItem(name: "access_type", value: "offline"), URLQueryItem(name: "prompt", value: "consent"),
                           URLQueryItem(name: "include_granted_scopes", value: "true"), URLQueryItem(name: "state", value: state)]
        if let account { link.queryItems?.append(URLQueryItem(name: "login_hint", value: account)) }
        guard NSWorkspace.shared.open(link.url!) else {
            codeTask.cancel()
            throw FridayError("Couldn't open your browser for Google sign-in.")
        }
        Log.write("google: opened Google sign-in in the browser")
        guard let code = await codeTask.value else { throw FridayError("Google sign-in didn't finish within 3 minutes.") }
        let reply = try await token(["grant_type": "authorization_code", "code": code, "code_verifier": verifier,
                                     "client_id": Config.googleClientID, "client_secret": Config.googleClientSecret, "redirect_uri": redirect])
        return try save(reply, wanted: services)
    }

    func save(_ reply: JSON, wanted: Set<Service>) throws -> SignIn {
        guard let refresh = reply["refresh_token"] as? String, let token = reply["access_token"] as? String,
              let idToken = reply["id_token"] as? String else {
            throw FridayError("Google didn't return a lasting sign-in: \(reply["error_description"] ?? reply["error"] ?? "unknown")")
        }
        guard let email = Self.claims(idToken)["email"].map({ "\($0)".lowercased() }), email.contains("@") else {
            throw FridayError("Signed in, but Google didn't say which account it is. Try again.")
        }
        let scopes = Set(((reply["scope"] as? String) ?? "").split(separator: " ").map(String.init))
        let kept = services(email).union(wanted).filter { Set($0.scopes).isSubset(of: scopes) }
        store(refresh, Self.refreshKey(email))
        store(scopes.sorted().joined(separator: " "), Self.scopesKey(email))
        setServices(kept, email)
        remember(email)
        access[email] = (token, now().addingTimeInterval(Double((reply["expires_in"] as? NSNumber)?.intValue ?? 3000)))
        Log.write("google: signed in \(email) (\(kept.map(\.rawValue).sorted().joined(separator: ", ")))")
        return SignIn(email: email, idToken: idToken)
    }

    /// Settings switch. On: uses what Google already granted, else asks Google again for this account.
    /// Off: Friday stops using it; with both off the sign-in is revoked and the account stays listed.
    func set(_ service: Service, on: Bool, for email: String) async -> String? {
        if on {
            do {
                let signedIn = try await enable([service], account: email)
                if signedIn != email { return "Google signed in as \(signedIn), not \(email)." }
                return services(email).contains(service) ? nil : "Google didn't allow \(service.label). Tick its box on Google's page."
            } catch {
                return error.localizedDescription
            }
        }
        let left = services(email).subtracting([service])
        if left.isEmpty { await revoke(email) } else { setServices(left, email) }
        return nil
    }

    /// Turns `wanted` on, from what Google already granted when it can, else with one browser sign-in. Returns the email.
    func enable(_ wanted: Set<Service>, account: String?) async throws -> String {
        if let account, !services(account).isEmpty, wanted.allSatisfy({ Set($0.scopes).isSubset(of: granted(account)) }) {
            setServices(services(account).union(wanted), account)
            return account
        }
        return try await signIn(services(account ?? "").union(wanted), account: account).email
    }

    func disconnect(_ email: String) async {
        await revoke(email)
        store(known.filter { $0 != email }.joined(separator: ","), Self.accountsKey)
        Log.write("google: removed \(email)")
    }

    private func revoke(_ email: String) async {
        if let refresh = secret(Self.refreshKey(email)), !refresh.isEmpty {
            var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("token=\(Self.escape(refresh))".utf8)
            do { _ = try await http(request) } catch { Log.write("google: revoking \(email) failed: \(error.localizedDescription)") }
        }
        store("", Self.refreshKey(email))
        store("", Self.scopesKey(email))
        store("", Self.servicesKey(email))
        access[email] = nil
    }

    func accessToken(_ email: String, for service: Service) async throws -> String {
        guard services(email).contains(service) else { throw FridayError("\(service.label) is off for \(email)") }
        if let cached = access[email], cached.expires > now().addingTimeInterval(60) { return cached.token }
        let reply = try await token(["grant_type": "refresh_token", "refresh_token": secret(Self.refreshKey(email)) ?? "",
                                     "client_id": Config.googleClientID, "client_secret": Config.googleClientSecret])
        guard let token = reply["access_token"] as? String else {
            throw FridayError("the Google sign-in for \(email) expired; turn \(service.label) on again under Connections in Friday's settings")
        }
        access[email] = (token, now().addingTimeInterval(Double((reply["expires_in"] as? NSNumber)?.intValue ?? 3000)))
        return token
    }

    func forgetAccess(_ email: String) { access[email] = nil }

    private func token(_ form: [String: String]) async throws -> JSON {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form.map { "\($0.key)=\(Self.escape($0.value))" }.joined(separator: "&").utf8)
        let (data, _) = try await http(request)
        return decodeJSON(data) ?? [:]
    }

    nonisolated static func claims(_ jwt: String) -> JSON {
        let parts = jwt.split(separator: ".")
        guard parts.count > 1 else { return [:] }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        return Data(base64Encoded: payload).flatMap(decodeJSON) ?? [:]
    }

    /// Sign-ins made with the old per-Workspace clients (`Friday --set-google-client`) can't refresh with Friday's client.
    func dropOldClients() {
        let old = Self.csv(secret("google-calendar-accounts")), domains = Self.csv(secret("google-client-domains"))
        guard !old.isEmpty || !domains.isEmpty else { return }
        for email in old { store("", "google-calendar-refresh:" + email) }
        for domain in domains { store("", "google-client-id:" + domain); store("", "google-client-secret:" + domain) }
        store("", "google-calendar-accounts")
        store("", "google-client-domains")
        Log.write("google: removed the old calendar sign-ins (\(old.joined(separator: ", "))); connect again under Connections")
    }

    private nonisolated static func waitForCode(state: String) -> (UInt16, Task<String?, Never>)? {
        guard let listener = try? NWListener(using: .tcp, on: .any) else { return nil }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
            if case .failed(let error) = state { Log.write("google: reply listener failed: \(error)") }
        }
        let box = CodeBox()
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                let line = String(data: data ?? Data(), encoding: .utf8)?.split(separator: "\r\n").first ?? ""
                let target = line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                let items = URLComponents(string: "http://x" + target)?.queryItems ?? []
                let code = items.first { $0.name == "code" }?.value
                let ok = code != nil && items.first { $0.name == "state" }?.value == state
                let page = ok ? "Friday is connected to Google. You can close this tab." : "Friday's Google sign-in didn't finish. You can close this tab and try again."
                let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nConnection: close\r\n\r\n\(page)"
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
                if ok, let code { box.finish(code) } else if target.contains("error=") { box.finish(nil) }
            }
        }
        listener.start(queue: .global())
        guard ready.wait(timeout: .now() + 5) == .success, let port = listener.port?.rawValue else { listener.cancel(); return nil }
        let task = Task<String?, Never> {
            let code = await box.wait(seconds: 180)
            listener.cancel()
            return code
        }
        return (port, task)
    }

    private final class CodeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var code: String??
        func finish(_ value: String?) { lock.withLock { if code == nil { code = .some(value) } } }
        func wait(seconds: Int) async -> String? {
            for _ in 0..<(seconds * 4) {
                if let value = lock.withLock({ code }) { return value }
                try? await Task.sleep(for: .milliseconds(250))
            }
            return nil
        }
    }

    private static func randomString(_ count: Int) -> String {
        let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<count).map { _ in characters.randomElement()! })
    }
}
