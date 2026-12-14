import CryptoKit
import Foundation
import UniformTypeIdentifiers
import FridayChat
import FridayUI

@MainActor
final class CloudContext: ObservableObject {
    static let shared = CloudContext()

    struct AgentToken: Identifiable {
        let id: String
        let name: String
        let write: Bool
        let expires: Date?
    }

    struct AuditEvent: Identifiable {
        let id: Int
        let at: Date?
        let client: String
        let tool: String
    }

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "cloudContext")
    @Published private(set) var syncing = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var digest: String?
    @Published private(set) var failure: String?
    @Published private(set) var tokens: [AgentToken] = []
    @Published private(set) var audit: [AuditEvent] = []

    private struct State: Codable {
        let uid: String
        var digest: String?
        var synced: Double?
        var hashes: [String: String] = [:]
        var files: [String]?
    }

    private struct Record: Sendable {
        let id: String
        let plain: Data
        let hash: String
        let deleteAfter: Int?
    }

    private struct Change {
        let id: String
        let sealed: String?
        let hash: String?
        let deleteAfter: Int?
    }

    private nonisolated static let week = 7 * 86_400.0
    private static let isoPrecise: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let isoBasic = ISO8601DateFormatter()
    private let keyFile = Config.home.appendingPathComponent("vault.key")
    private let stateFile = Config.home.appendingPathComponent("cloud-sync.json")
    private var state: State?
    private var timer: Timer?
    private var inboxTimer: Timer?
    private var running: Task<Void, Never>?
    private var prefsPush: Task<Void, Never>?

    private init() {
        state = (try? Data(contentsOf: stateFile)).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        digest = state?.digest
        lastSync = state?.synced.map(Date.init(timeIntervalSince1970:))
    }

    var statusText: String {
        if let failure { return failure }
        if !enabled { return "Encrypted sync for the iPhone app, shared memory, phone-to-Mac tasks, and agents." }
        if syncing { return "Syncing…" }
        guard let digest, let lastSync else { return "Waiting to sync" }
        return "Verified \(digest.prefix(19)) · synced \(lastSync.formatted(.relative(presentation: .named)))"
    }

    var mcpURL: String { (Config.contextURL?.absoluteString ?? "") + "/mcp" }

    func setupCommand(_ token: String) -> String {
        "claude mcp add --transport http friday \(mcpURL) --header \"Authorization: Bearer \(token)\""
    }

    func start() { schedule() }

    func accountChanged() { schedule() }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        failure = nil
        guard !on else {
            UserDefaults.standard.set(true, forKey: "cloudContext")
            enabled = true
            schedule()
            return
        }
        Task {
            do { try await erase() } catch { report(error) }
        }
    }

    func erase() async throws {
        running?.cancel()
        await running?.value
        _ = try await Account.shared.contextRequest("context", method: "DELETE")
        for file in [keyFile, stateFile] {
            do { try FileManager.default.removeItem(at: file) } catch CocoaError.fileNoSuchFile {}
        }
        state = nil
        digest = nil
        lastSync = nil
        tokens = []
        audit = []
        failure = nil
        UserDefaults.standard.set(false, forKey: "cloudContext")
        enabled = false
        schedule()
    }

    func loadAccess() async {
        do {
            let list = decodeJSON(try await Account.shared.contextRequest("context/tokens"))?["tokens"] as? [JSON] ?? []
            tokens = list.compactMap { item in
                guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
                return AgentToken(id: id, name: name, write: item["write"] as? Bool ?? false, expires: Self.date(item["expires"]))
            }
            let events = decodeJSON(try await Account.shared.contextRequest("context/audit"))?["events"] as? [JSON] ?? []
            audit = events.prefix(10).enumerated().map { index, event in
                AuditEvent(id: index, at: Self.date(event["at"]), client: event["client"] as? String ?? "",
                           tool: event["tool"] as? String ?? "")
            }
        } catch {
            report(error)
        }
    }

    func createToken(name: String, write: Bool) async throws -> String {
        let body = encodeJSON(["name": name, "tools": [String](), "write": write, "days": 365])
        let reply = decodeJSON(try await Account.shared.contextRequest("context/tokens", method: "POST", body: body))
        guard let token = reply?["token"] as? String else { throw FridayError("Cloud context did not return a token") }
        await loadAccess()
        return token
    }

    func revoke(_ id: String) async {
        let path = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
        do {
            _ = try await Account.shared.contextRequest("context/tokens/\(path)", method: "DELETE")
            await loadAccess()
        } catch {
            report(error)
        }
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        inboxTimer?.invalidate()
        inboxTimer = nil
        guard enabled, Account.shared.isSignedIn else { return }
        refreshInboxCadence()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            Task { @MainActor in CloudContext.shared.syncSoon() }
        }
        syncSoon()
    }

    func refreshInboxCadence() {
        guard enabled, Account.shared.isSignedIn else { return }
        inboxTimer?.invalidate()
        let interval: TimeInterval = AgentBridge.shared.hasPhonePendingEvents ? 3 : 20
        inboxTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            Task { @MainActor in CloudContext.shared.pullSoon() }
        }
    }

    private func pullSoon() {
        guard running == nil, enabled, Account.shared.isSignedIn, state?.digest != nil else { return }
        running = Task {
            do {
                try await pullInbox(vaultKey(), uid())
                try? await syncPreferences()
            } catch is CancellationError {} catch let error as FridayError where error.status == 409 {
                do { try await sync() } catch { report(error) }
            } catch {
                Log.write("cloud context: inbox: \(error.localizedDescription)")
            }
            running = nil
        }
    }

    func pushPreferencesSoon() {
        guard enabled, Account.shared.isSignedIn, state?.digest != nil else { return }
        prefsPush?.cancel()
        prefsPush = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            do {
                try await pushPreferences(FaceSettings.current())
            } catch is CancellationError {} catch {
                Log.write("cloud context: preferences: \(error.localizedDescription)")
            }
        }
    }

    func syncPreferences() async throws {
        let local = FaceSettings.current()
        do {
            let data = try await Account.shared.contextRequest("context/preferences")
            let remote = try JSONDecoder().decode(FacePreferences.self, from: data)
            if remote.updated > local.updated {
                FaceSettings.applyRemote(remote)
            } else if local.updated > remote.updated {
                try await pushPreferences(local)
            }
        } catch let error as FridayError where error.status == 404 {
            var seed = local
            if seed.updated == 0 {
                seed.updated = Date().timeIntervalSince1970
                FaceSettings.save(seed)
            }
            try await pushPreferences(seed)
        }
    }

    private func pushPreferences(_ prefs: FacePreferences) async throws {
        struct Reply: Decodable { let preferences: FacePreferences }
        let body = try JSONEncoder().encode(prefs)
        let data = try await Account.shared.contextRequest("context/preferences", method: "PUT", body: body)
        if let reply = try? JSONDecoder().decode(Reply.self, from: data) {
            FaceSettings.applyRemote(reply.preferences)
        }
    }

    private func syncSoon() {
        guard running == nil, enabled, Account.shared.isSignedIn else { return }
        running = Task {
            do { try await sync() } catch is CancellationError {} catch { report(error) }
            running = nil
        }
    }

    private func report(_ error: Error) {
        failure = error.localizedDescription
        Log.write("cloud context: \(error.localizedDescription)")
    }

    func sync() async throws {
        syncing = true
        defer { syncing = false }
        let key = try vaultKey()
        let uid = try await uid()
        if state?.uid != uid { state = nil }
        do {
            try await push(key, uid)
        } catch let error as FridayError where error.status == 409 {
            state?.digest = nil
            try await push(key, uid)
        }
        failure = nil
    }

    private func push(_ key: SymmetricKey, _ uid: String) async throws {
        var current = state ?? State(uid: uid)
        if current.digest == nil {
            current.digest = try await releaseKey(key)
            digest = current.digest
        }
        if state == nil {
            let ids = decodeJSON(try await Account.shared.contextRequest("context/ids"))?["ids"] as? [String] ?? []
            current.hashes = Dictionary(ids.filter { !$0.hasPrefix("chat:") && $0 != "preferences" }.map { ($0, "") }, uniquingKeysWith: { first, _ in first })
        }
        state = current
        try save()
        try await pullInbox(key, uid)
        do {
            try await syncPreferences()
        } catch let error as FridayError where error.status == 404 {
            Log.write("cloud context: preferences route not available on server yet")
        }

        let records = await Task.detached { await Self.records() }.value
        let present = Set(records.map(\.id))
        let known = state?.hashes ?? [:]
        var changes = try records.filter { known[$0.id] != $0.hash }.map { record in
            Change(id: record.id, sealed: try Self.seal(record.plain, key, "\(uid)|\(record.id)"), hash: record.hash,
                   deleteAfter: record.deleteAfter)
        }
        changes += known.keys.filter { !present.contains($0) }.sorted().map { Change(id: $0, sealed: nil, hash: nil, deleteAfter: nil) }
        var batch: [Change] = []
        var size = 0
        for change in changes {
            let cost = change.id.utf8.count + (change.sealed?.utf8.count ?? 0) + 48
            if !batch.isEmpty, batch.count == 500 || size + cost > 3_900_000 {
                try await send(batch)
                batch = []
                size = 0
            }
            batch.append(change)
            size += cost
        }
        if !batch.isEmpty { try await send(batch) }
        try await uploadFiles()
        let now = Date()
        state?.synced = now.timeIntervalSince1970
        try save()
        lastSync = now
    }

    private func send(_ batch: [Change]) async throws {
        let upserts: [JSON] = batch.compactMap { change in
            guard let sealed = change.sealed else { return nil }
            var item: JSON = ["id": change.id, "data": sealed]
            if let deleteAfter = change.deleteAfter { item["deleteAfter"] = deleteAfter }
            return item
        }
        let deletes = batch.filter { $0.sealed == nil }.map(\.id)
        _ = try await Account.shared.contextRequest("context/sync", method: "POST",
                                                    body: encodeJSON(["upserts": upserts, "deletes": deletes]))
        for change in batch { state?.hashes[change.id] = change.hash }
        try save()
    }

    private func pullInbox(_ key: SymmetricKey, _ uid: String) async throws {
        let items = decodeJSON(try await Account.shared.contextRequest("context/inbox"))?["items"] as? [JSON] ?? []
        var handled: [String] = []
        for item in items {
            guard let id = item["id"] as? String else { continue }
            handled.append(id)
            guard let sealed = item["data"] as? String,
                  let entry = (try? Self.open(sealed, key, "\(uid)|\(id)")).flatMap(decodeJSON) else {
                Log.write("cloud context: could not open inbox item \(id)")
                continue
            }
            switch entry["tool"] as? String {
            case "agent_reply":
                let answers = (entry["answers"] as? JSON)?.compactMapValues { value -> PromptAnswer? in
                    guard let obj = value as? JSON else { return nil }
                    return PromptAnswer(selected: obj["selected"] as? [String] ?? [], text: obj["text"] as? String ?? "")
                } ?? [:]
                AgentBridge.shared.handleRemoteReply(
                    eventID: entry["eventId"] as? String ?? "",
                    mode: entry["mode"] as? String ?? "direct",
                    answers: answers,
                    text: entry["text"] as? String ?? "",
                    sessionID: entry["sessionId"] as? String
                )
            case "friday_task":
                guard let text = entry["text"] as? String else { continue }
                Subagents.shared.direct(text, casual: true, folder: AppState.shared.dropProjectPath, fromPhone: true)
            case "friday_remember":
                guard let text = entry["text"] as? String else { continue }
                let kind = (entry["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let title = (entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let value = { (key: String) in (entry[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
                let origin = Memory.Origin(source: value("source"), collection: value("collection"), file: value("file"), project: value("project"))
                if let file = origin.file { await download(file) }
                if Memory.shared.add(kind: kind.isEmpty ? (origin == Memory.Origin() ? "fact" : "saved") : kind, text: text,
                                     title: title.isEmpty ? nil : title, origin: origin == Memory.Origin() ? nil : origin) {
                    Log.write("cloud context: remembered a note from \(entry["client"] as? String ?? "an agent")")
                }
            default:
                break
            }
        }
        guard !handled.isEmpty else { return }
        _ = try await Account.shared.contextRequest("context/inbox/ack", method: "POST", body: encodeJSON(["ids": handled]))
    }

    private func uploadFiles() async throws {
        var done = Set(state?.files ?? [])
        for note in Memory.shared.allNotes() {
            guard let id = note.origin?.file, !done.contains(id), let url = Memory.shared.fileURL(id),
                  let data = try? Data(contentsOf: url) else { continue }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            do {
                _ = try await Account.shared.contextRequest("context/files/\(id)", method: "PUT", body: data, contentType: mime)
            } catch let error as FridayError where error.status == 404 {
                Log.write("cloud context: file storage not available on server yet")
                return
            } catch let error as FridayError where error.status == 413 {
                Log.write("cloud context: \(url.lastPathComponent) is too large to sync")
            }
            done.insert(id)
            state?.files = done.sorted()
            try save()
        }
    }

    private func download(_ id: String) async {
        guard Memory.shared.fileURL(id) == nil else { return }
        do {
            let data = try await Account.shared.contextRequest("context/files/\(id)")
            guard Memory.shared.storeFile(data, ext: Self.fileExtension(data)) == id else {
                return Log.write("cloud context: \(id) did not match its hash")
            }
            let kept = state?.files ?? []
            state?.files = Set(kept + [id]).sorted()
            try? save()
        } catch {
            Log.write("cloud context: could not fetch \(id): \(error.localizedDescription)")
        }
    }

    private nonisolated static func fileExtension(_ data: Data) -> String {
        let head = [UInt8](data.prefix(12))
        let ascii = { (range: Range<Int>) in head.count >= range.upperBound ? String(decoding: head[range], as: UTF8.self) : "" }
        if head.starts(with: [0xFF, 0xD8]) { return "jpg" }
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if ascii(0..<4) == "%PDF" { return "pdf" }
        if ascii(0..<4) == "GIF8" { return "gif" }
        if ascii(0..<4) == "caff" { return "caf" }
        if ascii(4..<8) == "ftyp" {
            let brand = ascii(8..<12)
            return ["heic", "heix", "mif1"].contains(brand) ? "heic" : brand.hasPrefix("M4A") ? "m4a" : "mp4"
        }
        return ""
    }

    private func save() throws {
        guard let state else { return }
        try JSONEncoder().encode(state).write(to: stateFile, options: .atomic)
    }

    private func vaultKey() throws -> SymmetricKey {
        if let data = try? Data(contentsOf: keyFile), data.count == 32 { return SymmetricKey(data: data) }
        let key = SymmetricKey(size: .bits256)
        guard FileManager.default.createFile(atPath: keyFile.path, contents: key.withUnsafeBytes { Data($0) },
                                             attributes: [.posixPermissions: 0o600]) else {
            throw FridayError("Could not write vault.key")
        }
        state = nil
        try? FileManager.default.removeItem(at: stateFile)
        return key
    }

    private func uid() async throws -> String {
        let token = try await Account.shared.idToken()
        let test = token.split(separator: ":")
        if test.first == "test", test.count >= 2 { return String(test[1]) }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw FridayError("Could not read the Friday account id") }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload), let claims = decodeJSON(data),
              let uid = claims["user_id"] as? String ?? claims["sub"] as? String, !uid.isEmpty else {
            throw FridayError("Could not read the Friday account id")
        }
        return uid
    }

    private func releaseKey(_ key: SymmetricKey) async throws -> String {
        guard let base = Config.contextURL else { throw FridayError("Cloud context is not configured") }
        let attested = try await Config.sealed.attest(base)
        let wrapped = try Config.sealed.wrap(key.withUnsafeBytes { Data($0) }, for: attested)
        _ = try await Account.shared.contextRequest("context/key", method: "PUT",
                                                    body: encodeJSON(["wrapped": wrapped.base64EncodedString()]))
        Log.write("cloud context: handed the memory key to \(attested.digest)")
        return attested.digest
    }

    private nonisolated static func records() async -> [Record] {
        let now = Date().timeIntervalSince1970
        var items: [(String, JSON, Int?)] = [
            ("meta", ["timeZone": TimeZone.current.identifier, "weekStart": Chronicle.firstWeekday, "synced": Int(now)], nil),
            ("core", ["text": Memory.shared.core], nil),
        ]
        if let link = agentsLink() { items.append(("relay", link, nil)) }
        for note in Memory.shared.allNotes() {
            let opaque = SHA256.hash(data: Data(note.id.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
            var record: JSON = ["id": note.id, "kind": note.kind, "title": note.title, "text": note.text, "updated": Int(note.updated)]
            if let source = note.origin?.source { record["source"] = source }
            if let collection = note.origin?.collection { record["collection"] = collection }
            if let file = note.origin?.file { record["file"] = file }
            if let project = note.origin?.project { record["project"] = project }
            items.append(("note:\(opaque)", record, nil))
        }
        for row in ActivityStore.shared.rows("SELECT level,period_key,summary_text FROM chronicle WHERE level='day' AND is_dirty=0") {
            guard let key = row["period_key"] as? Double else { continue }
            items.append(("chronicle:day:\(Int(key))",
                          ["level": "day", "period_key": Int(key), "summary_text": row["summary_text"] ?? ""], nil))
        }
        for row in ActivityStore.shared.rows("""
            SELECT snapshot_id AS id,app,window_title AS title,url,focused_role,focused_name,captured_at,last_seen_at,content
            FROM snapshots WHERE last_seen_at>=? ORDER BY snapshot_id
            """, [now - week]) {
            guard let id = row["id"] as? Int, let seen = row["last_seen_at"] as? Double else { continue }
            items.append(("snapshot:\(id)", row, Int(seen + week)))
        }
        return items.map { id, value, deleteAfter in
            let plain = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data("{}".utf8)
            return Record(id: id, plain: plain, hash: SHA256.hash(data: plain).map { String(format: "%02x", $0) }.joined(),
                          deleteAfter: deleteAfter)
        }
    }

    private nonisolated static func agentsLink() -> JSON? {
        let file = (Config.agentsHome as NSString).expandingTildeInPath + "/userdata/friday-cloud-relay.json"
        guard let stored = FileManager.default.contents(atPath: file).flatMap(decodeJSON),
              stored["enabled"] as? Bool == true,
              let mac = stored["mac"] as? String, let secret = stored["secret"] as? String else { return nil }
        return ["mac": mac, "secret": secret]
    }

    private nonisolated static func seal(_ plain: Data, _ key: SymmetricKey, _ aad: String) throws -> String {
        guard let combined = try AES.GCM.seal(plain, using: key, authenticating: Data(aad.utf8)).combined else {
            throw FridayError("Could not seal a cloud record")
        }
        return combined.base64EncodedString()
    }

    private nonisolated static func open(_ text: String, _ key: SymmetricKey, _ aad: String) throws -> Data {
        guard let data = Data(base64Encoded: text) else { throw FridayError("Cloud record is not base64") }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: Data(aad.utf8))
    }

    private static func date(_ value: Any?) -> Date? {
        if let number = value as? Double { return Date(timeIntervalSince1970: number > 1e11 ? number / 1000 : number) }
        guard let text = value as? String else { return nil }
        return isoPrecise.date(from: text) ?? isoBasic.date(from: text)
    }

    static func selftest() async -> Bool {
        func fail(_ reason: String) -> Bool {
            print("Cloud context selftest: \(reason)")
            return false
        }
        guard Config.contextTestOverrides, let base = Config.contextURL else {
            return fail("needs a debug build and -contextURL")
        }
        guard Account.shared.isSignedIn else { return fail("needs -contextTestIdentity test:<uid>:<email>, or account.json for https") }
        let cloud = shared
        do {
            if base.scheme == "http" {
                let nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64EncodedString()
                    .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
                let probe = base.appendingPathComponent("v1/attest").appending(queryItems: [URLQueryItem(name: "nonce", value: nonce)])
                guard let served = decodeJSON(try await URLSession.shared.data(from: probe).0)?["imageDigest"] as? String else {
                    return fail("unreadable attestation reply")
                }
                UserDefaults.standard.register(defaults: ["attestationJWKS": base.absoluteString + "/test/jwks", "contextDigests": [served]])
            }
            let attested = try await Config.sealed.attest(base)
            print("Cloud context selftest: \(base.host ?? "") attested as \(attested.digest)")

            let marker = "cloudcheck\(UUID().uuidString.prefix(8).lowercased())"
            Memory.shared.add(kind: "fact", text: "The \(marker) record reached the cloud.")
            try await cloud.sync()
            let reader = try await cloud.createToken(name: "selftest read", write: false)
            guard try await mcp(base, reader, "friday_recall", ["query": marker]).contains(marker) else {
                return fail("friday_recall over /mcp did not return the synced memory")
            }
            print("Cloud context selftest: friday_recall returned the synced memory")
            let note = "Remote \(marker) note from an agent."
            let writer = try await cloud.createToken(name: "selftest write", write: true)
            _ = try await mcp(base, writer, "friday_remember", ["text": note])
            try await cloud.sync()
            guard Memory.shared.search(marker, limit: 20).contains(where: { $0.text == note }) else {
                return fail("the friday_remember note was not merged into memory")
            }
            print("Cloud context selftest: friday_remember merged into memory")
            let photo = Data("\(marker) photo".utf8)
            guard let photoID = Memory.shared.storeFile(photo, ext: "jpg") else { return fail("could not keep a saved original") }
            Memory.shared.add(kind: "saved", text: "A \(marker) jacket photo.", origin: Memory.Origin(collection: "Fashion inspo", file: photoID))
            try await cloud.sync()
            guard try await Account.shared.contextRequest("context/files/\(photoID)") == photo,
                  try await mcp(base, reader, "friday_recall", ["query": "\(marker) jacket", "scope": "memory"]).contains(photoID) else {
                return fail("a saved original did not reach the cloud with its note")
            }
            let voice = Data("\(marker) voice note".utf8)
            let voiceID = "file:" + SHA256.hash(data: voice).map { String(format: "%02x", $0) }.joined()
            var upload = URLRequest(url: base.appendingPathComponent("v1/context/files/\(voiceID)"))
            upload.httpMethod = "PUT"
            upload.setValue("Bearer \(writer)", forHTTPHeaderField: "Authorization")
            upload.setValue("audio/x-caf", forHTTPHeaderField: "Content-Type")
            guard (try await URLSession.shared.upload(for: upload, from: voice).1 as? HTTPURLResponse)?.statusCode == 200 else {
                return fail("an agent token could not upload a file")
            }
            _ = try await mcp(base, writer, "friday_remember", ["text": "A \(marker) voice note about the trip.", "collection": "Voice notes", "file": voiceID])
            try await cloud.sync()
            guard let voiceURL = Memory.shared.fileURL(voiceID), (try? Data(contentsOf: voiceURL)) == voice,
                  Memory.shared.search("\(marker) voice", limit: 5).contains(where: { $0.origin?.file == voiceID && $0.kind == "saved" }) else {
                return fail("a file saved by an agent did not land in local memory")
            }
            print("Cloud context selftest: saved originals sync both ways")
            let chat = UUID().uuidString.lowercased()
            _ = try await Account.shared.contextRequest("context/chats/\(chat)", method: "PUT",
                                                        body: encodeJSON(["title": marker, "updated": 1, "messages": [JSON]()]))
            cloud.state = nil
            try await cloud.sync()
            let kept = decodeJSON(try await Account.shared.contextRequest("context/chats"))?["chats"] as? [JSON] ?? []
            guard kept.contains(where: { $0["id"] as? String == chat }) else {
                return fail("a sync from a fresh state deleted a chat written by another device")
            }
            print("Cloud context selftest: a chat from another device survived a fresh sync")
            let previousFace = FaceSettings.current()
            defer { FaceSettings.save(previousFace) }
            let remoteFace = FacePreferences(avatar: .glow, color: .sky, mood: .calm, updated: Date().timeIntervalSince1970 + 60)
            _ = try await Account.shared.contextRequest("context/preferences", method: "PUT",
                                                        body: try JSONEncoder().encode(remoteFace))
            cloud.state = nil
            try await cloud.sync()
            guard FaceSettings.current() == remoteFace else {
                return fail("preferences written by another device did not survive fresh sync or apply locally")
            }
            print("Cloud context selftest: face preferences synced across devices and survived fresh sync")
            let errand = "Open the \(marker) report"
            Config.relayAutomatic = false
            let consent = Subagents.shared.consent
            var asked = ""
            Subagents.shared.consent = { question, _ in
                asked = question
                return false
            }
            _ = try await Account.shared.contextRequest("context/task", method: "POST", body: encodeJSON(["text": errand]))
            try await cloud.sync()
            await Subagents.shared.idle()
            Subagents.shared.consent = consent
            guard asked.contains(errand), Subagents.shared.jobs.isEmpty else { return fail("a task from another device did not wait for approval") }
            print("Cloud context selftest: a task from another device waits for approval")
            try await cloud.erase()
            return !FileManager.default.fileExists(atPath: cloud.keyFile.path)
                && !FileManager.default.fileExists(atPath: cloud.stateFile.path)
        } catch {
            return fail(error.localizedDescription)
        }
    }

    private static func mcp(_ base: URL, _ token: String, _ tool: String, _ arguments: JSON) async throws -> String {
        var request = URLRequest(url: base.appendingPathComponent("mcp"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = encodeJSON(["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                       "params": ["name": tool, "arguments": arguments,
                                                  "_meta": [MCPWire.prefix + "protocolVersion": MCPWire.current]] as JSON])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let result = decodeJSON(data)?["result"] as? JSON,
              result["isError"] as? Bool != true else {
            throw FridayError("\(tool) over /mcp failed: \(String(decoding: data.prefix(300), as: UTF8.self))")
        }
        return String(decoding: encodeJSON(result), as: UTF8.self)
    }
}
