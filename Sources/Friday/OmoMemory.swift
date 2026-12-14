import CryptoKit
import Foundation

struct OmoMemory {
    struct Entry {
        let id: String
        let store: String
        let file: String
        let line: String
    }

    let agents: URL

    static var installed: OmoMemory? {
        if let path = Env.omoMemory { return OmoMemory(agents: URL(fileURLWithPath: path, isDirectory: true)) }
        guard Env.home == nil else { return nil }
        return OmoMemory(agents: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".omo/memory/agents", isDirectory: true))
    }

    func stores() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: agents.path)) ?? [])
            .filter { FileManager.default.fileExists(atPath: repo($0).appendingPathComponent(".git").path) }
            .sorted()
    }

    func repo(_ store: String) -> URL {
        agents.appendingPathComponent(store, isDirectory: true).appendingPathComponent("repo", isDirectory: true)
    }

    func store(forProject path: String) -> String? {
        let suffix = "-" + Self.hash(path).prefix(8)
        return stores().first { $0.hasSuffix(suffix) }
    }

    func isBusy(_ store: String) -> Bool {
        let root = repo(store)
        if FileManager.default.fileExists(atPath: root.appendingPathComponent(".git/index.lock").path) { return true }
        return Self.git(root, ["status", "--porcelain"]).map { !$0.isEmpty } ?? true
    }

    func entries(_ store: String) -> [Entry] {
        let root = repo(store)
        var files = ["system/self-aware.md", "system/human.md", "system/boundaries.md"]
        let people = root.appendingPathComponent("people")
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: people.path)) ?? []).sorted() where !name.hasPrefix(".") {
            files.append("people/\(name)/card.md")
        }
        return files.flatMap { file -> [Entry] in
            guard let text = try? String(contentsOf: root.appendingPathComponent(file), encoding: .utf8) else { return [] }
            return text.components(separatedBy: .newlines).compactMap { raw in
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard Self.isEntry(line) else { return nil }
                return Entry(id: "\(store)/\(file)#\(Self.hash(line).prefix(10))", store: store, file: file, line: line)
            }
        }
    }

    func notes(_ store: String) -> [(file: String, title: String, text: String)] {
        let root = repo(store).resolvingSymlinksInPath()
        let dir = root.appendingPathComponent("notes", isDirectory: true)
        guard let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
        var found: [(file: String, title: String, text: String)] = []
        while let url = walker.nextObject() as? URL {
            guard url.pathExtension == "md" else { continue }
            let file = String(url.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
            guard file.range(of: #"^notes/facts/\d{4}-\d{2}\.md$"#, options: .regularExpression) == nil,
                  let raw = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let (meta, body) = Self.frontmatter(raw)
            let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let description = meta.first { $0.hasPrefix("description:") }.map { String($0.dropFirst(12)).trimmingCharacters(in: .whitespaces) } ?? ""
            let title = description.hasPrefix("\"") ? (try? JSONDecoder().decode(String.self, from: Data(description.utf8))) ?? description : description
            found.append((file, title.isEmpty ? url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "-", with: " ") : title, text))
        }
        return found.sorted { $0.file < $1.file }
    }

    @discardableResult
    func apply(_ store: String, removing: [Entry], edits: [(file: String, title: String?, text: String?)]) -> Bool {
        guard !removing.isEmpty || !edits.isEmpty else { return true }
        guard !isBusy(store) else { return false }
        let lockFile = agents.appendingPathComponent(store).appendingPathComponent("runtime/locks/git-activity.flock")
        guard FileManager.default.fileExists(atPath: lockFile.deletingLastPathComponent().path) else {
            return write(store, removing: removing, edits: edits)
        }
        let fd = open(lockFile.path, O_RDWR | O_CREAT, 0o644)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { return false }
        defer { flock(fd, LOCK_UN) }
        return write(store, removing: removing, edits: edits)
    }

    private func write(_ store: String, removing: [Entry], edits: [(file: String, title: String?, text: String?)]) -> Bool {
        let root = repo(store)
        var changed: [String] = []
        for (file, group) in Dictionary(grouping: removing, by: \.file) {
            let url = root.appendingPathComponent(file)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let drop = Set(group.map(\.line))
            let kept = text.components(separatedBy: "\n").filter { !drop.contains($0.trimmingCharacters(in: .whitespaces)) }
            let body = kept.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
            if (try? body.write(to: url, atomically: true, encoding: .utf8)) != nil { changed.append(file) }
        }
        for edit in edits {
            let url = root.appendingPathComponent(edit.file)
            guard edit.file.hasPrefix("notes/"), !edit.file.contains(".."), let raw = try? String(contentsOf: url, encoding: .utf8) else { continue }
            guard let text = edit.text else {
                if (try? FileManager.default.removeItem(at: url)) != nil { changed.append(edit.file) }
                continue
            }
            var meta = Self.frontmatter(raw).meta
            if let title = edit.title {
                let encoder = JSONEncoder()
                encoder.outputFormatting = .withoutEscapingSlashes
                let description = String(decoding: (try? encoder.encode(title)) ?? Data("\"note\"".utf8), as: UTF8.self)
                meta = ["description: \(description)"] + meta.filter { !$0.hasPrefix("description:") }
            }
            let body = (["---"] + meta + ["---", text]).joined(separator: "\n") + "\n"
            if (try? body.write(to: url, atomically: true, encoding: .utf8)) != nil { changed.append(edit.file) }
        }
        guard !changed.isEmpty else { return true }
        let committed = Self.git(root, ["add", "--"] + changed) != nil
            && Self.git(root, ["-c", "user.name=Friday dream", "-c", "user.email=friday@local", "commit", "-q",
                               "-m", "chore(friday-dream): move memory between Friday and this project"]) != nil
        if !committed {
            _ = Self.git(root, ["reset", "-q", "--"] + changed)
            _ = Self.git(root, ["checkout", "-q", "--"] + changed)
            Log.write("memory: omo store \(store) refused the dream's commit; left unchanged")
        }
        return committed
    }

    func projects(candidates: [String]) -> [(store: String, path: String)] {
        let byHash = Dictionary(candidates.map { (String(Self.hash($0).prefix(8)), $0) }, uniquingKeysWith: { first, _ in first })
        return stores().compactMap { store in
            guard let hash = store.split(separator: "-").last, let path = byHash[String(hash)] else { return nil }
            return (store, path)
        }
    }

    func fingerprint(_ store: String) -> String {
        Self.git(repo(store), ["rev-parse", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func frontmatter(_ raw: String) -> (meta: [String], body: String) {
        let lines = raw.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return ([], raw) }
        return (Array(lines[1..<end]), lines[(end + 1)...].joined(separator: "\n"))
    }

    private static func isEntry(_ line: String) -> Bool {
        if line.hasPrefix("- [YYYY") || line == "IDENTITY: The person you work with." { return false }
        return line.hasPrefix("- [") || ["IDENTITY:", "ATTRIBUTE:", "INSTRUCTION:", "RELATIONSHIP:"].contains { line.hasPrefix($0) }
    }

    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func git(_ root: URL, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = root
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
        } catch {
            return nil
        }
    }
}
