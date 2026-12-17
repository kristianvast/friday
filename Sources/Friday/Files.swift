import Foundation

enum Files {
    private static let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
    private static let blocked = [".ssh", ".gnupg", ".aws", ".private", ".orbit-signing", ".netrc", ".config/gcloud", "Library", ".omo", ".friday"] // AUDIT F2: agent homes + cloud-coding key
    private static let skipped: Set<String> = [".git", "node_modules", ".build", "DerivedData", ".venv", "__pycache__", ".next"]
    private static let readLimit = 15_000

    static func resolve(_ raw: String) throws -> URL { // AUDIT F3: shared with Saved so remember(url=) honours the same policy
        let given = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = ((given.isEmpty ? "~" : given) as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded.hasPrefix("/") ? expanded : home + "/" + expanded).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path == home || url.path.hasPrefix(home + "/") else { throw FridayError("Friday reads only inside your home folder.") }
        guard !isPrivate(url.path) else { throw FridayError("That holds private keys or settings, so Friday doesn't read it.") }
        return url
    }

    private static func isPrivate(_ path: String) -> Bool {
        let relative = path == home ? "" : String(path.dropFirst(home.count + 1))
        let name = (path as NSString).lastPathComponent
        return name == ".env" || name.hasPrefix(".env.") || blocked.contains { relative == $0 || relative.hasPrefix($0 + "/") }
    }

    private static func failure(_ error: Error) -> JSON {
        ["error": (error as? FridayError)?.message ?? error.localizedDescription]
    }

    static func list(_ raw: String) -> JSON {
        do {
            let url = try resolve(raw)
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue else {
                return ["error": "No folder at \(url.path)."]
            }
            guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants]) else {
                return ["error": "Couldn't open \(url.path)."]
            }
            var entries: [String] = []
            var more = false
            while let item = walker.nextObject() as? URL {
                let folder = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if folder, skipped.contains(item.lastPathComponent) || isPrivate(item.path) { walker.skipDescendants(); continue }
                if folder, walker.level >= 3 { walker.skipDescendants() }
                guard entries.count < 400 else { more = true; break }
                entries.append(String(item.path.dropFirst(url.path.count + 1)) + (folder ? "/" : ""))
            }
            var result: JSON = ["folder": url.path, "entries": entries]
            if more { result["note"] = "Only the first 400 entries. List a subfolder for more." }
            return result
        } catch { return failure(error) }
    }

    static func read(_ raw: String, from line: Int) -> JSON {
        do {
            let url = try resolve(raw)
            let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            guard size <= 5_000_000 else { return ["error": "\(url.lastPathComponent) is too large to read."] }
            let data = try Data(contentsOf: url)
            guard !data.prefix(8000).contains(0), let text = String(data: data, encoding: .utf8) else {
                return ["error": "\(url.lastPathComponent) is not a text file."]
            }
            let lines = text.components(separatedBy: "\n")
            let first = min(max(1, line), max(1, lines.count))
            var chunk: [String] = []
            var length = 0
            for row in lines[(first - 1)...] {
                if length + row.count > readLimit, !chunk.isEmpty { break }
                chunk.append(row)
                length += row.count + 1
            }
            let last = first + chunk.count - 1
            var result: JSON = ["file": url.path, "lines": "\(first)-\(last) of \(lines.count)", "text": Capture.maskSecrets(chunk.joined(separator: "\n"))]
            if last < lines.count { result["next_line"] = last + 1 }
            return result
        } catch { return failure(error) }
    }

    static func search(_ raw: String, for query: String) -> JSON {
        guard !query.isEmpty else { return ["error": "Say what to search for."] }
        do {
            let url = try resolve(raw)
            let names = try lines("/usr/bin/mdfind", ["-onlyin", url.path, "-name", query], limit: 50, seconds: 5) { row in
                guard row.hasPrefix(url.path + "/"), !isPrivate(row) else { return nil }
                let relative = String(row.dropFirst(url.path.count + 1))
                return relative.split(separator: "/").contains { skipped.contains(String($0)) } ? nil : relative
            }.rows
            let excluded = (skipped.map { "--exclude-dir=\($0)" }) + ["--exclude-dir=Library", "--exclude-dir=.ssh", "--exclude-dir=.gnupg", "--exclude-dir=.omo", "--exclude-dir=.friday", "--exclude=.env", "--exclude=.env.*"]
            let text = try lines("/usr/bin/grep", ["-rnIiF", "-m", "5"] + excluded + ["--", query, url.path], limit: 100, seconds: names.isEmpty ? 15 : 3) { row in
                guard row.hasPrefix(url.path), !isPrivate(String(row.prefix { $0 != ":" })) else { return nil }
                return Capture.maskSecrets(String(row.dropFirst(url.path.count).drop { $0 == "/" }.prefix(300)))
            }
            var result: JSON = ["folder": url.path, "names": names, "matches": text.rows]
            if text.rows.count >= 100 { result["note"] = "Stopped at 100 text matches. Search a narrower folder or phrase." }
            else if text.timedOut { result["note"] = "Stopped reading file text early, so text matches are incomplete. Search a smaller folder for more." }
            else if names.isEmpty, text.rows.isEmpty { result["note"] = "No matches." }
            return result
        } catch { return failure(error) }
    }

    private static func lines(_ tool: String, _ arguments: [String], limit: Int, seconds: Double, keep: (String) -> String?) throws -> (rows: [String], timedOut: Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = Date().addingTimeInterval(seconds)
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { if process.isRunning { process.terminate() } }
        var buffer = Data()
        var rows: [String] = []
        while rows.count < limit {
            let data = pipe.fileHandleForReading.availableData
            if data.isEmpty { break }
            buffer.append(data)
            while let end = buffer.firstIndex(of: 10), rows.count < limit {
                let row = String(decoding: buffer[..<end], as: UTF8.self)
                buffer.removeSubrange(...end)
                if let kept = keep(row) { rows.append(kept) }
            }
        }
        if process.isRunning { process.terminate() }
        return (rows, rows.count < limit && Date() >= deadline)
    }

    static func selftest() -> Bool {
        let dir = URL(fileURLWithPath: home).appendingPathComponent(".friday-files-selftest-\(getpid())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixtures = ["README.md": "# Demo\nAlpha line\n", "docs/guide.md": "Beta needle\n", "docs/.git/config": "needle\n", ".env": "SECRET=needle\n"]
        for (name, text) in fixtures {
            let url = dir.appendingPathComponent(name)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        let entries = list(dir.path)["entries"] as? [String] ?? []
        let listed = entries.contains("README.md") && entries.contains("docs/guide.md") && !entries.contains { $0.contains(".git/") }
        let opened = (read(dir.path + "/README.md", from: 2)["text"] as? String)?.hasPrefix("Alpha line") == true
        let matches = search(dir.path, for: "NEEDLE")["matches"] as? [String] ?? []
        let found = matches == ["docs/guide.md:1:Beta needle"]
        let refused = ["~/.ssh/id_ed25519", "/etc/hosts", dir.path + "/.env", "~/Library/Keychains"].allSatisfy { read($0, from: 1)["error"] != nil }
        print("files: listed \(listed) \(entries) read \(opened) search \(found) \(matches) refused \(refused)")
        return listed && opened && found && refused
    }
}
