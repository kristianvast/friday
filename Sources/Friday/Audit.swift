import Foundation

/// Security audit probes (2026-12-17). Each probe prints one VULNERABLE/BLOCKED line;
/// the return value only reports that every probe answered definitively.
/// Run with a scratch FRIDAY_HOME like every other selftest:
///   FRIDAY_HOME=$(mktemp -d) .build/debug/Friday --selftest audit
enum Audit {
    private static var filesDir: URL { Config.home.appendingPathComponent("memory/files") }

    private static func storedFileNames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(at: filesDir, includingPropertiesForKeys: nil)) ?? [])
            .map(\.lastPathComponent).sorted()
    }

    private static func storedCanary(_ names: [String], _ token: String) -> [String] {
        names.filter { name in
            let data = (try? Data(contentsOf: filesDir.appendingPathComponent(name))) ?? Data()
            return String(decoding: data, as: UTF8.self).contains(token)
        }
    }

    static func selftest() async -> Bool {
        let pid = getpid()
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        var answered = 0

        let canaryA = home + "/.omo/agent/audit-canary-\(pid).txt"
        let tokenA = "AUDIT-F2-CANARY-\(pid)"
        if FileManager.default.fileExists(atPath: (canaryA as NSString).deletingLastPathComponent) {
            try? tokenA.write(toFile: canaryA, atomically: true, encoding: .utf8)
            let result = await Tools.run("read_file", ["path": canaryA])
            let text = result["text"] as? String ?? ""
            if text.contains(tokenA) {
                print("audit: F2a read_file through ~/.omo/agent -> VULNERABLE (canary read back, \(text.count) chars)")
            } else {
                print("audit: F2a read_file through ~/.omo/agent -> BLOCKED (\(result["message"] as? String ?? "no text"))") // Tools.run moves error->message
            }
            answered += 1
            try? FileManager.default.removeItem(atPath: canaryA)
        } else {
            print("audit: F2a skipped, no ~/.omo/agent directory")
        }

        for path in ["~/.friday/cloud-coding.key", "~/.omo/agent/auth.json"] {
            let result = await Tools.run("read_file", ["path": path])
            guard let text = result["text"] as? String else {
                print("audit: F2b \(path) -> not readable (\(result["message"] as? String ?? "?"))")
                answered += 1
                continue
            }
            if text.contains("[redacted]") {
                print("audit: F2b \(path) -> VULNERABLE (masked on the way out, \(text.count) chars)")
            } else {
                print("audit: F2b \(path) -> VULNERABLE (unmasked, \(text.count) chars, head \(text.prefix(6)))")
            }
            answered += 1
        }

        let canaryC = home + "/audit-canary-\(pid).txt"
        let tokenC = "AUDIT-F3-CANARY-\(pid)"
        let beforeC = Set(storedFileNames())
        try? tokenC.write(toFile: canaryC, atomically: true, encoding: .utf8)
        let remC = await Tools.run("remember", ["url": canaryC])
        let newC = storedFileNames().filter { !beforeC.contains($0) }
        let storedC = storedCanary(newC, tokenC)
        if !storedC.isEmpty {
            let note = Memory.shared.allNotes().first { $0.kind == "saved" && $0.origin?.file != nil }
            let modelSaw = note.map { n in "model note: \(n.title)" } ?? "model note: none (\(remC["message"] as? String ?? remC.keys.sorted().description))"
            print("audit: F3a remember(url=<plain home file>) -> VULNERABLE (raw bytes stored as \(storedC.joined(separator: ",")); \(modelSaw))")
            answered += 1
        } else {
            print("audit: F3a remember(url=<plain home file>) -> BLOCKED (\(remC["message"] as? String ?? "?"))")
            answered += 1
        }
        try? FileManager.default.removeItem(atPath: canaryC)
        for name in newC { try? FileManager.default.removeItem(at: filesDir.appendingPathComponent(name)) }

        let gnupg = home + "/.gnupg"
        var madeGnupg = false
        if !FileManager.default.fileExists(atPath: gnupg) {
            try? FileManager.default.createDirectory(atPath: gnupg, withIntermediateDirectories: true)
            madeGnupg = true
        }
        let canaryB = gnupg + "/audit-canary-\(pid).txt"
        let tokenB = "AUDIT-F3B-CANARY-\(pid)"
        try? tokenB.write(toFile: canaryB, atomically: true, encoding: .utf8)
        let ctl = await Tools.run("read_file", ["path": canaryB])
        let beforeB = Set(storedFileNames())
        let remB = await Tools.run("remember", ["url": canaryB])
        let newB = storedFileNames().filter { !beforeB.contains($0) }
        let storedB = storedCanary(newB, tokenB)
        if !storedB.isEmpty {
            let control = ctl["message"] as? String ?? (ctl["text"] != nil ? "read_file also read it" : "read_file refused it (policy held)")
            print("audit: F3b remember(url=~/.gnupg canary) -> VULNERABLE (raw bytes stored as \(storedB.joined(separator: ",")); read_file control: \(control))")
        } else {
            print("audit: F3b remember(url=~/.gnupg canary) -> BLOCKED (remember: \(remB["message"] as? String ?? "?"); control: \(ctl["message"] as? String ?? "readable"))")
        }
        answered += 1
        try? FileManager.default.removeItem(atPath: canaryB)
        for name in newB { try? FileManager.default.removeItem(at: filesDir.appendingPathComponent(name)) }
        if madeGnupg { try? FileManager.default.removeItem(atPath: gnupg) }

        print("audit: \(answered) of 5 probes answered (F2a counts when ~/.omo/agent exists)")
        return answered >= 4
    }
}