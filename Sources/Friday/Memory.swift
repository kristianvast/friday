import CryptoKit
import Foundation
import SQLite3

final class Memory: @unchecked Sendable {
    static let shared = Memory(home: Config.home, omo: .installed)

    struct Item: Identifiable, Equatable, Sendable {
        let id: String
        let kind: String
        let title: String
        let text: String
        let updated: Double
        var links: [String] = []
        var origin: Origin?
    }

    struct Origin: Equatable, Sendable {
        var source: String?
        var collection: String?
        var file: String?
        var project: String?
        var mirror: String?
    }

    struct Commit: Identifiable, Equatable, Sendable {
        let id: String
        let date: String
        let message: String
    }

    typealias Structured = (_ instruction: String, _ prompt: String) async throws -> JSON

    private struct DreamState: Codable {
        var lastDreamAt: Double = 0
        var omoSeen: [String] = []
        var omoIndexed: [String: String] = [:]
        var omoMirror: [String: String] = [:]

        init() {}

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            lastDreamAt = try values.decodeIfPresent(Double.self, forKey: .lastDreamAt) ?? 0
            omoSeen = try values.decodeIfPresent([String].self, forKey: .omoSeen) ?? []
            omoIndexed = try values.decodeIfPresent([String: String].self, forKey: .omoIndexed) ?? [:]
            omoMirror = try values.decodeIfPresent([String: String].self, forKey: .omoMirror) ?? [:]
        }
    }

    private struct RecallState: Codable {
        var since: Double
        var last: [String: Double] = [:]
    }

    struct IndexedDoc {
        let item: Item
        let titleTerms: [String: Int]
        let bodyTerms: [String: Int]
        let length: Int
    }

    private let home: URL
    private let omo: OmoMemory?
    let root: URL
    private let notesDir: URL
    private let peopleDir: URL
    private let sessionsDir: URL
    private let inboxDir: URL
    private let coreFile: URL
    private let archiveFile: URL
    private let dreamStateFile: URL
    private let recallFile: URL
    let filesDir: URL
    private var recallState: RecallState?
    private let lock = NSRecursiveLock()
    private let gitQueue = DispatchQueue(label: "friday.memory.git", qos: .utility)
    private var cachedDocs: [IndexedDoc]?
    private var dreaming = false

    private static let coreLimit = 2000
    private static let projectsPerDream = 5
    private static let validKinds: Set<String> = ["fact", "preference", "procedure", "person", "meeting", "saved", "lesson", "project"]

    init(home: URL, omo: OmoMemory? = nil) {
        self.home = home
        self.omo = omo
        root = home.appendingPathComponent("memory", isDirectory: true)
        notesDir = root.appendingPathComponent("notes", isDirectory: true)
        peopleDir = root.appendingPathComponent("people", isDirectory: true)
        sessionsDir = root.appendingPathComponent("sessions", isDirectory: true)
        inboxDir = root.appendingPathComponent("inbox", isDirectory: true)
        coreFile = root.appendingPathComponent("core.md")
        archiveFile = root.appendingPathComponent("ARCHIVE.md")
        dreamStateFile = root.appendingPathComponent(".dream-state.json")
        recallFile = root.appendingPathComponent(".recall-state.json")
        filesDir = root.appendingPathComponent("files", isDirectory: true)
        bootstrap()
    }

    private func bootstrap() {
        let fm = FileManager.default
        for dir in [root, notesDir, peopleDir, sessionsDir, inboxDir, filesDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let gitignore = root.appendingPathComponent(".gitignore")
        let ignored = (try? String(contentsOf: gitignore, encoding: .utf8)) ?? ""
        let missing = [".dream-state.json", ".recall-state.json", "files/"].filter { !ignored.components(separatedBy: .newlines).contains($0) }
        if !missing.isEmpty {
            let sep = ignored.isEmpty || ignored.hasSuffix("\n") ? "" : "\n"
            try? (ignored + sep + missing.joined(separator: "\n") + "\n").write(to: gitignore, atomically: true, encoding: .utf8)
        }
        let gitDir = root.appendingPathComponent(".git")
        let freshRepo = !fm.fileExists(atPath: gitDir.path)
        if freshRepo {
            _ = runGit(["init", "-q"])
            _ = runGit(["config", "user.name", "Friday"])
            _ = runGit(["config", "user.email", "friday@local"])
        }
        if !fm.fileExists(atPath: coreFile.path) {
            let migrated = migrateLegacy()
            if !fm.fileExists(atPath: coreFile.path) {
                try? "".write(to: coreFile, atomically: true, encoding: .utf8)
            }
            scheduleCommit(migrated ? "chore(memory): migrate legacy memory store" : "chore(memory): initialize memory repo")
            flushGit()
        } else if freshRepo {
            scheduleCommit("chore(memory): initialize memory repo")
            flushGit()
        }
    }

    private func migrateLegacy() -> Bool {
        let fm = FileManager.default
        let oldCoreFile = home.appendingPathComponent("core.md")
        let oldProfileFile = home.appendingPathComponent("profile.md")
        let oldSQLite = home.appendingPathComponent("memory.sqlite")
        let oldCore = (try? String(contentsOf: oldCoreFile, encoding: .utf8)) ?? ""
        let oldProfile = (try? String(contentsOf: oldProfileFile, encoding: .utf8)) ?? ""
        var migrated = false

        var mergedLines: [String] = []
        var seenLines = Set<String>()
        for block in [oldProfile, oldCore] {
            for raw in block.components(separatedBy: .newlines) {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let normalized = trimmed.lowercased()
                if seenLines.insert(normalized).inserted { mergedLines.append(trimmed) }
            }
        }
        if !mergedLines.isEmpty {
            let merged = String(mergedLines.joined(separator: "\n").prefix(Self.coreLimit))
            try? merged.write(to: coreFile, atomically: true, encoding: .utf8)
            migrated = true
        }

        if fm.fileExists(atPath: oldSQLite.path) {
            var db: OpaquePointer?
            if sqlite3_open_v2(oldSQLite.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db {
                defer { sqlite3_close(db) }
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT kind, text, created FROM memories ORDER BY id", -1, &stmt, nil) == SQLITE_OK, let stmt {
                    defer { sqlite3_finalize(stmt) }
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let kind = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? "fact"
                        let text = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                        let created = sqlite3_column_double(stmt, 2)
                        if writeNoteLocked(kind: kind, title: nil, text: text, at: created > 0 ? created : Date().timeIntervalSince1970) != nil {
                            migrated = true
                        }
                    }
                }
                var sessStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT ended, summary FROM sessions ORDER BY id DESC LIMIT 30", -1, &sessStmt, nil) == SQLITE_OK, let sessStmt {
                    defer { sqlite3_finalize(sessStmt) }
                    var rows: [(Double, String)] = []
                    while sqlite3_step(sessStmt) == SQLITE_ROW {
                        let ended = sqlite3_column_double(sessStmt, 0)
                        let summary = sqlite3_column_text(sessStmt, 1).map { String(cString: $0) } ?? ""
                        if !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            rows.append((ended > 0 ? ended : Date().timeIntervalSince1970, summary))
                        }
                    }
                    for (ended, summary) in rows.reversed() {
                        appendSessionLocked(summary, at: Date(timeIntervalSince1970: ended))
                        migrated = true
                    }
                }
            }
        }
        cachedDocs = nil
        return migrated
    }

    var core: String {
        get {
            lock.lock()
            defer { lock.unlock() }
            return (try? String(contentsOf: coreFile, encoding: .utf8)) ?? ""
        }
        set {
            let written = lock.withLock { writeCoreLocked(newValue) }
            if written { scheduleCommit("chore(memory): update core.md") }
        }
    }

    @discardableResult
    func add(kind: String, text: String, title: String? = nil, inbox: Bool = true, origin: Origin? = nil) -> Bool {
        let normalizedKind = kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedKind == "core" {
            let cleaned = Self.cleanText(text)
            guard !cleaned.isEmpty else { return false }
            let existing = core.trimmingCharacters(in: .whitespacesAndNewlines)
            if existing.lowercased().contains(cleaned.lowercased()) { return false }
            core = existing.isEmpty ? "- \(cleaned)" : "\(existing)\n- \(cleaned)"
            return true
        }
        lock.lock()
        let saved = writeNoteLocked(kind: normalizedKind, title: title, text: text, at: Date().timeIntervalSince1970, inbox: inbox, origin: origin)
        if saved != nil { cachedDocs = nil }
        lock.unlock()
        guard let item = saved else { return false }
        scheduleCommit("feat(memory): remember \(item.title.prefix(60))")
        return true
    }

    @discardableResult
    func update(id: String, text: String, title: String? = nil) -> Bool {
        lock.lock()
        guard let url = resolveSafeURL(id), let existing = readItem(at: url, relPath: id) else {
            lock.unlock()
            return false
        }
        let ok = rewriteLocked(existing, title: title, text: text)
        if ok { cachedDocs = nil }
        lock.unlock()
        if ok { scheduleCommit("chore(memory): update \(id)") }
        return ok
    }

    @discardableResult
    func delete(id: String) -> Bool {
        lock.lock()
        guard let url = resolveSafeURL(id), FileManager.default.fileExists(atPath: url.path) else {
            lock.unlock()
            return false
        }
        let ok = (try? FileManager.default.removeItem(at: url)) != nil
        if ok { cachedDocs = nil }
        lock.unlock()
        if ok { scheduleCommit("chore(memory): delete \(id)") }
        return ok
    }

    func allNotes() -> [Item] {
        lock.lock()
        defer { lock.unlock() }
        return loadIndexLocked().map(\.item).sorted { $0.updated == $1.updated ? $0.id < $1.id : $0.updated > $1.updated }
    }

    func recent(limit: Int) -> [Item] {
        Array(allNotes().prefix(max(0, limit)))
    }

    func procedures(limit: Int) -> [Item] {
        Array(allNotes().filter { $0.kind == "procedure" }.prefix(max(0, limit)))
    }

    func recentSessions(limit: Int) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let files = (try? FileManager.default.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil)) ?? []
        let mdFiles = files.filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        var lines: [String] = []
        for file in mdFiles {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let day = file.deletingPathExtension().lastPathComponent
            let entries = text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.hasPrefix("- ") }
                .map { String($0.dropFirst(2)) }
            for entry in entries.reversed() {
                lines.append("[\(day)] \(entry)")
                if lines.count >= limit { return lines }
            }
        }
        return lines
    }

    func search(_ query: String, limit: Int = 8) -> [Item] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "*" else { return recent(limit: limit) }
        return scoredSearch(trimmed, limit: limit).map(\.item)
    }

    func passiveRecall(for query: String, excluding: inout Set<String>, limit: Int = 3,
                       surprise: Bool = Int.random(in: 0..<5) == 0) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let queryTerms = Self.tokenize(trimmed)
        guard !queryTerms.isEmpty else { return "" }

        var lines: [String] = []
        let noteHits = scoredSearch(trimmed, limit: limit + excluding.count)
            .filter { $0.score >= 0.9 && !excluding.contains($0.item.id) }
            .prefix(limit)
        var recalled: [String] = []
        for hit in noteHits {
            excluding.insert(hit.item.id)
            recalled.append(hit.item.id)
            let snippet = String(hit.item.text.prefix(220))
            lines.append("- [\(hit.item.kind) · \(hit.item.id)] \(hit.item.title): \(snippet)\(Self.originNote(hit.item))")
        }
        var linkedLines: [String] = []
        for (item, label) in linkedNotes(from: noteHits.map(\.item), excluding: excluding, surprise: surprise) {
            excluding.insert(item.id)
            recalled.append(item.id)
            linkedLines.append("- [\(label) · \(item.kind) · \(item.id)] \(item.title): \(String(item.text.prefix(160)))\(Self.originNote(item))")
        }
        markRecalled(recalled)

        let remaining = limit - lines.count
        if remaining > 0 {
            let match = queryTerms.prefix(6).map { "\"\(String($0.prefix(40)))\"*" }.joined(separator: " OR ")
            let after = Date().timeIntervalSince1970 - 7 * 86_400
            let rows = ActivityStore.shared.rows("""
                SELECT s.snapshot_id AS id, s.app, s.window_title AS title,
                    snippet(snapshots_fts, -1, '', '', ' … ', 20) AS excerpt
                FROM snapshots_fts JOIN snapshots s ON s.snapshot_id = snapshots_fts.rowid
                WHERE snapshots_fts MATCH ? AND s.last_seen_at >= ?
                ORDER BY rank, s.last_seen_at DESC LIMIT ?
                """, [match, after, remaining + 4])
            for row in rows {
                guard lines.count < limit, let sid = row["id"] as? Int else { continue }
                let key = "snapshot:\(sid)"
                guard excluding.insert(key).inserted else { continue }
                let app = row["app"] as? String ?? ""
                let title = row["title"] as? String ?? ""
                let excerpt = String((row["excerpt"] as? String ?? "").prefix(180))
                lines.append("- [screen #\(sid) · \(app)\(title.isEmpty ? "" : " — \(title)")] \(excerpt)")
            }
        }

        var kept: [String] = []
        var used = 0
        for line in lines + linkedLines where used + line.count < 1250 {
            kept.append(line)
            used += line.count + 1
        }
        guard !kept.isEmpty else { return "" }
        return Prompts.recalled(kept.joined(separator: "\n"))
    }

    private func linkedNotes(from hits: [Item], excluding: Set<String>, surprise: Bool) -> [(Item, String)] {
        guard !hits.isEmpty else { return [] }
        let byID = lock.withLock { Dictionary(uniqueKeysWithValues: loadIndexLocked().map { ($0.item.id, $0.item) }) }
        var taken = excluding.union(hits.map(\.id))
        var linked: [Item] = []
        for id in hits.flatMap(\.links) where linked.count < 2 && !taken.contains(id) {
            guard let item = byID[id] else { continue }
            linked.append(item)
            taken.insert(id)
        }
        var result = linked.map { ($0, "linked") }
        if surprise, let far = linked.flatMap(\.links).filter({ !taken.contains($0) }).compactMap({ byID[$0] }).randomElement() {
            if result.count == 2 { result.removeLast() }
            result.append((far, "surprise"))
        }
        return result
    }

    func recall(query: String, scope: String = "all", days: Int = 30) -> JSON {
        let kind = scope.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case "memory":
            let matches = search(trimmed, limit: trimmed.isEmpty || trimmed == "*" ? 50 : 10)
            if !trimmed.isEmpty, trimmed != "*" { markRecalled(matches.map(\.id)) }
            return ["memories": matches.map(Self.itemJSON)]
        case "recent":
            let minutes = Int(trimmed) ?? 30
            return Chronicle.recentActivity(minutes: minutes)
        case "summary":
            let period = trimmed.isEmpty ? "today" : trimmed
            return Chronicle.activitySummary(period: period)
        case "activity":
            guard !trimmed.isEmpty else { return Chronicle.recentActivity(minutes: 30) }
            return Chronicle.searchActivity(query: trimmed, days: days)
        default:
            let found = search(trimmed, limit: trimmed.isEmpty || trimmed == "*" ? 20 : 8)
            let memories = found.map(Self.itemJSON)
            if trimmed.isEmpty || trimmed == "*" {
                var result: JSON = ["memories": memories]
                if let recent = Chronicle.recentActivity(minutes: 30)["activity"] { result["activity"] = recent }
                return result
            }
            markRecalled(found.map(\.id))
            let activity = Chronicle.searchActivity(query: trimmed, days: days)
            var result: JSON = ["memories": memories]
            if let snaps = activity["snapshots"] { result["snapshots"] = snaps }
            if let summaries = activity["summaries"] { result["summaries"] = summaries }
            return result
        }
    }

    func recentCommits(limit: Int = 12) -> [Commit] {
        flushGit()
        let raw = runGit(["log", "-n", String(max(1, limit)), "--format=%h\t%as\t%s"]) ?? ""
        return raw.components(separatedBy: .newlines).compactMap { line in
            let parts = line.components(separatedBy: "\t")
            guard parts.count >= 3, !parts[0].isEmpty else { return nil }
            return Commit(id: parts[0], date: parts[1], message: parts[2...].joined(separator: "\t"))
        }
    }

    func flushGit() {
        gitQueue.sync {}
    }

    func learn(user: String, assistant: String, actions: [String]) async {
        guard user.count + assistant.count > 12 else { return }
        await extract(Prompts.memoryLearn, """
            Exchange:
            User: \(user.prefix(4000))
            Actions taken: \(actions.joined(separator: "; "))
            Friday: \(assistant.prefix(4000))
            """)
    }

    func learnWriting(app: String, window: String, input: String, dictated: Bool, text: String) async {
        await extract(Prompts.memoryWriting, """
            Edit:
            App: \(app)
            Window title: \(window)
            Input: \(Capture.maskSecrets(String(input.prefix(2000))))
            Dictated: \(dictated)
            Their text: \(Capture.maskSecrets(String(text.prefix(3000))))
            """)
    }

    private func extract(_ instruction: String, _ source: String) async {
        let known = recent(limit: 40).map { "- [\($0.kind)] \($0.title): \($0.text)" }.joined(separator: "\n")
        let prompt = """
            Core memory:
            \(core)

            Already stored:
            \(known)

            \(source)
            """
        do {
            let reply = try await Vertex.structured(model: Config.memoryModel, instruction: instruction, prompt: prompt)
            for entry in (reply["memories"] as? [JSON]) ?? [] {
                guard let text = entry["text"] as? String else { continue }
                let kind = (entry["kind"] as? String) ?? "fact"
                let title = entry["title"] as? String
                if add(kind: kind, text: text, title: title) { Log.write("memory: learned \(text) (inbox)") }
            }
        } catch {
            Log.write("memory: learning failed: \(error.localizedDescription)")
        }
    }

    func consolidate(transcript: String) async {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 20 else { return }
        let existing = allNotes().filter { $0.kind != "meeting" && $0.origin?.mirror == nil }
        let stored = existing.prefix(120).map { "\($0.id) [\($0.kind)] \($0.title): \($0.text)" }.joined(separator: "\n")
        let prompt = """
            Core memory:
            \(core)

            Stored notes (id [kind] title: text):
            \(stored)

            Conversation transcript:
            \(trimmed.suffix(12000))
            """
        do {
            let reply = try await Vertex.structured(model: Config.memoryModel, instruction: Prompts.memoryConsolidate, prompt: prompt)
            applyConsolidation(reply, existing: existing)
            Log.write("memory: consolidated session")
        } catch {
            Log.write("memory: consolidation failed: \(error.localizedDescription)")
        }
    }

    func dream(force: Bool = false, structured: Structured? = nil) async -> Bool {
        let start: Bool = lock.withLock {
            guard !dreaming else { return false }
            if !force {
                let existing = loadIndexLocked().map(\.item)
                let currentCore = (try? String(contentsOf: coreFile, encoding: .utf8)) ?? ""
                let due = readDreamStateLocked().lastDreamAt < Self.lastNight().timeIntervalSince1970
                let needsWork = omo != nil || existing.count >= 6 || currentCore.count > 1400 || existing.contains { $0.id.hasPrefix("inbox/") }
                guard due && needsWork else { return false }
            }
            dreaming = true
            return true
        }
        guard start else { return false }
        defer {
            lock.withLock { dreaming = false }
        }
        let run: Structured = structured ?? { instruction, prompt in
            try await Vertex.structured(model: Config.memoryModel, instruction: instruction, prompt: prompt)
        }
        var changed = await liftFromOmo(structured ?? { instruction, prompt in
            try await Vertex.structured(model: Config.workerModel, instruction: instruction, prompt: prompt)
        })
        changed = mirrorFromOmo() || changed
        for _ in 0..<4 {
            guard let pass = await dreamPass(run) else { break }
            changed = pass.changed || changed
            if pass.inboxLeft == 0 || !pass.changed { break }
        }
        changed = await dreamProjects(structured) || changed
        lock.withLock {
            var state = readDreamStateLocked()
            state.lastDreamAt = Date().timeIntervalSince1970
            writeDreamStateLocked(state)
        }
        if changed { Log.write("memory: dream pass consolidated and shrank memory") }
        return changed
    }

    private func dreamPass(_ run: Structured) async -> (changed: Bool, inboxLeft: Int)? {
        let (existing, currentCore) = lock.withLock { (loadIndexLocked().map(\.item), (try? String(contentsOf: coreFile, encoding: .utf8)) ?? "") }
        let now = Date().timeIntervalSince1970
        let recalls = lock.withLock { recallStateLocked() }
        let line: (Item) -> String = { item in
            let age = Int((now - item.updated) / 86_400)
            let seen = recalls.last[item.id].map { "\(Int((now - $0) / 86_400))d ago" } ?? (item.updated < recalls.since ? "unknown" : "never")
            let project = item.origin?.project.map { " {project \($0)}" } ?? ""
            return "\(item.id) [\(item.kind)] (\(item.title)) {age \(age)d, recalled \(seen)}\(project): \(item.text)" + (item.links.isEmpty ? "" : " -> links: \(item.links.joined(separator: ", "))")
        }
        let notes = existing.filter { !$0.id.hasPrefix("inbox/") && $0.kind != "meeting" && $0.origin?.project == nil }
        let inbox = Array(existing.filter { $0.id.hasPrefix("inbox/") }.prefix(60))
        let notesText = notes.prefix(200).map(line).joined(separator: "\n")
        let inboxText = inbox.map(line).joined(separator: "\n")
        let sessionsText = recentSessions(limit: 10).joined(separator: "\n")
        let prompt = """
            Today: \(Self.dayString(Date()))
            Core memory (\(currentCore.count) chars, target <= 1500):
            \(currentCore)

            Notes (\(notes.count)):
            \(notesText)

            Inbox (\(inbox.count)):
            \(inboxText)

            Recent sessions:
            \(sessionsText)
            """
        do {
            let reply = try await run(Prompts.memoryDream, prompt)
            let counts = ["archive", "delete", "rewrite", "promote", "links"].map { "\($0) \((reply[$0] as? [Any])?.count ?? 0)" }
            Log.write("memory: dream reply: \(counts.joined(separator: ", "))")
            let changed = applyDream(reply, existing: notes + inbox, inbox: inbox.map(\.id))
            let inboxLeft = lock.withLock { loadIndexLocked().filter { $0.item.id.hasPrefix("inbox/") }.count }
            return (changed, inboxLeft)
        } catch {
            Log.write("memory: dream failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func liftFromOmo(_ run: Structured) async -> Bool {
        guard let omo else { return false }
        let seen = Set(lock.withLock { readDreamStateLocked().omoSeen })
        var present = Set<String>()
        var fresh: [OmoMemory.Entry] = []
        for store in omo.stores() {
            let entries = omo.entries(store)
            present.formUnion(entries.map(\.id))
            let unseen = entries.filter { !seen.contains($0.id) }
            if !unseen.isEmpty, !omo.isBusy(store) { fresh += unseen }
        }
        var done = seen.intersection(present)
        var liftedCount = 0
        var removedCount = 0
        let known = allNotes().filter { $0.kind != "meeting" }.prefix(200).map { "[\($0.kind)] \($0.title)" }.joined(separator: "\n")
        var batchStart = 0
        while batchStart < fresh.count {
            let batch = Array(fresh[batchStart..<min(batchStart + 60, fresh.count)])
            batchStart += 60
            let entriesText = batch.map { "\($0.id) (project \($0.store), \($0.file)): \($0.line)" }.joined(separator: "\n")
            let prompt = """
                Core memory:
                \(core)

                Stored notes:
                \(known)

                Entries (\(batch.count)):
                \(entriesText)
                """
            guard let reply = try? await run(Prompts.memoryLift, prompt) else {
                Log.write("memory: omo lift failed for \(batch.count) entries")
                continue
            }
            let byID = Dictionary(batch.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let lifts = (reply["lift"] as? [JSON] ?? []).compactMap { entry -> (OmoMemory.Entry, JSON)? in
                guard let id = entry["id"] as? String, let item = byID[id] else { return nil }
                return (item, entry)
            }
            let drops = (reply["drop"] as? [JSON] ?? []).compactMap { entry -> OmoMemory.Entry? in
                guard let id = entry["id"] as? String, let reason = entry["duplicate_of"] as? String,
                      !reason.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                return byID[id]
            }
            Log.write("memory: omo lift batch: \(batch.count) entries, lift \(lifts.count), drop \(drops.count)")
            for store in Set(batch.map(\.store)) {
                let storeLifts = lifts.filter { $0.0.store == store }
                let removing = storeLifts.map { $0.0 } + drops.filter { $0.store == store }
                guard omo.apply(store, removing: removing, edits: []) else { continue }
                done.formUnion(batch.filter { $0.store == store }.map(\.id))
                removedCount += removing.count
                for (_, entry) in storeLifts {
                    guard let text = entry["text"] as? String else { continue }
                    if add(kind: (entry["kind"] as? String) ?? "lesson", text: text, title: entry["title"] as? String, inbox: false) { liftedCount += 1 }
                }
            }
        }
        lock.withLock {
            var state = readDreamStateLocked()
            state.omoSeen = Array(done).sorted()
            writeDreamStateLocked(state)
        }
        if !fresh.isEmpty { Log.write("memory: omo lift: \(fresh.count) new entries, \(liftedCount) to notes, \(removedCount) taken out of project memory") }
        return liftedCount + removedCount > 0
    }

    private func projectCandidates() -> [String] {
        let fm = FileManager.default
        let user = fm.homeDirectoryForCurrentUser
        let projectsDir = user.appendingPathComponent("projects")
        let folders = ((try? fm.contentsOfDirectory(atPath: projectsDir.path)) ?? []).map { projectsDir.appendingPathComponent($0).path }
        return [user.path] + folders + allNotes().compactMap { $0.origin?.project }
    }

    private func mirrorFromOmo() -> Bool {
        guard let omo else { return false }
        let pairs = omo.projects(candidates: projectCandidates())
        let scanned = Set(pairs.map(\.store))
        let stores = Set(omo.stores())
        let sources = pairs.map { ($0.store, $0.path, omo.notes($0.store)) }
        var added = 0, updated = 0, removed = 0
        lock.lock()
        var state = readDreamStateLocked()
        var copies: [String: Item] = [:]
        for item in loadIndexLocked().map(\.item) {
            if let mirror = item.origin?.mirror { copies[mirror] = item }
        }
        let now = Date().timeIntervalSince1970
        for (store, path, notes) in sources {
            for note in notes {
                let id = "\(store)/\(note.file)"
                let hash = Self.mirrorHash(note.title, note.text)
                if let copy = copies.removeValue(forKey: id) {
                    guard state.omoMirror[id] != hash, rewriteLocked(copy, title: note.title, text: note.text) else { continue }
                    updated += 1
                } else if writeNoteLocked(kind: "fact", title: note.title, text: note.text, at: now, origin: Origin(project: path, mirror: id)) != nil {
                    added += 1
                }
                state.omoMirror[id] = hash
            }
        }
        for (id, copy) in copies {
            let store = String(id.prefix { $0 != "/" })
            guard scanned.contains(store) || !stores.contains(store), let url = resolveSafeURL(copy.id),
                  (try? FileManager.default.removeItem(at: url)) != nil else { continue }
            state.omoMirror[id] = nil
            removed += 1
        }
        writeDreamStateLocked(state)
        cachedDocs = nil
        lock.unlock()
        guard added + updated + removed > 0 else { return false }
        Log.write("memory: mirrored project memory: \(added) new, \(updated) changed, \(removed) gone")
        scheduleCommit("chore(dream): mirror project memory")
        return true
    }

    private func dreamProjects(_ stub: Structured?) async -> Bool {
        let notes = allNotes().filter { $0.kind != "meeting" && !$0.id.hasPrefix("inbox/") }
        let stores = Dictionary((omo?.projects(candidates: projectCandidates()) ?? []).map { ($0.path, $0.store) }, uniquingKeysWith: { first, _ in first })
        let seen = lock.withLock { readDreamStateLocked().omoIndexed }
        let due = Set(notes.compactMap { $0.origin?.project }).compactMap { path -> (path: String, latest: Double)? in
            guard FileManager.default.fileExists(atPath: path), seen[path] != projectPrint(path, store: stores[path], notes: notes) else { return nil }
            let committed = Double(OmoMemory.git(URL(fileURLWithPath: path), ["log", "-1", "--format=%ct"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
            return (path, max(committed, notes.filter { $0.origin?.project == path }.map(\.updated).max() ?? 0))
        }
        var changed = false
        for project in due.sorted(by: { $0.latest > $1.latest }).prefix(Self.projectsPerDream) {
            guard let result = await dreamProject(project.path, store: stores[project.path], stub: stub) else { continue }
            changed = result || changed
            let after = allNotes().filter { $0.kind != "meeting" && !$0.id.hasPrefix("inbox/") }
            let print = projectPrint(project.path, store: stores[project.path], notes: after)
            lock.withLock {
                var state = readDreamStateLocked()
                state.omoIndexed[project.path] = print
                writeDreamStateLocked(state)
            }
        }
        return changed
    }

    private func projectPrint(_ path: String, store: String?, notes: [Item]) -> String {
        let head = OmoMemory.git(URL(fileURLWithPath: path), ["rev-parse", "HEAD"]) ?? ""
        let own = notes.filter { $0.origin?.project == path }.map { "\($0.id)@\(Int($0.updated))" }.sorted()
        return String(OmoMemory.hash(([head, store.flatMap { omo?.fingerprint($0) } ?? ""] + own).joined(separator: "\n")).prefix(16))
    }

    private func dreamProject(_ path: String, store: String?, stub: Structured?) async -> Bool? {
        let notes = allNotes().filter { $0.origin?.project == path && $0.kind != "meeting" && !$0.id.hasPrefix("inbox/") }
        let summary = notes.first { $0.kind == "project" }
        let checked = notes.filter { $0.kind != "project" }
        let folder = URL(fileURLWithPath: path)
        let storeRoot = store.flatMap { omo?.repo($0) }
        let docs = ["AGENTS.md", "README.md"].lazy.compactMap { try? String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }.first ?? ""
        let commits = OmoMemory.git(folder, ["log", "-n", "30", "--format=%h %as %s"]) ?? ""
        let logs = storeRoot.map { root in
            ((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("notes/facts").path)) ?? [])
                .filter { $0.range(of: #"^\d{4}-\d{2}\.md$"#, options: .regularExpression) != nil }.sorted()
                .map { root.appendingPathComponent("notes/facts/\($0)").path }
        } ?? []
        let line: (Item) -> String = { item in
            let full = item.origin?.mirror.flatMap { mirror in storeRoot.map { $0.appendingPathComponent(Self.mirrorFile(mirror)).path } }
            let limit = full == nil ? 1500 : 700
            let more = item.text.count > limit ? " … (\(item.text.count) chars\(full.map { "; read_file \($0) for the rest" } ?? ""))" : ""
            return "\(item.id) [\(item.kind)] (\(item.title)) {\(item.origin?.mirror == nil ? "friday" : "omo")}: \(item.text.prefix(limit))\(more)"
        }
        let prompt = """
            Today: \(Self.dayString(Date()))
            Project folder: \(path)
            Project memory store: \(storeRoot?.path ?? "none")
            Current summary: \(summary.map { "\($0.title): \($0.text)" } ?? "none")

            Docs (AGENTS.md or README, first 4000 chars):
            \(docs.prefix(4000))

            Recent commits:
            \(commits)

            Raw fact logs in the store (read only when you need them):
            \(logs.joined(separator: "\n"))

            Notes (\(checked.count)):
            \(checked.map(line).joined(separator: "\n"))
            """
        let roots = [folder] + (storeRoot.map { [$0] } ?? [])
        let run: Structured = stub ?? { instruction, prompt in
            try await Vertex.structured(model: Config.workerModel, instruction: instruction, prompt: prompt, tools: Tools.reading,
                                        rounds: 6, runTool: Self.readingTool(in: roots), timeout: 180)
        }
        let reply: JSON
        do {
            reply = try await run(Prompts.memoryProject, prompt)
        } catch {
            Log.write("memory: project dream failed for \(path): \(error.localizedDescription)")
            return nil
        }
        Log.write("memory: project dream \(folder.lastPathComponent): rewrite \((reply["rewrite"] as? [Any])?.count ?? 0), delete \((reply["delete"] as? [Any])?.count ?? 0)")
        let byID = Dictionary(uniqueKeysWithValues: checked.map { ($0.id, $0) })
        var ownRewrite: [JSON] = []
        var ownArchive: [JSON] = []
        var edits: [String: [(item: Item, file: String, title: String?, text: String?)]] = [:]
        for entry in reply["rewrite"] as? [JSON] ?? [] {
            guard let id = entry["id"] as? String, let item = byID[id],
                  let text = (entry["text"] as? String).map(Self.cleanText), !text.isEmpty else { continue }
            let title = (entry["title"] as? String).map(Self.cleanTitle).flatMap { $0.isEmpty ? nil : $0 } ?? item.title
            if let mirror = item.origin?.mirror {
                edits[String(mirror.prefix { $0 != "/" }), default: []].append((item, Self.mirrorFile(mirror), title == item.title ? nil : title, text))
            } else {
                ownRewrite.append(["id": id, "title": title, "text": text])
            }
        }
        for entry in reply["delete"] as? [JSON] ?? [] {
            guard let id = entry["id"] as? String, let item = byID[id] else { continue }
            let reason = Self.cleanText((entry["reason"] as? String) ?? "stale")
            if let mirror = item.origin?.mirror {
                Log.write("memory: project dream deletes \(mirror) (\(item.title)): \(reason)")
                edits[String(mirror.prefix { $0 != "/" }), default: []].append((item, Self.mirrorFile(mirror), nil, nil))
            } else {
                ownArchive.append(["id": id, "reason": reason])
            }
        }
        var changed = applyDream(["rewrite": ownRewrite, "archive": ownArchive], existing: checked.filter { $0.origin?.mirror == nil }, inbox: [])
        for (store, list) in edits {
            guard let omo, omo.apply(store, removing: [], edits: list.map { ($0.file, $0.title, $0.text) }) else {
                Log.write("memory: \(store) is busy; its corrections wait for the next dream")
                continue
            }
            let written = Dictionary(omo.notes(store).map { ($0.file, Self.mirrorHash($0.title, $0.text)) }, uniquingKeysWith: { first, _ in first })
            lock.withLock {
                var state = readDreamStateLocked()
                for edit in list {
                    let id = "\(store)/\(edit.file)"
                    if let text = edit.text {
                        if rewriteLocked(edit.item, title: edit.title, text: text) { state.omoMirror[id] = written[edit.file] }
                    } else if let url = resolveSafeURL(edit.item.id), (try? FileManager.default.removeItem(at: url)) != nil {
                        state.omoMirror[id] = nil
                    }
                }
                writeDreamStateLocked(state)
                cachedDocs = nil
            }
            changed = true
        }
        if let entry = reply["summary"] as? JSON, let text = entry["text"] as? String, !Self.cleanText(text).isEmpty {
            let title = entry["title"] as? String
            if let summary {
                changed = (summary.text != Self.cleanText(text) && update(id: summary.id, text: text, title: title)) || changed
            } else if lock.withLock({ () -> Bool in
                let saved = writeNoteLocked(kind: "project", title: title, text: text, at: Date().timeIntervalSince1970, origin: Origin(project: path)) != nil
                if saved { cachedDocs = nil }
                return saved
            }) {
                changed = true
            }
        }
        if changed { scheduleCommit("chore(dream): check \(folder.lastPathComponent) memory against the project") }
        return changed
    }

    private static func readingTool(in roots: [URL]) -> (String, JSON) async -> JSON {
        let allowed = roots.map { $0.standardizedFileURL.resolvingSymlinksInPath().path }
        return { name, args in
            let path = ((args["path"] as? String ?? "") as NSString).expandingTildeInPath
            let target = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
            guard path.hasPrefix("/"), allowed.contains(where: { target == $0 || target.hasPrefix($0 + "/") }) else {
                return ["error": "The dream reads only inside \(allowed.joined(separator: " and "))."]
            }
            return await Tools.run(name, args)
        }
    }

    private static func mirrorFile(_ mirror: String) -> String {
        String(mirror.drop { $0 != "/" }.dropFirst())
    }

    private static func mirrorHash(_ title: String, _ text: String) -> String {
        String(OmoMemory.hash(cleanTitle(title) + "\n" + cleanText(text)).prefix(16))
    }

    private static func lastNight(_ now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let tonight = calendar.date(bySettingHour: 4, minute: 0, second: 0, of: now) ?? now
        return tonight <= now ? tonight : calendar.date(byAdding: .day, value: -1, to: tonight) ?? tonight
    }

    func agentRecall(query: String, project: String?, first: Bool = false) -> String {
        let summary = first ? allNotes().first { $0.kind == "project" && $0.origin?.project != nil && $0.origin?.project == project } : nil
        let hits = scoredSearch(query, limit: 16)
            .filter { $0.score >= 0.9 && $0.item.kind != "meeting" && $0.item.id != summary?.id
                && ($0.item.origin?.project == nil || $0.item.origin?.project == project) }
            .map(\.item)
        let ranked = hits.filter { $0.origin?.project != nil } + hits.filter { $0.origin?.project == nil }
        let items = (summary.map { [$0] } ?? []) + ranked.prefix(4)
        guard !items.isEmpty else { return "" }
        markRecalled(items.map(\.id))
        let lines = items.map { "- [\($0.kind) · \($0.id)] \($0.title): \(String($0.text.prefix($0.kind == "project" ? 600 : 220)))\(Self.originNote($0))" }
        return Prompts.recalled(lines.joined(separator: "\n"))
    }

    private func applyConsolidation(_ reply: JSON, existing: [Item]) {
        var changed = false
        lock.lock()
        if let summary = reply["summary"] as? String, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            appendSessionLocked(summary, at: Date())
            changed = true
        }
        let known = Set(existing.map(\.id))
        let removals = ((reply["delete"] as? [JSON]) ?? []).compactMap { entry -> (id: String, keeps: String)? in
            guard let id = entry["id"] as? String else { return nil }
            return (id, (entry["duplicate_of"] as? String) ?? "")
        }
        let removed = Set(removals.map(\.id))
        for removal in removals where known.contains(removal.id) && (removal.keeps.isEmpty
            || (known.contains(removal.keeps) && removal.id != removal.keeps && !removed.contains(removal.keeps))) {
            if let url = resolveSafeURL(removal.id), (try? FileManager.default.removeItem(at: url)) != nil {
                changed = true
            }
        }
        for change in (reply["rewrite"] as? [JSON]) ?? [] {
            guard let id = change["id"] as? String, known.contains(id),
                  let text = change["text"] as? String else { continue }
            let cleaned = Self.cleanText(text)
            guard !cleaned.isEmpty, let url = resolveSafeURL(id), let item = readItem(at: url, relPath: id) else { continue }
            let title = (change["title"] as? String).map(Self.cleanTitle).flatMap { $0.isEmpty ? nil : $0 } ?? item.title
            let md = Self.renderMarkdown(kind: item.kind, title: title, updated: Date().timeIntervalSince1970, body: cleaned, links: item.links, origin: item.origin)
            if (try? md.write(to: url, atomically: true, encoding: .utf8)) != nil { changed = true }
        }
        if changed { cachedDocs = nil }
        lock.unlock()
        if changed { scheduleCommit("chore(memory): consolidate session") }
    }

    private func applyDream(_ reply: JSON, existing: [Item], inbox: [String]) -> Bool {
        var changed = false
        let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        lock.lock()
        if let updated = reply["core"] as? String, !updated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           writeCoreLocked(updated) {
            changed = true
        }
        var archivedLines: [String] = []
        var archived = Set<String>()
        let today = Self.dayString(Date())
        let archive: (String, String) -> Void = { id, reason in
            guard let item = byID[id], let url = self.resolveSafeURL(id) else { return }
            try? FileManager.default.removeItem(at: url)
            archivedLines.append("- \(today) (\(id)): \(item.title) — \(String(item.text.prefix(180))) [\(reason)]")
            archived.insert(id)
            changed = true
        }
        for entry in (reply["archive"] as? [JSON]) ?? [] {
            guard let id = entry["id"] as? String, byID[id] != nil,
                  let url = resolveSafeURL(id), FileManager.default.fileExists(atPath: url.path) else { continue }
            archive(id, Self.cleanText((entry["reason"] as? String) ?? "archived"))
        }
        let removals = ((reply["delete"] as? [JSON]) ?? []).compactMap { entry -> (id: String, keeps: String)? in
            guard let id = entry["id"] as? String, let keeps = entry["duplicate_of"] as? String else { return nil }
            return (id, keeps)
        }
        let removed = Set(removals.map(\.id))
        for removal in removals where byID[removal.id] != nil && byID[removal.keeps] != nil
            && removal.id != removal.keeps && !removed.contains(removal.keeps) {
            if let url = resolveSafeURL(removal.id), (try? FileManager.default.removeItem(at: url)) != nil {
                changed = true
            }
        }
        for change in (reply["rewrite"] as? [JSON]) ?? [] {
            guard let id = change["id"] as? String, let item = byID[id],
                  let text = change["text"] as? String else { continue }
            let cleaned = Self.cleanText(text)
            guard !cleaned.isEmpty, let url = resolveSafeURL(id), FileManager.default.fileExists(atPath: url.path) else { continue }
            let title = (change["title"] as? String).map(Self.cleanTitle).flatMap { $0.isEmpty ? nil : $0 } ?? item.title
            let md = Self.renderMarkdown(kind: item.kind, title: title, updated: Date().timeIntervalSince1970, body: cleaned, links: item.links, origin: item.origin)
            if (try? md.write(to: url, atomically: true, encoding: .utf8)) != nil { changed = true }
        }
        let inboxSet = Set(inbox)
        var promoted = Set<String>()
        for entry in (reply["promote"] as? [JSON]) ?? [] {
            guard let id = entry["id"] as? String, inboxSet.contains(id), !archived.contains(id), let item = byID[id],
                  let url = resolveSafeURL(id), FileManager.default.fileExists(atPath: url.path) else { continue }
            let text = (entry["text"] as? String).flatMap { Self.cleanText($0).isEmpty ? nil : $0 } ?? item.text
            try? FileManager.default.removeItem(at: url)
            cachedDocs = nil
            changed = true
            if writeNoteLocked(kind: item.kind == "saved" ? "saved" : (entry["kind"] as? String)?.lowercased() ?? item.kind, title: (entry["title"] as? String) ?? item.title,
                               text: text, at: Date().timeIntervalSince1970, origin: item.origin) != nil {
                promoted.insert(id)
            }
        }
        for id in inbox where !promoted.contains(id) && !archived.contains(id) {
            archive(id, "not kept from inbox")
        }
        if !archivedLines.isEmpty {
            let existingArchive = (try? String(contentsOf: archiveFile, encoding: .utf8)) ?? "# Archive\n"
            let sep = existingArchive.hasSuffix("\n") ? "" : "\n"
            let next = existingArchive + sep + archivedLines.joined(separator: "\n") + "\n"
            try? next.write(to: archiveFile, atomically: true, encoding: .utf8)
        }
        cachedDocs = nil
        let live = Set(loadIndexLocked().map(\.item.id).filter { !$0.hasPrefix("inbox/") })
        for entry in (reply["links"] as? [JSON]) ?? [] {
            guard let id = entry["id"] as? String, live.contains(id), let targets = entry["links"] as? [String],
                  let url = resolveSafeURL(id), let item = readItem(at: url, relPath: id) else { continue }
            var next: [String] = []
            for target in targets where target != id && live.contains(target) && !next.contains(target) {
                next.append(target)
                if next.count == 4 { break }
            }
            guard next != item.links else { continue }
            let md = Self.renderMarkdown(kind: item.kind, title: item.title, updated: item.updated, body: item.text, links: next, origin: item.origin)
            if (try? md.write(to: url, atomically: true, encoding: .utf8)) != nil { changed = true }
        }
        cachedDocs = nil
        lock.unlock()
        if changed { scheduleCommit("chore(dream): consolidate and shrink memory") }
        return changed
    }

    private func rewriteLocked(_ item: Item, title: String?, text: String) -> Bool {
        let cleaned = Self.cleanText(text)
        guard !cleaned.isEmpty, let url = resolveSafeURL(item.id) else { return false }
        let nextTitle = title.map(Self.cleanTitle).flatMap { $0.isEmpty ? nil : $0 } ?? item.title
        let md = Self.renderMarkdown(kind: item.kind, title: nextTitle, updated: Date().timeIntervalSince1970, body: cleaned, links: item.links, origin: item.origin)
        return (try? md.write(to: url, atomically: true, encoding: .utf8)) != nil
    }

    private func writeCoreLocked(_ raw: String) -> Bool {
        let cleaned = String(Capture.maskSecrets(raw.replacingOccurrences(of: "\0", with: "")).prefix(Self.coreLimit))
        let previous = (try? String(contentsOf: coreFile, encoding: .utf8)) ?? ""
        guard cleaned != previous else { return false }
        try? cleaned.write(to: coreFile, atomically: true, encoding: .utf8)
        return true
    }

    private func writeNoteLocked(kind rawKind: String, title rawTitle: String?, text rawText: String, at timestamp: Double, inbox: Bool = false, origin: Origin? = nil) -> Item? {
        let cleaned = Self.cleanText(rawText)
        guard !cleaned.isEmpty else { return nil }
        let kind = Self.validKinds.contains(rawKind) ? rawKind : "fact"
        let folder = inbox ? "inbox" : kind == "person" ? "people" : "notes"
        let dir = inbox ? inboxDir : kind == "person" ? peopleDir : notesDir
        let lowered = cleaned.lowercased()
        if loadIndexLocked().contains(where: { $0.item.text.lowercased() == lowered }) { return nil }

        let title = rawTitle.map(Self.cleanTitle).flatMap { $0.isEmpty ? nil : $0 } ?? Self.deriveTitle(from: cleaned)
        let rawSlug = Self.slug(title)
        let baseSlug = rawSlug.isEmpty ? "note" : rawSlug
        var slug = baseSlug
        var suffix = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(slug).md").path) {
            slug = "\(baseSlug)-\(suffix)"
            suffix += 1
        }
        let rel = "\(folder)/\(slug).md"
        let url = dir.appendingPathComponent("\(slug).md")
        let md = Self.renderMarkdown(kind: kind, title: title, updated: timestamp, body: cleaned, origin: origin)
        guard (try? md.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        return Item(id: rel, kind: kind, title: title, text: cleaned, updated: timestamp, origin: origin)
    }

    private func appendSessionLocked(_ summary: String, at date: Date) {
        let cleaned = Self.cleanText(summary)
        guard !cleaned.isEmpty else { return }
        let day = Self.dayString(date)
        let file = sessionsDir.appendingPathComponent("\(day).md")
        let existing = (try? String(contentsOf: file, encoding: .utf8)) ?? "# Sessions \(day)\n"
        if existing.contains(cleaned) { return }
        let sep = existing.hasSuffix("\n") ? "" : "\n"
        let next = existing + sep + "- \(cleaned)\n"
        try? next.write(to: file, atomically: true, encoding: .utf8)
    }

    private func loadIndexLocked() -> [IndexedDoc] {
        if let cachedDocs { return cachedDocs }
        var docs: [IndexedDoc] = []
        for (folder, dir) in [("notes", notesDir), ("people", peopleDir), ("inbox", inboxDir)] {
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for file in files where file.pathExtension == "md" {
                let rel = "\(folder)/\(file.lastPathComponent)"
                guard let item = readItem(at: file, relPath: rel) else { continue }
                docs.append(Self.indexed(item))
            }
        }
        cachedDocs = docs
        return docs
    }

    private func scoredSearch(_ query: String, limit: Int) -> [(item: Item, score: Double)] {
        lock.lock()
        let docs = loadIndexLocked()
        lock.unlock()
        return Self.rank(docs, query: query, limit: limit)
    }

    static func indexed(_ item: Item) -> IndexedDoc {
        let titleTokens = termCounts(item.title)
        let bodyTokens = termCounts(item.text)
        let length = bodyTokens.values.reduce(0, +) + titleTokens.values.reduce(0, +) * 3
        return IndexedDoc(item: item, titleTerms: titleTokens, bodyTerms: bodyTokens, length: max(1, length))
    }

    static func rank(_ docs: [IndexedDoc], query: String, limit: Int) -> [(item: Item, score: Double)] {
        let queryTerms = tokenize(query)
        guard !queryTerms.isEmpty, !docs.isEmpty else { return [] }

        let n = Double(docs.count)
        let safeAvgLen = max(1.0, Double(docs.reduce(0) { $0 + $1.length }) / n)
        let k1 = 1.5
        let b = 0.75

        var idfByTerm: [String: Double] = [:]
        for term in Set(queryTerms) {
            var count = 0
            for doc in docs where docMatches(doc, term: term) { count += 1 }
            if count > 0 {
                let docFreq = Double(count)
                idfByTerm[term] = log((n - docFreq + 0.5) / (docFreq + 0.5) + 1.0)
            }
        }

        var scored: [(Item, Double)] = []
        for doc in docs {
            let lengthNorm = k1 * (1.0 - b + b * Double(doc.length) / safeAvgLen)
            var score = 0.0
            for term in queryTerms {
                guard let idf = idfByTerm[term] else { continue }
                let tf = termFreq(doc.titleTerms, term: term) * 3.0 + termFreq(doc.bodyTerms, term: term)
                guard tf > 0 else { continue }
                score += idf * (tf * (k1 + 1.0) / (tf + lengthNorm))
            }
            if score > 0 { scored.append((doc.item, score)) }
        }
        return scored
            .sorted { $0.1 == $1.1 ? $0.0.updated > $1.0.updated : $0.1 > $1.1 }
            .prefix(max(0, limit))
            .map { ($0.0, $0.1) }
    }

    private static func docMatches(_ doc: IndexedDoc, term: String) -> Bool {
        termFreq(doc.titleTerms, term: term) > 0 || termFreq(doc.bodyTerms, term: term) > 0
    }

    private static func termFreq(_ counts: [String: Int], term: String) -> Double {
        if let exact = counts[term] { return Double(exact) }
        guard term.count >= 3 else { return 0 }
        var total = 0.0
        for (key, count) in counts where key.hasPrefix(term) { total += Double(count) * 0.7 }
        return total
    }

    private func readItem(at url: URL, relPath: String) -> Item? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let (meta, body) = Self.parseFrontmatter(raw)
        let cleanedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedBody.isEmpty else { return nil }
        let fallbackKind = relPath.hasPrefix("people/") ? "person" : "fact"
        let kind = meta["kind"].flatMap { Self.validKinds.contains($0.lowercased()) ? $0.lowercased() : nil } ?? fallbackKind
        let fallbackTitle = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "-", with: " ").capitalized
        let title = meta["title"].flatMap { $0.isEmpty ? nil : $0 } ?? fallbackTitle
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        let updated = meta["updated"].flatMap(Self.parseTimestamp) ?? mtime
        let links = (meta["links"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let value: (String) -> String? = { meta[$0].flatMap { $0.isEmpty ? nil : $0 } }
        let origin = Origin(source: value("source"), collection: value("collection"), file: value("file"), project: value("project"), mirror: value("mirror"))
        return Item(id: relPath, kind: kind, title: title, text: cleanedBody, updated: updated, links: links,
                    origin: origin == Origin() ? nil : origin)
    }

    private func resolveSafeURL(_ relPath: String) -> URL? {
        guard !relPath.isEmpty, !relPath.contains(".."), !relPath.hasPrefix("/") else { return nil }
        let candidate = root.appendingPathComponent(relPath).standardizedFileURL
        guard candidate.path.hasPrefix(root.standardizedFileURL.path + "/") else { return nil }
        return candidate
    }

    func storeFile(_ data: Data, ext: String) -> String? {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let id = "file:\(hash)"
        if fileURL(id) != nil { return id }
        let name = ext.isEmpty ? hash : "\(hash).\(ext.lowercased())"
        return (try? data.write(to: filesDir.appendingPathComponent(name), options: .atomic)) == nil ? nil : id
    }

    func fileURL(_ id: String) -> URL? {
        guard id.hasPrefix("file:") else { return nil }
        let hash = String(id.dropFirst(5))
        guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else { return nil }
        let files = (try? FileManager.default.contentsOfDirectory(at: filesDir, includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.deletingPathExtension().lastPathComponent == hash }
    }

    func resurface(near query: String) -> Item? {
        let now = Date().timeIntervalSince1970
        let recalls = lock.withLock { recallStateLocked() }
        let notes = allNotes().filter { !$0.id.hasPrefix("inbox/") && $0.kind != "meeting" && now - $0.updated > 2 * 86_400 }
        let pool = notes.contains { $0.kind == "saved" } ? notes.filter { $0.kind == "saved" } : notes
        let fresh = pool.filter { now - (recalls.last[$0.id] ?? 0) > 14 * 86_400 }
        guard !fresh.isEmpty else { return nil }
        let ids = Set(fresh.map(\.id))
        let pick = scoredSearch(query, limit: 40).map(\.item).first { ids.contains($0.id) }
            ?? fresh.min { (recalls.last[$0.id] ?? 0, $0.updated) < (recalls.last[$1.id] ?? 0, $1.updated) }
        if let pick { markRecalled([pick.id]) }
        return pick
    }

    private func markRecalled(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        lock.withLock {
            var state = recallStateLocked()
            let now = Date().timeIntervalSince1970
            for id in ids { state.last[id] = now }
            recallState = state
            if let data = try? JSONEncoder().encode(state) { try? data.write(to: recallFile, options: .atomic) }
        }
    }

    private func recallStateLocked() -> RecallState {
        if let recallState { return recallState }
        let state = (try? Data(contentsOf: recallFile)).flatMap { try? JSONDecoder().decode(RecallState.self, from: $0) }
            ?? RecallState(since: Date().timeIntervalSince1970)
        if (try? Data(contentsOf: recallFile)) == nil, let data = try? JSONEncoder().encode(state) {
            try? data.write(to: recallFile, options: .atomic)
        }
        recallState = state
        return state
    }

    private func readDreamStateLocked() -> DreamState {
        guard let data = try? Data(contentsOf: dreamStateFile),
              let state = try? JSONDecoder().decode(DreamState.self, from: data) else { return DreamState() }
        return state
    }

    private func writeDreamStateLocked(_ state: DreamState) {
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: dreamStateFile, options: .atomic)
        }
    }

    private func scheduleCommit(_ message: String) {
        gitQueue.async { [weak self] in
            guard let self else { return }
            _ = self.runGit(["add", "-A"])
            if self.runGit(["diff", "--cached", "--quiet"]) == nil {
                _ = self.runGit(["commit", "-q", "-m", message])
            }
        }
    }

    private func runGit(_ arguments: [String]) -> String? {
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
            guard process.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    static func itemJSON(_ item: Item) -> JSON {
        var json: JSON = ["id": item.id, "kind": item.kind, "title": item.title, "text": item.text, "updated": Int(item.updated), "links": item.links]
        if let source = item.origin?.source { json["source"] = source }
        if let collection = item.origin?.collection { json["collection"] = collection }
        if let file = item.origin?.file { json["file"] = file }
        if let project = item.origin?.project { json["project"] = project }
        return json
    }

    private static func originNote(_ item: Item) -> String {
        let parts = [item.origin?.collection, item.origin?.source.map { "source: \($0)" }, item.origin?.project.map { "project: \($0)" }].compactMap { $0 }
        return parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))"
    }

    private static func renderMarkdown(kind: String, title: String, updated: Double, body: String, links: [String] = [], origin: Origin? = nil) -> String {
        let flat: (String) -> String = { $0.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\"", with: "'") }
        let linkLine = links.isEmpty ? "" : "\nlinks: \(links.joined(separator: ", "))"
        let originLines = [("source", origin?.source), ("collection", origin?.collection), ("file", origin?.file), ("project", origin?.project), ("mirror", origin?.mirror)]
            .compactMap { key, value in value.map { "\n\(key): \(flat($0))" } }.joined()
        return """
            ---
            kind: \(kind)
            title: \(flat(title))
            updated: \(Int(updated))\(linkLine)\(originLines)
            ---
            \(body)
            """
    }

    private static func parseFrontmatter(_ raw: String) -> ([String: String], String) {
        let lines = raw.components(separatedBy: .newlines)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return ([:], raw) }
        var meta: [String: String] = [:]
        var index = 1
        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces) == "---" {
                return (meta, lines[(index + 1)...].joined(separator: "\n"))
            }
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if !key.isEmpty { meta[key] = value }
            }
            index += 1
        }
        return ([:], raw)
    }

    private static func parseTimestamp(_ value: String) -> Double? {
        if let number = Double(value) { return number }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)?.timeIntervalSince1970
    }

    private static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func cleanText(_ text: String) -> String {
        Capture.maskSecrets(text.replacingOccurrences(of: "\0", with: "")).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanTitle(_ text: String) -> String {
        String(cleanText(text).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80))
    }

    private static func deriveTitle(from text: String) -> String {
        let words = text.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " ")
        return String(words.trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!?-")).prefix(60))
    }

    private static func slug(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let joined = folded.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .prefix(6)
            .joined(separator: "-")
        return String(joined.prefix(48))
    }

    private static func tokenize(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 1 }
    }

    private static func termCounts(_ text: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        for token in tokenize(text) { counts[token, default: 0] += 1 }
        return counts
    }

    static func dreamSelftest() async -> Bool {
        let memory = Memory.shared
        memory.add(kind: "fact", text: "The user mentioned their cat once while testing the microphone.", title: "Mentioned a cat")
        memory.add(kind: "preference", text: "The user wants Friday's spoken replies kept under two sentences.", title: "Short replies")
        let before = memory.allNotes()
        print("memory-dream: before: \(before.count) notes, inbox \(before.filter { $0.id.hasPrefix("inbox/") }.count)")
        let dreamed = await memory.dream(force: true)
        memory.flushGit()
        let after = memory.allNotes()
        for item in after { print("memory-dream: \(item.id) (\(item.title))\(item.links.isEmpty ? "" : " -> \(item.links.joined(separator: ", "))")") }
        let inboxLeft = after.filter { $0.id.hasPrefix("inbox/") }.count
        let linked = after.filter { !$0.links.isEmpty }.count
        print("memory-dream: dreamed=\(dreamed) inbox left=\(inboxLeft) linked notes=\(linked)")
        return dreamed && inboxLeft == 0 && linked > 0
    }

    static func selftest() async -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("friday-memfs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        try? "- Mac account name: Ada\n- Prefers dark mode".write(to: dir.appendingPathComponent("core.md"), atomically: true, encoding: .utf8)
        try? "Ada Lovelace\n- Works on Analytical Engine\n- Prefers dark mode".write(to: dir.appendingPathComponent("profile.md"), atomically: true, encoding: .utf8)

        var db: OpaquePointer?
        let sqlitePath = dir.appendingPathComponent("memory.sqlite").path
        guard sqlite3_open(sqlitePath, &db) == SQLITE_OK, let db else { return false }
        let sql = """
            CREATE TABLE memories(id INTEGER PRIMARY KEY, kind TEXT NOT NULL, text TEXT NOT NULL, created REAL NOT NULL);
            INSERT INTO memories(kind, text, created) VALUES('fact', 'Ada lives in London.', 1700000000);
            INSERT INTO memories(kind, text, created) VALUES('procedure', 'Run swift test before bundling.', 1700000100);
            CREATE TABLE sessions(id INTEGER PRIMARY KEY, ended REAL NOT NULL, summary TEXT NOT NULL);
            INSERT INTO sessions(ended, summary) VALUES(1700000200, 'Discussed engine gearing.');
            """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { sqlite3_close(db); return false }
        sqlite3_close(db)

        let memory = Memory(home: dir)
        memory.flushGit()
        guard memory.core.contains("Ada Lovelace"), memory.core.contains("Mac account name: Ada"),
              memory.core.components(separatedBy: "Prefers dark mode").count == 2 else {
            print("memfs: core/profile merge failed: \(memory.core)")
            return false
        }
        guard memory.allNotes().count == 2,
              memory.recentSessions(limit: 5).first?.contains("Discussed engine gearing.") == true else {
            print("memfs: legacy sqlite migration failed")
            return false
        }
        guard memory.add(kind: "person", text: "Charles Babbage collaborates on the Analytical Engine.", title: "Charles Babbage", inbox: false),
              memory.add(kind: "fact", text: "Temporary test noise about clicking Steam.", title: "Steam Noise", inbox: false) else {
            print("memfs: add failed")
            return false
        }
        memory.flushGit()
        let hits = memory.search("Babbage engine", limit: 5)
        guard hits.first?.id.hasPrefix("people/") == true else {
            print("memfs: BM25 search failed: \(hits)")
            return false
        }
        var seen = Set<String>()
        let firstRecall = memory.passiveRecall(for: "Tell me about Charles Babbage", excluding: &seen, limit: 2)
        let secondRecall = memory.passiveRecall(for: "Tell me about Charles Babbage", excluding: &seen, limit: 2)
        guard firstRecall.contains("<recalled-memory>"), firstRecall.contains("Charles Babbage"), secondRecall.isEmpty else {
            print("memfs: passiveRecall dedupe failed: first=\(firstRecall) second=\(secondRecall)")
            return false
        }
        let notes = memory.allNotes()
        guard let noiseID = notes.first(where: { $0.title == "Steam Noise" })?.id,
              let londonID = notes.first(where: { $0.text.contains("London") })?.id,
              let swiftID = notes.first(where: { $0.text.contains("swift test") })?.id,
              let charlesID = notes.first(where: { $0.id.hasPrefix("people/") })?.id else { return false }
        guard memory.add(kind: "fact", text: "Ada drinks tea while she codes.", title: "Drinks tea while coding"),
              memory.add(kind: "fact", text: "Ada asked about the weather once.", title: "Weather question"),
              let teaID = memory.allNotes().first(where: { $0.text.contains("tea") })?.id, teaID.hasPrefix("inbox/") else {
            print("memfs: inbox add failed")
            return false
        }
        let dreamed = await memory.dream(force: true) { _, prompt in
            guard prompt.contains("Inbox (2)") else { return [:] }
            return ["core": "- Ada Lovelace\n- Works on Analytical Engine", "archive": [["id": noiseID, "reason": "one-off test remark"]],
                    "delete": [], "rewrite": [],
                    "promote": [["id": teaID, "kind": "preference", "title": "Drinks tea while coding", "text": "Ada drinks tea while she codes."]],
                    "links": [["id": charlesID, "links": [londonID, teaID]], ["id": londonID, "links": [swiftID]]]]
        }
        memory.flushGit()
        let archive = (try? String(contentsOf: dir.appendingPathComponent("memory/ARCHIVE.md"), encoding: .utf8)) ?? ""
        let commits = memory.recentCommits(limit: 10)
        let after = Memory(home: dir).allNotes()
        guard dreamed, !after.contains(where: { $0.id == noiseID }),
              archive.contains("Steam Noise"), commits.count >= 3 else {
            print("memfs: dream/git check failed: dreamed=\(dreamed) commits=\(commits.count)")
            return false
        }
        guard !after.contains(where: { $0.id.hasPrefix("inbox/") }),
              after.contains(where: { $0.id.hasPrefix("notes/") && $0.kind == "preference" && $0.text.contains("tea") }),
              archive.contains("Weather question"), archive.contains("not kept from inbox") else {
            print("memfs: inbox promote/archive failed: \(after.map(\.id)) archive=\(archive)")
            return false
        }
        guard after.first(where: { $0.id == charlesID })?.links == [londonID],
              after.first(where: { $0.id == londonID })?.links == [swiftID] else {
            print("memfs: links failed: \(after.map { "\($0.id) -> \($0.links)" })")
            return false
        }
        var plainSeen = Set<String>()
        let plain = memory.passiveRecall(for: "Tell me about Charles Babbage", excluding: &plainSeen, limit: 2, surprise: false)
        var surpriseSeen = Set<String>()
        let surprising = memory.passiveRecall(for: "Tell me about Charles Babbage", excluding: &surpriseSeen, limit: 2, surprise: true)
        guard plain.contains("[linked"), plain.contains("London"), !plain.contains("swift test"),
              surprising.contains("[surprise"), surprising.contains("swift test"), surprising.hasSuffix("</recalled-memory>") else {
            print("memfs: linked recall failed:\nplain=\(plain)\nsurprise=\(surprising)")
            return false
        }
        let origin = Origin(source: "https://example.com/lasagne", collection: "Recipes", file: memory.storeFile(Data("fake-jpeg".utf8), ext: "jpg"))
        guard let fileID = origin.file, memory.fileURL(fileID)?.pathExtension == "jpg",
              memory.add(kind: "saved", text: "Grandma's lasagne recipe with ricotta and nutmeg.", title: "Lasagne recipe", origin: origin),
              let saved = Memory(home: dir).allNotes().first(where: { $0.kind == "saved" }), saved.id.hasPrefix("inbox/"), saved.origin == origin,
              memory.update(id: saved.id, text: "Lasagne with ricotta, nutmeg and fresh basil."),
              Memory(home: dir).allNotes().first(where: { $0.id == saved.id })?.origin == origin,
              ((try? String(contentsOf: dir.appendingPathComponent("memory/.gitignore"), encoding: .utf8)) ?? "").contains("files/") else {
            print("memfs: saved item origin round trip failed: \(memory.allNotes().filter { $0.kind == "saved" })")
            return false
        }
        var savedSeen = Set<String>()
        let savedRecall = memory.passiveRecall(for: "lasagne recipe", excluding: &savedSeen, limit: 2)
        try? "---\nkind: saved\ntitle: Kyoto tea house\nupdated: 1700000000\ncollection: Places to go\n---\nA quiet tea house in Kyoto."
            .write(to: dir.appendingPathComponent("memory/notes/kyoto-tea-house.md"), atomically: true, encoding: .utf8)
        let reloaded = Memory(home: dir)
        guard savedRecall.contains("Recipes, source: https://example.com/lasagne"),
              reloaded.resurface(near: "tea")?.title == "Kyoto tea house", reloaded.resurface(near: "tea") == nil else {
            print("memfs: saved recall/resurface failed: \(savedRecall)")
            return false
        }
        guard await projectSelftest(dir) else { return false }
        print("memfs: \(commits.count) git commits: \(commits.map(\.message))")
        return true
    }

    private static func projectSelftest(_ dir: URL) async -> Bool {
        let fm = FileManager.default
        let project = dir.appendingPathComponent("app", isDirectory: true)
        let agents = dir.appendingPathComponent("omo", isDirectory: true)
        let store = "app-\(OmoMemory.hash(project.path).prefix(8))"
        let repo = agents.appendingPathComponent(store).appendingPathComponent("repo")
        try? fm.createDirectory(at: repo.appendingPathComponent("notes/facts"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: project, withIntermediateDirectories: true)
        try? "---\ndescription: \"Deploys run from scripts/deploy.sh\"\nprovenance: \"agent suggestion\"\n---\nDeploys run from scripts/deploy.sh on the main branch.\n"
            .write(to: repo.appendingPathComponent("notes/deploys.md"), atomically: true, encoding: .utf8)
        try? "---\ndescription: \"October log\"\n---\n- [2026-10-01] A raw October log line.\n"
            .write(to: repo.appendingPathComponent("notes/facts/2026-10.md"), atomically: true, encoding: .utf8)
        _ = OmoMemory.git(repo, ["init", "-q"])
        _ = OmoMemory.git(repo, ["add", "-A"])
        _ = OmoMemory.git(repo, ["-c", "user.name=omo", "-c", "user.email=omo@local", "commit", "-q", "-m", "init"])
        let memory = Memory(home: dir.appendingPathComponent("projects-home"), omo: OmoMemory(agents: agents))
        memory.add(kind: "fact", text: "The app ships to TestFlight on Fridays.", title: "Ships on Fridays", inbox: false, origin: Origin(project: project.path))
        var projectPrompts = 0
        let stub: Structured = { _, prompt in
            guard prompt.contains("Project folder: \(project.path)") else { return [:] }
            projectPrompts += 1
            let mirrored = memory.allNotes().first { $0.origin?.mirror != nil }?.id ?? ""
            return ["rewrite": [["id": mirrored, "title": "Deploys run from make deploy", "text": "Deploys run from make deploy on the main branch."]],
                    "delete": [], "summary": ["title": "App is a test project", "text": "A test app in \(project.path)."]]
        }
        guard await memory.dream(force: true, structured: stub) else {
            print("memfs: project dream changed nothing")
            return false
        }
        memory.flushGit()
        let notes = memory.allNotes()
        let omoText = (try? String(contentsOf: repo.appendingPathComponent("notes/deploys.md"), encoding: .utf8)) ?? ""
        let author = OmoMemory.git(repo, ["log", "-1", "--format=%an"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let copy = notes.first(where: { $0.origin?.mirror == "\(store)/notes/deploys.md" }), copy.origin?.project == project.path,
              copy.text.contains("make deploy"), !notes.contains(where: { $0.text.contains("raw October") }),
              omoText.contains("make deploy"), omoText.contains("Deploys run from make deploy\""), omoText.contains("provenance:"),
              author == "Friday dream", notes.contains(where: { $0.kind == "project" && $0.origin?.project == project.path }) else {
            print("memfs: mirror/write-back failed: author=\(author ?? "") omo=\(omoText) notes=\(notes.map { "\($0.id) \($0.origin?.mirror ?? "")" })")
            return false
        }
        let recall = memory.agentRecall(query: "how do deploys run", project: project.path, first: true)
        let elsewhere = memory.agentRecall(query: "how do deploys run", project: "/somewhere/else")
        guard recall.contains("App is a test project"), recall.contains("make deploy"), !elsewhere.contains("make deploy") else {
            print("memfs: project recall failed:\n\(recall)\nelsewhere=\(elsewhere)")
            return false
        }
        let count = memory.allNotes().count
        _ = await memory.dream(force: true, structured: stub)
        guard projectPrompts == 1, memory.allNotes().count == count else {
            print("memfs: unchanged project was dreamed again: prompts=\(projectPrompts) notes \(count) -> \(memory.allNotes().count)")
            return false
        }
        return true
    }
}
