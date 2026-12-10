import Foundation

/// Gmail through the Gmail API, for the accounts with Mail on in `GoogleAccounts`: search, read a thread, and save a
/// draft the user sends themselves. Friday never sends mail.
@MainActor
final class Gmail {
    static let shared = Gmail()

    let google: GoogleAccounts
    init(google: GoogleAccounts = .shared) { self.google = google }

    var http: (URLRequest) async throws -> (Data, Int) = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    nonisolated static func runTool(_ name: String, _ arguments: JSON) async -> JSON? {
        guard Tools.gmail.contains(where: { $0["name"] as? String == name }) else { return nil }
        return await shared.run(name, arguments)
    }

    func run(_ name: String, _ arguments: JSON) async -> JSON {
        let text = { (key: String) in ((arguments[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let accounts = google.accounts(for: .mail)
        guard !accounts.isEmpty else { return ["error": "Gmail is off. The user turns it on under Connections in Friday's settings."] }
        let named = text("account").lowercased()
        if !named.isEmpty && !accounts.contains(named) {
            return ["error": "Gmail is off for \(named). On for: \(accounts.joined(separator: ", "))."]
        }
        do {
            switch name {
            case "mail_find":
                guard !text("query").isEmpty else { return ["error": "Pass query, in Gmail search words."] }
                return try await find(text("query"), in: named.isEmpty ? accounts : [named])
            case "mail_read":
                guard !text("id").isEmpty else { return ["error": "Pass the thread id from mail_find."] }
                guard let account = named.isEmpty ? (accounts.count == 1 ? accounts[0] : nil) : named else {
                    return ["error": "Pass the thread's account from mail_find."]
                }
                return try await read(text("id"), account)
            default:
                guard !text("body").isEmpty else { return ["error": "Pass the body of the draft."] }
                guard let account = named.isEmpty ? (accounts.count == 1 ? accounts[0] : nil) : named else {
                    return ["error": "Gmail is on for \(accounts.joined(separator: " and ")): pass account (the thread's, else ask which)."]
                }
                return try await draft(arguments, account)
            }
        } catch {
            return ["error": "Gmail: \(error.localizedDescription)"]
        }
    }

    /// Threads matching `query` across every account with Mail on, newest first; empty when Gmail is off.
    func recent(_ query: String, limit: Int) async throws -> [JSON] {
        let accounts = google.accounts(for: .mail)
        guard !accounts.isEmpty else { return [] }
        return (try await find(query, in: accounts, limit: limit))["threads"] as? [JSON] ?? []
    }

    private func find(_ query: String, in accounts: [String], limit: Int = 5) async throws -> JSON {
        var found: [(date: Double, thread: JSON)] = []
        for account in accounts {
            let list = try await api(account, "GET", "threads", query: [("q", query), ("maxResults", String(limit))])
            for item in (list["threads"] as? [JSON]) ?? [] {
                guard let id = item["id"] as? String else { continue }
                let thread = try await api(account, "GET", "threads/\(id)", query: [("format", "metadata"), ("metadataHeaders", "From"),
                                                                                  ("metadataHeaders", "Subject"), ("metadataHeaders", "Date")])
                let messages = (thread["messages"] as? [JSON]) ?? []
                guard let last = messages.last else { continue }
                let unread = messages.contains { (($0["labelIds"] as? [String]) ?? []).contains("UNREAD") }
                found.append((Double(last["internalDate"] as? String ?? "") ?? 0, [
                    "id": id, "account": account, "subject": header(last, "Subject") ?? "(no subject)", "from": header(last, "From") ?? "",
                    "date": header(last, "Date") ?? "", "messages": messages.count, "unread": unread,
                    "snippet": plainText(fromHTML: last["snippet"] as? String ?? ""),
                ]))
            }
        }
        guard !found.isEmpty else { return ["threads": [], "note": "No mail matched \(query). Say so."] }
        return ["threads": found.sorted { $0.date > $1.date }.prefix(limit).map(\.thread)]
    }

    private func read(_ id: String, _ account: String) async throws -> JSON {
        let thread = try await api(account, "GET", "threads/\(id)", query: [("format", "full")])
        let messages = (thread["messages"] as? [JSON]) ?? []
        let shown = messages.suffix(8).map { message -> JSON in
            var body = text(message["payload"] as? JSON ?? [:])
            if body.count > 4000 { body = String(body.prefix(4000)) + "…" }
            var result: JSON = ["from": header(message, "From") ?? "", "to": header(message, "To") ?? "", "date": header(message, "Date") ?? "", "text": body]
            if let cc = header(message, "Cc") { result["cc"] = cc }
            return result
        }
        var result: JSON = ["id": id, "account": account, "subject": messages.first.flatMap { header($0, "Subject") } ?? "(no subject)", "messages": shown]
        if messages.count > shown.count { result["earlier"] = "\(messages.count - shown.count) earlier messages left out" }
        return result
    }

    private func draft(_ arguments: JSON, _ account: String) async throws -> JSON {
        let text = { (key: String) in ((arguments[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var to = text("to"), subject = text("subject")
        var lines: [String] = []
        let threadID = text("thread_id")
        if !threadID.isEmpty {
            let thread = try await api(account, "GET", "threads/\(threadID)", query: [("format", "metadata"), ("metadataHeaders", "From"), ("metadataHeaders", "Reply-To"),
                                                                                    ("metadataHeaders", "Subject"), ("metadataHeaders", "Message-ID")])
            guard let last = (thread["messages"] as? [JSON])?.last else { return ["error": "That thread is empty."] }
            if to.isEmpty { to = header(last, "Reply-To") ?? header(last, "From") ?? "" }
            if subject.isEmpty, let original = header(last, "Subject") { subject = original.lowercased().hasPrefix("re:") ? original : "Re: " + original }
            if let messageID = header(last, "Message-ID") { lines += ["In-Reply-To: \(messageID)", "References: \(messageID)"] }
        }
        guard !to.isEmpty else { return ["error": "Pass to, or thread_id to reply."] }
        lines = ["To: \(to)"] + (text("cc").isEmpty ? [] : ["Cc: \(text("cc"))"])
            + ["Subject: =?UTF-8?B?\(Data(subject.utf8).base64EncodedString())?="] + lines
            + ["MIME-Version: 1.0", "Content-Type: text/plain; charset=\"UTF-8\"", "Content-Transfer-Encoding: base64", "",
               Data(text("body").utf8).base64EncodedString(options: .lineLength76Characters)]
        var message: JSON = ["raw": Self.base64URL(Data(lines.joined(separator: "\r\n").utf8))]
        if !threadID.isEmpty { message["threadId"] = threadID }
        _ = try await api(account, "POST", "drafts", body: ["message": message])
        return ["done": "Draft saved in \(account)'s Gmail: “\(subject)” to \(to).",
                "link": "https://mail.google.com/mail/u/\(account)/#drafts",
                "next": "Tell the user in one short line the draft is in Gmail's Drafts for them to check and send."]
    }

    private func header(_ message: JSON, _ name: String) -> String? {
        let headers = ((message["payload"] as? JSON)?["headers"] as? [JSON]) ?? []
        return headers.first { ($0["name"] as? String)?.caseInsensitiveCompare(name) == .orderedSame }?["value"] as? String
    }

    private func text(_ part: JSON) -> String {
        let type = part["mimeType"] as? String ?? ""
        if let data = (part["body"] as? JSON)?["data"] as? String, let decoded = Self.decode(data) {
            if type == "text/plain" { return decoded.trimmingCharacters(in: .whitespacesAndNewlines) }
            if type == "text/html" { return plainText(fromHTML: decoded) }
        }
        let parts = (part["parts"] as? [JSON]) ?? []
        if let plain = parts.first(where: { $0["mimeType"] as? String == "text/plain" }) { return text(plain) }
        return parts.lazy.map(text).first { !$0.isEmpty } ?? ""
    }

    private static func decode(_ base64URL: String) -> String? {
        var value = base64URL.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        value += String(repeating: "=", count: (4 - value.count % 4) % 4)
        return Data(base64Encoded: value).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private func api(_ account: String, _ method: String, _ path: String, query: [(String, String)] = [], body: JSON? = nil) async throws -> JSON {
        var components = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/\(path)")!
        if !query.isEmpty { components.percentEncodedQuery = query.map { "\($0.0)=\(GoogleAccounts.escape($0.1))" }.joined(separator: "&") }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("Bearer \(try await google.accessToken(account, for: .mail))", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = encodeJSON(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, status) = try await http(request)
        guard (200..<300).contains(status) else {
            if status == 401 { google.forgetAccess(account) }
            throw FridayError(((decodeJSON(data)?["error"] as? JSON)?["message"] as? String) ?? "HTTP \(status)", status: status)
        }
        return decodeJSON(data) ?? [:]
    }

    static func selftest() async -> Bool {
        var ok = true
        func check(_ condition: Bool, _ label: String) {
            print("gmail: \(condition ? "ok" : "FAILED") \(label)")
            ok = ok && condition
        }
        let ada = "ada@example.com"
        let google = GoogleAccounts()
        var keys = [GoogleAccounts.accountsKey: ada, GoogleAccounts.refreshKey(ada): "refresh", GoogleAccounts.servicesKey(ada): "calendar"]
        google.secret = { keys[$0] }
        google.store = { keys[$1] = $0 }
        let gmail = Gmail(google: google)
        let encoded = { (text: String) in base64URL(Data(text.utf8)) }
        let thread: JSON = ["id": "t1", "messages": [[
            "internalDate": "1700000000000", "labelIds": ["INBOX", "UNREAD"], "snippet": "Can we move it to Friday&#39;s slot?",
            "payload": ["mimeType": "multipart/alternative",
                        "headers": [["name": "From", "value": "Sam <sam@example.net>"], ["name": "Subject", "value": "Planning"],
                                    ["name": "Message-ID", "value": "<m1@example.net>"], ["name": "To", "value": ada]],
                        "parts": [["mimeType": "text/html", "body": ["data": encoded("<p>Hi <b>Ada</b></p>")]],
                                  ["mimeType": "text/plain", "body": ["data": encoded("Hi Ada,\nCan we move it?")]]]],
        ]]]
        var drafts: [JSON] = []
        let stub: (URLRequest) async throws -> (Data, Int) = { request in
            let url = request.url!
            if url.host == "oauth2.googleapis.com" { return (encodeJSON(["access_token": "token", "expires_in": 3600]), 200) }
            if url.path.hasSuffix("/threads") { return (encodeJSON(["threads": [["id": "t1"]]]), 200) }
            if url.path.hasSuffix("/drafts") { drafts.append(request.httpBody.flatMap(decodeJSON) ?? [:]); return (encodeJSON(["id": "d1"]), 200) }
            return (encodeJSON(thread), 200)
        }
        google.http = stub
        gmail.http = stub

        let off = await gmail.run("mail_find", ["query": "from:sam"])
        check(((off["error"] as? String) ?? "").contains("Connections"), "with Gmail off it says where to turn it on")
        keys[GoogleAccounts.servicesKey(ada)] = "calendar,mail"
        let found = ((await gmail.run("mail_find", ["query": "from:sam"]))["threads"] as? [JSON])?.first ?? [:]
        check(found["subject"] as? String == "Planning" && found["from"] as? String == "Sam <sam@example.net>" && found["unread"] as? Bool == true
              && found["snippet"] as? String == "Can we move it to Friday's slot?", "found the thread: \(found)")
        let read = ((await gmail.run("mail_read", ["id": "t1"]))["messages"] as? [JSON])?.first ?? [:]
        check(read["text"] as? String == "Hi Ada,\nCan we move it?", "reads the plain-text part: \(read["text"] ?? "")")
        let saved = await gmail.run("mail_draft", ["thread_id": "t1", "body": "Friday works. Æ, ø and å too."])
        let message = drafts.first?["message"] as? JSON ?? [:]
        let raw = decode(message["raw"] as? String ?? "") ?? ""
        let body = raw.components(separatedBy: "\r\n\r\n").last.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }.flatMap { String(data: $0, encoding: .utf8) }
        check(saved["done"] != nil && message["threadId"] as? String == "t1", "draft saved in the thread: \(saved["done"] ?? saved["error"] ?? "")")
        check(raw.contains("To: Sam <sam@example.net>\r\n") && raw.contains("In-Reply-To: <m1@example.net>") && raw.contains("Subject: =?UTF-8?B?\(Data("Re: Planning".utf8).base64EncodedString())?="),
              "reply goes to Sam with Re: Planning")
        check(body == "Friday works. Æ, ø and å too.", "body survives the encoding: \(body ?? "nil")")
        return ok
    }
}
