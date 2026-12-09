import Foundation

enum OmoAuth {
    static var folder: URL { MCPRegistration.userHome.appendingPathComponent(".omo/agent") }
    private static let chatGPTProvider = "chatgpt-subscription"
    private static var file: URL { folder.appendingPathComponent("auth.json").resolvingSymlinksInPath() }

    static func entry(_ provider: String) -> JSON? {
        decodeJSON((try? Data(contentsOf: file)) ?? Data())?[provider] as? JSON
    }

    static var googleKey: String? {
        guard let entry = entry("google"), entry["type"] as? String == "api_key",
              let key = (entry["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty, !key.hasPrefix("$"), !key.hasPrefix("!") else { return nil }
        return key
    }

    struct ChatGPT: Sendable {
        let access: String
        let refresh: String
        let accountID: String
        let expires: Double

        init?(_ entry: JSON?) {
            guard let entry, entry["type"] as? String == "oauth",
                  let access = entry["access"] as? String, !access.isEmpty,
                  let refresh = entry["refresh"] as? String, !refresh.isEmpty,
                  let accountID = entry["accountId"] as? String, !accountID.isEmpty,
                  let expires = entry["expires"] as? Double else { return nil }
            self.access = access
            self.refresh = refresh
            self.accountID = accountID
            self.expires = expires
        }

        func needsRenewal(now: Date = Date()) -> Bool {
            let segment = access.split(separator: ".").dropFirst().first.map(String.init) ?? ""
            var base64 = segment.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
            let exp = Data(base64Encoded: base64).flatMap(decodeJSON)?["exp"] as? Double
            return min(expires / 1000, exp ?? .infinity) <= now.timeIntervalSince1970 + 60
        }
    }

    static var chatGPT: ChatGPT? { ChatGPT(entry(chatGPTProvider)) }

    static var claudeConfig: URL? { claudeConfig(entry("anthropic-subscription"), folder: folder) }

    static func claudeConfig(_ entry: JSON?, folder: URL) -> URL? {
        guard let entry, entry["type"] as? String == "oauth", let accounts = entry["accounts"] as? [JSON] else { return nil }
        for account in accounts where account["signInRequired"] == nil {
            guard let id = account["dirId"] as? String, !id.isEmpty, id != ".", id != "..", !id.contains("/"),
                  !id.contains("\0") else { continue }
            return folder.appendingPathComponent("anthropic-subscription-claude", isDirectory: true)
                .appendingPathComponent(id, isDirectory: true)
        }
        return nil
    }

    /// omo's own lock on auth.json (proper-lockfile: a `<file>.lock` folder, stale after 10 s).
    struct Lock {
        let path: String
        let owner: UInt64?
        var owned: Bool { owner != nil && owner == Self.inode(path) }
        func release() { if owned { _ = rmdir(path) } }

        static func attempt(_ file: URL) throws -> Lock? {
            let path = file.path + ".lock"
            if mkdir(path, 0o700) == 0 { return Lock(path: path, owner: inode(path)) }
            guard errno == EEXIST else { throw FridayError("Could not lock omo's sign-ins.") }
            if let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
               Date().timeIntervalSince(modified) > 10, rmdir(path) == 0 { return try attempt(file) }
            return nil
        }

        static func wait(_ file: URL) throws -> Lock {
            let deadline = Date().addingTimeInterval(10)
            while true {
                if let lock = try attempt(file) { return lock }
                guard Date() < deadline else { throw busy }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }

        static let busy = FridayError("omo's sign-ins are busy. Try again.")
        private static func inode(_ path: String) -> UInt64? {
            (try? FileManager.default.attributesOfItem(atPath: path))?[.systemFileNumber] as? UInt64
        }
    }

    /// Sets or removes one provider's entry in omo's auth.json, under omo's lock.
    static func setEntry(_ provider: String, _ entry: JSON?) throws {
        let file = self.file
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lock = try Lock.wait(file)
        defer { lock.release() }
        var auth: JSON = [:]
        if let data = try? Data(contentsOf: file) {
            guard let existing = decodeJSON(data) else { throw FridayError("omo's auth.json is not valid JSON.") }
            auth = existing
        }
        guard (auth[provider] as? NSDictionary) != (entry as NSDictionary?) else { return }
        auth[provider] = entry
        try save(auth, to: file)
    }

    static func chatGPTCredentials() async throws -> ChatGPT {
        let missing = FridayError("Sign in to ChatGPT in omo first.")
        guard let current = chatGPT else { throw missing }
        guard current.needsRenewal() else { return current }
        let file = self.file
        let deadline = Date().addingTimeInterval(10)
        var acquired: Lock?
        while acquired == nil {
            try Task.checkCancellation()
            acquired = try Lock.attempt(file)
            if acquired == nil {
                guard Date() < deadline else { throw Lock.busy }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        let lock = acquired!
        defer { lock.release() }
        guard let latest = ChatGPT(decodeJSON(try Data(contentsOf: file))?[chatGPTProvider] as? JSON) else { throw missing }
        guard latest.needsRenewal() else { return latest }

        var request = URLRequest(url: Config.omoChatGPTTokenURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = encodeJSON([
            "grant_type": "refresh_token", "refresh_token": latest.refresh,
            "client_id": "app_EMoamEEZ73f0CkXaXp7hrann",
        ])
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 8
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        guard status == 200, let reply = decodeJSON(data),
              let access = reply["access_token"] as? String, !access.isEmpty,
              let lifetime = reply["expires_in"] as? Double, lifetime > 0 else {
            throw FridayError("Could not renew ChatGPT sign-in. Check your sign-in in omo.", status: status)
        }
        guard lock.owned else { throw FridayError("Lost the lock on omo's sign-ins.") }
        return try writeChatGPT(file: file, access: access, refresh: reply["refresh_token"] as? String ?? latest.refresh,
                                expires: (Date().timeIntervalSince1970 + lifetime) * 1000)
    }

    static func writeChatGPT(file: URL, access: String, refresh: String, expires: Double) throws -> ChatGPT {
        guard var auth = decodeJSON(try Data(contentsOf: file)), var entry = auth[chatGPTProvider] as? JSON else {
            throw FridayError("Could not read ChatGPT sign-in in omo.")
        }
        entry["access"] = access
        entry["refresh"] = refresh
        entry["expires"] = NSNumber(value: Int64(expires))
        auth[chatGPTProvider] = entry
        guard let updated = ChatGPT(entry) else { throw FridayError("Could not update ChatGPT sign-in in omo.") }
        try save(auth, to: file)
        return updated
    }

    private static func save(_ auth: JSON, to file: URL) throws {
        let output = try JSONSerialization.data(withJSONObject: auth, options: [.prettyPrinted, .withoutEscapingSlashes])
        let fm = FileManager.default
        let scratch = file.deletingLastPathComponent().appendingPathComponent(".auth-\(UUID())")
        defer { try? fm.removeItem(at: scratch) }
        guard fm.createFile(atPath: scratch.path, contents: output, attributes: [.posixPermissions: 0o600]),
              rename(scratch.path, file.path) == 0 else {
            throw FridayError("Could not save omo's sign-ins.")
        }
    }
}
