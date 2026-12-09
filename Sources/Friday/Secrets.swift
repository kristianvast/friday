import Foundation
import Security

/// Secrets that don't belong in a settings file (Google sign-ins, the GitHub token), as JSON in
/// `secrets.json` (0600) under `Config.home`, like `account.json`. They used to sit in one Keychain item, which macOS
/// asks for again on every differently signed build and sometimes refuses outright (-25293), so a saved sign-in read
/// as "not connected". That item is copied over once, the first time it can be read.
enum Secrets {
    static var file: URL { Config.home.appendingPathComponent("secrets.json") }

    private static let lock = NSLock()
    private static var cache: [String: String]?
    private static var triedKeychain = false

    static func read(_ key: String) -> String? {
        lock.withLock { load()[key] }
    }

    /// Drops the in-memory copy so a value written by another Friday process is seen.
    static func reload() {
        lock.withLock { cache = nil }
    }

    @discardableResult
    static func write(_ value: String, _ key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        cache = nil
        var all = load()
        if all[key] == (value.isEmpty ? nil : value) { return true }
        all[key] = value.isEmpty ? nil : value
        guard save(all) else { return false }
        cache = all
        return true
    }

    private static func load() -> [String: String] {
        if let cache { return cache }
        var all: [String: String] = [:]
        if let data = FileManager.default.contents(atPath: file.path) {
            if let stored = try? JSONDecoder().decode([String: String].self, from: data) { all = stored } else { Log.write("secrets: could not read secrets.json") }
        } else if let legacy = keychain(), !legacy.isEmpty, save(legacy) {
            Log.write("secrets: moved \(legacy.count) secrets from the Keychain to secrets.json")
            all = legacy
        }
        cache = all
        return all
    }

    private static func save(_ all: [String: String]) -> Bool {
        guard let data = try? JSONEncoder().encode(all),
              FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            Log.write("secrets: could not write secrets.json")
            return false
        }
        return true
    }

    /// The old Keychain item, tried once per launch while secrets.json doesn't exist yet. Selftests never touch it.
    private static func keychain() -> [String: String]? {
        guard !triedKeychain, Env.home == nil else { return nil }
        triedKeychain = true
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.kristianvastveit.friday.keys",
                                    kSecAttrAccount as String: "friday-secrets", kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            if status != errSecItemNotFound { Log.write("secrets: could not read the old Keychain item (\(status)); trying again next launch") }
            return nil
        }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    static func selftest() -> Bool {
        guard Env.home != nil else { print("secrets selftest: needs a scratch FRIDAY_HOME"); return false }
        try? FileManager.default.removeItem(at: file)
        reload()
        defer { try? FileManager.default.removeItem(at: file); reload() }
        guard read("a") == nil, write("one", "a"), write("two", "b"), read("a") == "one" else { print("secrets selftest: write failed"); return false }
        let mode = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.posixPermissions] as? Int
        guard mode == 0o600 else { print("secrets selftest: secrets.json is not 0600"); return false }
        guard write("", "a"), read("a") == nil else { print("secrets selftest: clear failed"); return false }
        reload()
        guard read("b") == "two", read("a") == nil else { print("secrets selftest: reload failed"); return false }
        print("secrets selftest: passed")
        return true
    }
}
