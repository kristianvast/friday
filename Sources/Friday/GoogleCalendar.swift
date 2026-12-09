import AppKit
import CryptoKit
import Foundation
import FridayUI
import Network

/// When the user last spoke or typed to Friday. A save or big change only goes through on a second, identical
/// call made after the user answered the read-back.
enum UserTurns {
    nonisolated(unsafe) static var last = Date.distantPast
    static func heard() { last = Date() }
}

/// Google Calendar through the Calendar API. Sign-in is a Desktop OAuth client (Internal app for a Workspace, External
/// for gmail.com), scope calendar.events only. One client per domain (`google-client-id:<domain>`), one sign-in per
/// email (`google-calendar-refresh:<email>`), listed in `google-calendar-accounts`; all in `Secrets`.
@MainActor
final class GoogleCalendar {
    static let shared = GoogleCalendar()

    static let scope = "https://www.googleapis.com/auth/calendar.events"
    static let clientIDKey = "google-client-id"
    static let clientSecretKey = "google-client-secret"
    static let refreshKey = "google-calendar-refresh"
    static let accountsKey = "google-calendar-accounts"
    static let domainsKey = "google-client-domains"
    static let personalDomain = "gmail.com"
    static func scoped(_ key: String, _ suffix: String) -> String { key + ":" + suffix }

    var http: (URLRequest) async throws -> (Data, Int) = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
    var secret: (String) -> String? = { Secrets.read($0) }
    var store: (String, String) -> Void = { Secrets.write($0, $1) }
    var now: () -> Date = { Date() }
    var lastTurn: () -> Date = { UserTurns.last }
    var zone = TimeZone.current

    private(set) var lastEvent: (id: String, title: String, account: String)?
    private var pending: (fingerprint: String, at: Date)?
    private var access: [String: (token: String, expires: Date)] = [:]
    private let iso = ISO8601DateFormatter()
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func csv(_ value: String) -> [String] {
        value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }
    private func names(_ key: String) -> [String] { Self.csv(secret(key) ?? "") }
    private func setNames(_ key: String, _ values: [String]) {
        var seen = Set<String>()
        store(values.filter { seen.insert($0).inserted }.joined(separator: ","), key)
    }
    static func domain(_ email: String) -> String { email.split(separator: "@").last.map { String($0).lowercased() } ?? "" }

    var accounts: [String] { names(Self.accountsKey).filter { secret(Self.scoped(Self.refreshKey, $0))?.isEmpty == false } }
    var connected: Bool { !accounts.isEmpty }
    var clientDomains: [String] { names(Self.domainsKey) }
    var hasClient: Bool { !clientDomains.isEmpty }

    func client(for domain: String) -> (id: String, secret: String)? {
        guard let id = secret(Self.scoped(Self.clientIDKey, domain)), !id.isEmpty else { return nil }
        return (id, secret(Self.scoped(Self.clientSecretKey, domain)) ?? "")
    }

    /// For the Connections page: one row per connected account, then each Workspace with a client but no account.
    struct Row: Equatable { let email: String?; let domain: String?; let connected: Bool }
    func rows() async -> [Row] {
        Secrets.reload()
        let signedIn = accounts
        let signedInDomains = Set(signedIn.map(Self.domain))
        var rows = signedIn.map { Row(email: $0, domain: Self.domain($0), connected: true) }
        for domain in clientDomains where !signedInDomains.contains(domain) {
            rows.append(Row(email: nil, domain: domain, connected: false))
        }
        return rows
    }

    func disconnect(_ email: String) async {
        let key = Self.scoped(Self.refreshKey, email)
        if let refresh = secret(key), !refresh.isEmpty {
            var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("token=\(refresh)".utf8)
            _ = try? await http(request)
        }
        store("", key)
        setNames(Self.accountsKey, names(Self.accountsKey).filter { $0 != email })
        access[email] = nil
        if lastEvent?.account == email { lastEvent = nil }
        Log.write("google-calendar: disconnected \(email)")
    }

    private func calendarName(_ email: String) -> String {
        accounts.count > 1 ? ", on your \(Self.domain(email)) calendar" : ""
    }

    nonisolated static func runTool(_ name: String, _ arguments: JSON) async -> JSON? {
        guard Tools.googleCalendar.contains(where: { $0["name"] as? String == name }) else { return nil }
        return await shared.run(name, arguments)
    }

    func run(_ name: String, _ arguments: JSON) async -> JSON {
        if name == "calendar_connect" { return await connect(account: (arguments["account"] as? String).flatMap { $0.isEmpty ? nil : $0.lowercased() }) }
        guard !accounts.isEmpty else {
            return ["error": "Google Calendar isn't connected. Offer to connect it (calendar_connect). To fix the event Friday just made meanwhile, use calendar_day to open its day in Chrome."]
        }
        do {
            switch name {
            case "calendar_find": return try await find(arguments)
            case "calendar_change": return try await change(arguments)
            default: return try await delete(arguments)
            }
        } catch {
            return ["error": "Google Calendar: \(error.localizedDescription)"]
        }
    }

    /// calendar_event: with Google connected, the first call returns the read-back to say, and the event is made
    /// only on a second identical call after the user spoke. Not connected, or another account: the filled form
    /// opens in Chrome and the user clicks Save.
    func book(_ arguments: JSON) async -> JSON {
        let draft = CalendarEvent.build(arguments, now: now(), zone: zone)
        guard draft["error"] == nil else { return draft }
        let account = draft["account"] as? String ?? ""
        guard accounts.contains(account) else {
            let reason = accounts.isEmpty ? "Google Calendar isn't connected" : "\(account) isn't connected to Friday (connected: \(accounts.joined(separator: ", ")))"
            var result = await CalendarEvent.open(arguments)
            if result["error"] == nil { result["route"] = "\(reason), so the filled form is open in Chrome. Friday doesn't save it: the user clicks Save." }
            return result
        }
        do {
            return try await create(draft, arguments, on: account)
        } catch {
            return ["error": "Google Calendar: \(error.localizedDescription)"]
        }
    }

    private func create(_ draft: JSON, _ arguments: JSON, on account: String) async throws -> JSON {
        guard let start = draft["start"] as? Date, let end = draft["end"] as? Date, let title = draft["title"] as? String,
              let eventZone = (draft["zone"] as? String).flatMap(TimeZone.init(identifier:)) else { return ["error": "Could not read the event."] }
        let guests = draft["guests"] as? [String] ?? []
        var readBack = draft["say"] as? String ?? title
        let cal = calendarName(account)
        if !cal.isEmpty { readBack = readBack.trimmingCharacters(in: CharacterSet(charactersIn: ".")) + cal + "." }
        if let stop = gate(fingerprint: fingerprint("create", arguments), ask: readBack + " Save it?", guests: guests, notify: arguments["notify"] as? Bool) { return stop }
        var body: JSON = ["summary": title,
                          "start": ["dateTime": stamp(start, eventZone), "timeZone": eventZone.identifier],
                          "end": ["dateTime": stamp(end, eventZone), "timeZone": eventZone.identifier]]
        if !guests.isEmpty { body["attendees"] = guests.map { ["email": $0] } }
        if let details = draft["details"] as? String { body["description"] = details }
        if let location = draft["location"] as? String { body["location"] = location }
        let notify = arguments["notify"] as? Bool == true
        let made = try await send(account, "POST", "events", query: [("sendUpdates", notify ? "all" : "none")], body: body)
        lastEvent = (made["id"] as? String ?? "", title, account)
        CalendarEvent.lastOpened = (title, start, account)
        var result: JSON = ["done": "Saved: " + readBack, "event": summary(made, account), "next": "Tell the user in one short line it's saved."]
        if !guests.isEmpty { result["guests_emailed"] = notify }
        return result
    }

    func find(_ arguments: JSON) async throws -> JSON {
        let text = { (key: String) in ((arguments[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        if (arguments["last"] as? Bool) == true {
            if let lastEvent, let event = try? await get(lastEvent.id, lastEvent.account), event["status"] as? String != "cancelled" {
                return ["events": [summary(event, lastEvent.account)]]
            }
            guard let made = CalendarEvent.lastOpened else { return ["error": "Friday hasn't made or changed an event this session. Ask which one."] }
            let account = made.account.lowercased()
            guard accounts.contains(account) else { return ["error": "The event Friday opened is on \(account), which isn't connected to Friday. Offer to connect it, or use calendar_day."] }
            let events = try await list(account, from: made.start.addingTimeInterval(-60), to: made.start.addingTimeInterval(60), query: nil)
            guard let event = events.first(where: { ($0["summary"] as? String) == made.title }) ?? events.first else {
                return ["error": "The event Friday opened (\(made.title)) isn't on the calendar: it may not have been saved."]
            }
            lastEvent = (event["id"] as? String ?? "", event["summary"] as? String ?? "", account)
            return ["events": [summary(event, account)]]
        }
        let named = text("account").lowercased()
        if !named.isEmpty && !accounts.contains(named) {
            return ["error": "\(named) isn't connected to Friday. Connected: \(accounts.joined(separator: ", ")). Offer to connect it (calendar_connect)."]
        }
        let searched = named.isEmpty ? accounts : [named]
        var from = now().addingTimeInterval(-86_400), to = now().addingTimeInterval(14 * 86_400)
        let dayText = text("day")
        if !dayText.isEmpty {
            guard let day = parse(dayText + "T00:00") else { return ["error": "day must be YYYY-MM-DD."] }
            from = day
            to = day.addingTimeInterval(86_400)
        }
        let fromText = text("from")
        if !fromText.isEmpty { guard let date = parse(fromText) else { return ["error": "from must be YYYY-MM-DDTHH:MM."] }; from = date }
        let toText = text("to")
        if !toText.isEmpty { guard let date = parse(toText) else { return ["error": "to must be YYYY-MM-DDTHH:MM."] }; to = date }
        let queryText = text("query")
        let query = queryText.isEmpty ? nil : queryText
        var found: [(event: JSON, account: String)] = []
        for account in searched {
            found += try await list(account, from: from, to: to, query: query).map { ($0, account) }
        }
        found.sort { (times($0.event)?.0 ?? .distantPast) < (times($1.event)?.0 ?? .distantPast) }
        let guest = text("guest").lowercased()
        if !guest.isEmpty {
            found = found.filter { event, _ in
                others(event).contains { attendee in
                    ((attendee["email"] as? String) ?? "").lowercased().contains(guest)
                        || ((attendee["displayName"] as? String) ?? "").lowercased().contains(guest)
                }
            }
        }
        if let last = lastEvent, let index = found.firstIndex(where: { $0.event["id"] as? String == last.id && $0.account == last.account }) { found.insert(found.remove(at: index), at: 0) }
        guard !found.isEmpty else { return ["events": [], "note": "Nothing matched between \(CalendarEvent.spoken(from, to, zone))\(searched.count > 1 ? " on any connected calendar" : ""). Say so."] }
        var result: JSON = ["events": found.prefix(5).map { summary($0.event, $0.account) }]
        if found.count > 1 { result["note"] = "\(found.count) events match. Read them out and ask which one." }
        return result
    }

    func change(_ arguments: JSON) async throws -> JSON {
        let text = { (key: String) in ((arguments[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let number = { (key: String) in (arguments[key] as? NSNumber)?.intValue }
        let id = text("id")
        guard !id.isEmpty else { return ["error": "Pass the event id from calendar_find."] }
        let (event, account) = try await locate(id, text("account"))
        guard let (start, end, eventZone) = times(event) else { return ["error": "That is an all-day event; Friday only changes events with a time."] }
        let title = event["summary"] as? String ?? "(no title)"
        var patch: JSON = [:]
        var said: [String] = []
        var big = false

        let newTitle = text("title")
        if !newTitle.isEmpty { patch["summary"] = newTitle; said.append("rename it to “\(newTitle)”") }
        var newStart = start, newEnd = end
        let startText = text("start")
        if !startText.isEmpty {
            guard let date = parse(startText, eventZone) else { return ["error": "start must be YYYY-MM-DDTHH:MM."] }
            newStart = date
            newEnd = date.addingTimeInterval(end.timeIntervalSince(start))
            big = true
        }
        if let minutes = number("minutes") {
            guard (5...1440).contains(minutes) else { return ["error": "minutes must be between 5 and 1440."] }
            newEnd = newStart.addingTimeInterval(Double(minutes) * 60)
        }
        if newStart != start || newEnd != end {
            patch["start"] = ["dateTime": stamp(newStart, eventZone), "timeZone": eventZone.identifier]
            patch["end"] = ["dateTime": stamp(newEnd, eventZone), "timeZone": eventZone.identifier]
            said.append(newStart != start ? "move it to \(CalendarEvent.spoken(newStart, newEnd, eventZone))" : "make it \(Int(newEnd.timeIntervalSince(newStart) / 60)) minutes")
        }
        let add = Self.csv(text("add_guests")), remove = Self.csv(text("remove_guests"))
        if let bad = (add + remove).first(where: { !$0.contains("@") }) { return ["error": "“\(bad)” is not a full email address."] }
        if !add.isEmpty || !remove.isEmpty {
            var attendees = (event["attendees"] as? [JSON]) ?? []
            attendees.removeAll { remove.contains((($0["email"] as? String) ?? "").lowercased()) }
            for email in add where !attendees.contains(where: { ($0["email"] as? String)?.lowercased() == email }) { attendees.append(["email": email]) }
            patch["attendees"] = attendees
            if !add.isEmpty { said.append("invite \(add.joined(separator: ", "))") }
            if !remove.isEmpty { said.append("take off \(remove.joined(separator: ", "))") }
            big = true
        }
        if arguments["location"] != nil {
            let location = text("location")
            patch["location"] = location
            said.append("set the place to “\(location)”")
        }
        if arguments["details"] != nil { patch["description"] = text("details"); said.append("change the description") }
        if let minutes = number("reminder_minutes") {
            patch["reminders"] = ["useDefault": false, "overrides": [["method": "popup", "minutes": minutes]]]
            said.append("remind you \(minutes) minutes before")
        }
        guard !patch.isEmpty else { return ["error": "Nothing to change: pass a field to change."] }

        let guests = others(event).compactMap { $0["email"] as? String }
        let notify = arguments["notify"] as? Bool
        let readBack = "“\(title)”, \(CalendarEvent.spoken(start, end, eventZone))\(calendarName(account)): \(said.joined(separator: ", "))"
        if big || !guests.isEmpty {
            if let stop = gate(fingerprint: fingerprint("change " + account, arguments), ask: readBack + "?", guests: guests, notify: notify) { return stop }
        }
        let updated = try await send(account, "PATCH", "events/\(escape(id))", query: [("sendUpdates", notify == true ? "all" : "none")], body: patch)
        lastEvent = (id, updated["summary"] as? String ?? title, account)
        var result: JSON = ["done": readBack, "event": summary(updated, account)]
        if !guests.isEmpty { result["guests_emailed"] = notify == true }
        result["next"] = "Tell the user in one short line what changed."
        return result
    }

    func delete(_ arguments: JSON) async throws -> JSON {
        let id = ((arguments["id"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { return ["error": "Pass the event id from calendar_find."] }
        let (event, account) = try await locate(id, (arguments["account"] as? String) ?? "")
        let title = event["summary"] as? String ?? "(no title)"
        let when = (times(event).map { CalendarEvent.spoken($0.0, $0.1, $0.2) } ?? "all day") + calendarName(account)
        let guests = others(event).compactMap { $0["email"] as? String }
        let notify = arguments["notify"] as? Bool
        if let stop = gate(fingerprint: "delete " + account + " " + id, ask: "Delete “\(title)”, \(when)?", guests: guests, notify: notify) { return stop }
        _ = try await send(account, "DELETE", "events/\(escape(id))", query: [("sendUpdates", notify == true ? "all" : "none")], body: nil)
        if lastEvent?.id == id && lastEvent?.account == account { lastEvent = nil }
        return ["done": "Deleted “\(title)”, \(when)", "guests_emailed": notify == true && !guests.isEmpty]
    }

    /// First call: remember the request and return the question. Second identical call: go ahead only if the user
    /// spoke after the question, and, when there are guests, only with their answer about emailing them.
    private func gate(fingerprint: String, ask: String, guests: [String], notify: Bool?) -> JSON? {
        let question = ask + (guests.isEmpty ? "" : " \(guests.joined(separator: ", ")) \(guests.count == 1 ? "is" : "are") on it: send them an email about it?")
        if let pending, pending.fingerprint == fingerprint, lastTurn() > pending.at {
            if !guests.isEmpty && notify == nil {
                return ["error": "Not done: the event has guests. Ask: \(question) Then call again with notify."]
            }
            self.pending = nil
            return nil
        }
        pending = (fingerprint, now())
        return ["status_note": "Not done yet.", "ask": question,
                "next": "Say the question, wait for the user's answer, and only if they say yes call again with exactly the same arguments\(guests.isEmpty ? "" : " plus notify set to their answer about emailing")."]
    }

    private func fingerprint(_ prefix: String, _ arguments: JSON) -> String {
        var keyed = arguments
        keyed["notify"] = nil
        return prefix + " " + keyed.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "|")
    }

    private func locate(_ id: String, _ named: String) async throws -> (JSON, String) {
        let named = named.trimmingCharacters(in: .whitespaces).lowercased()
        if !named.isEmpty {
            guard accounts.contains(named) else { throw FridayError("\(named) isn't connected to Friday") }
            return (try await get(id, named), named)
        }
        var order = accounts
        if let last = lastEvent, last.id == id, let index = order.firstIndex(of: last.account) { order.insert(order.remove(at: index), at: 0) }
        var failure: Error?
        for account in order {
            do { return (try await get(id, account), account) } catch { failure = error }
        }
        throw failure ?? FridayError("not connected")
    }

    /// The next seven days of every connected account, shaped for Friday Notch's calendar in the notch.
    func notchWidgetEvents() async -> [NotchWidgetCalendarEvent] {
        let start = Calendar.current.startOfDay(for: now())
        var events: [NotchWidgetCalendarEvent] = []
        for account in accounts {
            guard let items = try? await list(account, from: start, to: start.addingTimeInterval(7 * 86_400), query: nil) else { continue }
            for event in items {
                let video = ((event["conferenceData"] as? JSON)?["entryPoints"] as? [JSON])?.first { $0["entryPointType"] as? String == "video" }?["uri"] as? String
                let link = event["hangoutLink"] as? String ?? video ?? ""
                let label = link.isEmpty ? "" : link.contains("zoom.us") ? "Zoom" : link.contains("teams.microsoft") ? "Teams" : "Meet"
                let span: (Date, Date, Bool)?
                if let (from, to, _) = times(event) {
                    span = (from, to, false)
                } else if let day = (event["start"] as? JSON)?["date"] as? String, let from = parse(day + "T00:00") {
                    span = (from, from.addingTimeInterval(86_400), true)
                } else { span = nil }
                guard let (from, to, allDay) = span else { continue }
                events.append(NotchWidgetCalendarEvent(
                    id: "google-\(event["id"] as? String ?? UUID().uuidString)",
                    title: event["summary"] as? String ?? "(no title)",
                    startTime: from.timeIntervalSince1970,
                    endTime: to.timeIntervalSince1970,
                    isAllDay: allDay,
                    calendarTitle: account,
                    colorHex: "#4285F4",
                    location: event["location"] as? String ?? "",
                    meetingURL: link,
                    meetingLabel: label
                ))
            }
        }
        return events
    }

    private func list(_ account: String, from: Date, to: Date, query: String?) async throws -> [JSON] {
        var items: [(String, String)] = [("timeMin", stamp(from, TimeZone(identifier: "UTC")!)), ("timeMax", stamp(to, TimeZone(identifier: "UTC")!)),
                                         ("singleEvents", "true"), ("orderBy", "startTime"), ("maxResults", "25")]
        if let query { items.append(("q", query)) }
        let reply = try await send(account, "GET", "events", query: items, body: nil)
        return ((reply["items"] as? [JSON]) ?? []).filter { $0["status"] as? String != "cancelled" }
    }

    func insertForTest(title: String, start: Date, minutes: Int, on account: String) async throws -> JSON {
        try await send(account, "POST", "events", query: [("sendUpdates", "none")], body: [
            "summary": title,
            "start": ["dateTime": stamp(start, zone), "timeZone": zone.identifier],
            "end": ["dateTime": stamp(start.addingTimeInterval(Double(minutes) * 60), zone), "timeZone": zone.identifier],
        ])
    }

    private func get(_ id: String, _ account: String) async throws -> JSON { try await send(account, "GET", "events/\(escape(id))", query: [], body: nil) }

    private func send(_ account: String, _ method: String, _ path: String, query: [(String, String)], body: JSON?) async throws -> JSON {
        do {
            return try await raw(try await accessToken(account), method, path, query: query, body: body)
        } catch let error as FridayError where error.status == 401 {
            access[account] = nil
            throw error
        }
    }

    private func raw(_ token: String, _ method: String, _ path: String, query: [(String, String)], body: JSON?) async throws -> JSON {
        var components = URLComponents(string: "https://www.googleapis.com/calendar/v3/calendars/primary/\(path)")!
        if !query.isEmpty { components.percentEncodedQuery = query.map { "\($0.0)=\(escape($0.1))" }.joined(separator: "&") }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = encodeJSON(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, status) = try await http(request)
        guard (200..<300).contains(status) else {
            let message = ((decodeJSON(data)?["error"] as? JSON)?["message"] as? String) ?? "HTTP \(status)"
            throw FridayError(message, status: status)
        }
        return data.isEmpty ? [:] : (decodeJSON(data) ?? [:])
    }

    private func accessToken(_ account: String) async throws -> String {
        if let cached = access[account], cached.expires > now().addingTimeInterval(60) { return cached.token }
        guard let refresh = secret(Self.scoped(Self.refreshKey, account)), !refresh.isEmpty, let client = client(for: Self.domain(account)) else {
            throw FridayError("\(account) isn't connected")
        }
        let reply = try await token(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": client.id, "client_secret": client.secret])
        guard let token = reply["access_token"] as? String else {
            throw FridayError("the sign-in for \(account) expired; connect it again")
        }
        access[account] = (token, now().addingTimeInterval(Double((reply["expires_in"] as? NSNumber)?.intValue ?? 3000)))
        return token
    }

    private func token(_ form: [String: String]) async throws -> JSON {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form.map { "\($0.key)=\(escape($0.value))" }.joined(separator: "&").utf8)
        let (data, _) = try await http(request)
        return decodeJSON(data) ?? [:]
    }

    func connect(account: String? = nil, domain: String? = nil) async -> JSON {
        Secrets.reload()
        let signedIn = accounts
        let workspace = account.map(Self.domain) ?? domain
            ?? { let open = clientDomains.filter { d in !signedIn.contains { Self.domain($0) == d } }; return open.count == 1 ? open[0] : nil }()
        guard let client = client(for: workspace ?? "") else {
            return ["error": "Friday has no Google sign-in client\(workspace.map { " for \($0)" } ?? "") yet. Set one up first: Friday --set-google-client <downloaded client file> <Workspace domain, or gmail.com>."]
        }
        let verifier = Self.randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let state = Self.randomString(24)
        guard let (port, codeTask) = Self.waitForCode(state: state) else { return ["error": "Could not listen for Google's reply on this Mac."] }
        let redirect = "http://127.0.0.1:\(port)"
        var link = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        link.queryItems = [URLQueryItem(name: "client_id", value: client.id), URLQueryItem(name: "redirect_uri", value: redirect),
                           URLQueryItem(name: "response_type", value: "code"), URLQueryItem(name: "scope", value: Self.scope),
                           URLQueryItem(name: "code_challenge", value: challenge), URLQueryItem(name: "code_challenge_method", value: "S256"),
                           URLQueryItem(name: "access_type", value: "offline"), URLQueryItem(name: "prompt", value: "consent"),
                           URLQueryItem(name: "state", value: state)]
        if let account { link.queryItems?.append(URLQueryItem(name: "login_hint", value: account)) }
        if let workspace, workspace != Self.personalDomain { link.queryItems?.append(URLQueryItem(name: "hd", value: workspace)) }
        NSWorkspace.shared.open(link.url!)
        guard let code = await codeTask.value else { return ["error": "Google sign-in didn't finish within 3 minutes."] }
        do {
            let reply = try await token(["grant_type": "authorization_code", "code": code, "code_verifier": verifier, "client_id": client.id,
                                         "client_secret": client.secret, "redirect_uri": redirect])
            guard let refresh = reply["refresh_token"] as? String, let token = reply["access_token"] as? String else {
                return ["error": "Google didn't return a lasting sign-in: \(reply["error_description"] ?? reply["error"] ?? "unknown")"]
            }
            let email = ((try await raw(token, "GET", "events", query: [("maxResults", "1")], body: nil)["summary"] as? String) ?? "").lowercased()
            guard email.contains("@") else { return ["error": "Signed in, but Google didn't say which calendar it is. Try again."] }
            store(refresh, Self.scoped(Self.refreshKey, email))
            setNames(Self.accountsKey, names(Self.accountsKey) + [email])
            access[email] = (token, now().addingTimeInterval(Double((reply["expires_in"] as? NSNumber)?.intValue ?? 3000)))
            Log.write("google-calendar: connected \(email)")
            return ["done": "Google Calendar \(email) is connected."]
        } catch {
            return ["error": "Google sign-in failed: \(error.localizedDescription)"]
        }
    }

    private nonisolated static func waitForCode(state: String) -> (UInt16, Task<String?, Never>)? {
        guard let listener = try? NWListener(using: .tcp, on: .any) else { return nil }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        let box = CodeBox()
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                let line = String(data: data ?? Data(), encoding: .utf8)?.split(separator: "\r\n").first ?? ""
                let target = line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                let items = URLComponents(string: "http://x" + target)?.queryItems ?? []
                let code = items.first { $0.name == "code" }?.value
                let ok = code != nil && items.first { $0.name == "state" }?.value == state
                let page = ok ? "Friday is connected to Google Calendar. You can close this tab." : "Friday's Google sign-in didn't finish. You can close this tab and try again."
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

    private func summary(_ event: JSON, _ account: String) -> JSON {
        var result: JSON = ["id": event["id"] ?? "", "account": account, "title": event["summary"] ?? "(no title)"]
        if let (start, end, zone) = times(event) {
            result["when"] = CalendarEvent.spoken(start, end, zone)
            result["minutes"] = Int(end.timeIntervalSince(start) / 60)
        } else { result["when"] = "all day " + (((event["start"] as? JSON)?["date"] as? String) ?? "") }
        let guests = others(event).map(guest)
        if !guests.isEmpty { result["guests"] = guests }
        if let organizer = event["organizer"] as? JSON, organizer["self"] as? Bool != true, let email = organizer["email"] as? String {
            result["organizer"] = (organizer["displayName"] as? String).map { "\($0) (\(email))" } ?? email
        }
        if let location = event["location"] as? String, !location.isEmpty { result["location"] = location }
        let video = ((event["conferenceData"] as? JSON)?["entryPoints"] as? [JSON])?.first { $0["entryPointType"] as? String == "video" }?["uri"] as? String
        if let link = event["hangoutLink"] as? String ?? video { result["call_link"] = link }
        if let description = event["description"] as? String {
            let plain = plainText(fromHTML: description)
            if !plain.isEmpty { result["description"] = plain.count > 1500 ? String(plain.prefix(1500)) + "…" : plain }
        }
        if lastEvent?.id == event["id"] as? String && lastEvent?.account == account { result["last_touched"] = true }
        return result
    }

    private func guest(_ attendee: JSON) -> String {
        let email = attendee["email"] as? String ?? ""
        let reply = ["accepted": "accepted", "declined": "declined", "tentative": "maybe"][attendee["responseStatus"] as? String ?? ""] ?? "no reply"
        let name = (attendee["displayName"] as? String).map { "\($0) (\(email))" } ?? email
        return name + ", " + reply + (attendee["organizer"] as? Bool == true ? ", organizer" : "")
    }

    private func others(_ event: JSON) -> [JSON] {
        ((event["attendees"] as? [JSON]) ?? []).filter { $0["self"] as? Bool != true && $0["resource"] as? Bool != true }
    }

    private func times(_ event: JSON) -> (Date, Date, TimeZone)? {
        guard let start = event["start"] as? JSON, let end = event["end"] as? JSON,
              let startText = start["dateTime"] as? String, let endText = end["dateTime"] as? String,
              let from = iso.date(from: startText), let to = iso.date(from: endText) else { return nil }
        return (from, to, (start["timeZone"] as? String).flatMap(TimeZone.init(identifier:)) ?? zone)
    }

    private func parse(_ value: String, _ in: TimeZone? = nil) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = `in` ?? zone
        formatter.isLenient = false
        for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    private func stamp(_ date: Date, _ zone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = zone
        return formatter.string(from: date)
    }

    private func escape(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: Self.unreserved) ?? value
    }

    /// `Friday --set-google-client <client json> <domain>`: saves a Workspace's (or gmail.com's) Desktop client.
    static func setClient(_ arguments: [String]) -> Int32 {
        guard arguments.count >= 2, let data = FileManager.default.contents(atPath: arguments[0]),
              let installed = decodeJSON(data)?["installed"] as? JSON, let id = installed["client_id"] as? String, !id.isEmpty else {
            print("Give the Desktop client file from Google Cloud and the Workspace domain (or gmail.com), for example: client_secret_....json example.com")
            return 2
        }
        let domain = arguments[1].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        guard domain.contains("."), !domain.contains("@") else { print("The second argument is the Workspace domain, for example example.com"); return 2 }
        let domains = csv(Secrets.read(domainsKey) ?? "").filter { $0 != domain } + [domain]
        guard Secrets.write(id, scoped(clientIDKey, domain)), Secrets.write((installed["client_secret"] as? String) ?? "", scoped(clientSecretKey, domain)),
              Secrets.write(domains.joined(separator: ","), domainsKey) else { print("Could not save \(Secrets.file.path)."); return 1 }
        print("Saved the Google client for \(domain).")
        return 0
    }

    private static func randomString(_ count: Int) -> String {
        let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<count).map { _ in characters.randomElement()! })
    }
}
