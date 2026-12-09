import Foundation

extension GoogleCalendar {
    @MainActor
    static func selftest() async -> Bool {
        var ok = true
        func check(_ condition: Bool, _ label: String) {
            print("google-calendar: \(condition ? "ok" : "FAILED") \(label)")
            ok = ok && condition
        }
        let google = GoogleAccounts()
        var keys = [GoogleAccounts.accountsKey: "ada@example.com", GoogleAccounts.refreshKey("ada@example.com"): "refresh", GoogleAccounts.servicesKey("ada@example.com"): "calendar"]
        google.secret = { keys[$0] }
        google.store = { keys[$1] = $0 }
        let calendar = GoogleCalendar(google: google)
        calendar.zone = TimeZone(identifier: "Europe/London")!
        var clock = ISO8601DateFormatter().date(from: "2026-12-02T12:00:00Z")!
        var turn = Date.distantPast
        calendar.now = { clock }
        calendar.lastTurn = { turn }

        var events: [String: JSON] = [
            "gym": ["id": "gym", "summary": "Prepare for a meeting",
                     "start": ["dateTime": "2026-12-10T08:30:00Z", "timeZone": "Europe/London"], "end": ["dateTime": "2026-12-10T09:00:00Z", "timeZone": "Europe/London"],
                     "attendees": [["email": "ada@example.com", "self": true]]],
            "sam": ["id": "sam", "summary": "Coffee with Sam",
                      "start": ["dateTime": "2026-12-07T15:00:00Z"], "end": ["dateTime": "2026-12-07T15:30:00Z"],
                      "attendees": [["email": "ada@example.com", "self": true], ["email": "sam@example.net", "displayName": "Sam", "responseStatus": "tentative", "organizer": true]],
                      "organizer": ["email": "sam@example.net", "displayName": "Sam"], "location": "Monmouth, Borough",
                      "hangoutLink": "https://meet.google.com/abc-defg-hij", "description": "<p>Agenda:</p><ul><li>Q1 plan &amp; budget</li></ul>"],
            "sync": ["id": "sync", "summary": "Weekly sync",
                       "start": ["dateTime": "2026-12-07T15:00:00Z"], "end": ["dateTime": "2026-12-07T15:45:00Z"]],
        ]
        var calls: [(method: String, path: String, query: String, body: JSON?)] = []
        calendar.http = { request in
            let url = request.url!
            if url.host == "oauth2.googleapis.com" { return (encodeJSON(["access_token": "token", "expires_in": 3600]), 200) }
            let path = url.path.replacingOccurrences(of: "/calendar/v3/calendars/primary/", with: "")
            let body = request.httpBody.flatMap(decodeJSON)
            calls.append((request.httpMethod ?? "GET", path, url.query ?? "", body))
            if path == "events" {
                let query = url.query ?? ""
                let list = events.values.filter { event in
                    guard let q = URLComponents(string: "x?" + query)?.queryItems?.first(where: { $0.name == "q" })?.value else { return true }
                    return ((event["summary"] as? String) ?? "").lowercased().contains(q.lowercased())
                }.sorted { ($0["id"] as! String) < ($1["id"] as! String) }
                return (encodeJSON(["items": list]), 200)
            }
            let id = String(path.dropFirst("events/".count))
            guard var event = events[id] else { return (encodeJSON(["error": ["message": "Not Found"]]), 404) }
            switch request.httpMethod {
            case "PATCH":
                for (key, value) in body ?? [:] { event[key] = value }
                events[id] = event
                return (encodeJSON(event), 200)
            case "DELETE":
                events[id] = nil
                return (Data(), 204)
            default: return (encodeJSON(event), 200)
            }
        }
        google.http = calendar.http
        func say() { turn = clock.addingTimeInterval(1); clock = clock.addingTimeInterval(2) }

        CalendarEvent.lastOpened = ("Prepare for a meeting", ISO8601DateFormatter().date(from: "2026-12-10T08:30:00Z")!, "ada@example.com")
        let last = await calendar.run("calendar_find", ["last": true])
        let lastID = ((last["events"] as? [JSON])?.first?["id"] as? String) ?? ""
        check(lastID == "gym", "\"change it\" finds the event the form made")
        let renamed = await calendar.run("calendar_change", ["id": "gym", "title": "Gym"])
        check(renamed["done"] != nil && (events["gym"]?["summary"] as? String) == "Gym", "a rename with no guests saves at once")
        check(calls.last?.query.contains("sendUpdates=none") == true, "a rename sends no email")
        check(calls.last?.body?["start"] == nil, "a rename leaves the time alone")

        let move: JSON = ["id": "gym", "start": "2026-12-10T10:00"]
        let first = await calendar.run("calendar_change", move)
        check(first["ask"] != nil && first["done"] == nil, "a move asks first: \(first["ask"] ?? "")")
        check(((events["gym"]?["start"] as? JSON)?["dateTime"] as? String) == "2026-12-10T08:30:00Z", "nothing moved before the yes")
        let tooSoon = await calendar.run("calendar_change", move)
        check(tooSoon["done"] == nil, "calling again without the user speaking still doesn't move it")
        say()
        let moved = await calendar.run("calendar_change", move)
        let start = ((events["gym"]?["start"] as? JSON)?["dateTime"] as? String) ?? ""
        let end = ((events["gym"]?["end"] as? JSON)?["dateTime"] as? String) ?? ""
        check(moved["done"] != nil && start.hasPrefix("2026-12-10T10:00:00") && end.hasPrefix("2026-12-10T10:30:00"), "after a yes it moves to 10:00 and keeps 30 minutes (\(start) to \(end))")
        let other = await calendar.run("calendar_change", ["id": "gym", "start": "2026-12-10T11:00"])
        check(other["ask"] != nil, "a different move asks again")

        let byPerson = await calendar.run("calendar_find", ["guest": "sam", "day": "2026-12-07"])
        check(((byPerson["events"] as? [JSON]) ?? []).map { $0["id"] as? String } == ["sam"], "found by guest name")
        let details = (byPerson["events"] as? [JSON])?.first ?? [:]
        check((details["guests"] as? [String]) == ["Sam (sam@example.net), maybe, organizer"] && (details["organizer"] as? String) == "Sam (sam@example.net)", "guests carry name, email and reply: \(details["guests"] ?? "")")
        check((details["location"] as? String) == "Monmouth, Borough" && (details["call_link"] as? String) == "https://meet.google.com/abc-defg-hij", "location and call link")
        check((details["description"] as? String) == "Agenda:\nQ1 plan & budget", "description as plain text: \(details["description"] ?? "")")
        let push: JSON = ["id": "sam", "start": "2026-12-07T15:30"]
        let ask = await calendar.run("calendar_change", push)
        check(((ask["ask"] as? String) ?? "").contains("sam@example.net"), "the question names the guest: \(ask["ask"] ?? "")")
        say()
        let noAnswer = await calendar.run("calendar_change", push)
        check(noAnswer["done"] == nil && noAnswer["error"] != nil, "with a guest it needs notify before saving")
        var withNo = push
        withNo["notify"] = false
        let pushed = await calendar.run("calendar_change", withNo)
        check(pushed["done"] != nil && calls.last?.query.contains("sendUpdates=none") == true, "a no saves without emailing Sam")
        let rename = await calendar.run("calendar_change", ["id": "sam", "title": "Coffee"])
        check(rename["ask"] != nil, "even a rename asks when there are guests")

        let del = await calendar.run("calendar_delete", ["id": "gym"])
        check(del["ask"] != nil && events["gym"] != nil, "delete asks first")
        say()
        let deleted = await calendar.run("calendar_delete", ["id": "gym"])
        check(deleted["done"] != nil && events["gym"] == nil, "deleted after a yes")

        let several = await calendar.run("calendar_find", ["day": "2026-12-07"])
        check(((several["events"] as? [JSON]) ?? []).count == 2 && several["note"] != nil, "two events that day: both listed with a note to ask")

        check(calendar.connected, "connected before disconnect")
        await google.disconnect("ada@example.com")
        check(!calendar.connected && (keys[GoogleAccounts.refreshKey("ada@example.com")] ?? "").isEmpty && google.known.isEmpty, "disconnect clears the sign-in and the account")

        let off = await calendar.run("calendar_find", ["last": true])
        check(((off["error"] as? String) ?? "").contains("calendar_day"), "not connected says to use calendar_day")

        let link = CalendarEvent.dayLink(day: "2026-12-10", account: "Ada@Example.com")
        check(link == "https://calendar.google.com/calendar/r/day/2026/12/10?authuser=ada%40example.com", "day link: \(link ?? "nil")")
        check(CalendarEvent.dayLink(day: "10 Dec", account: "a@b.com") == nil, "bad day refused")
        return ok
    }

    @MainActor
    static func liveSelftest() async -> Bool {
        let calendar = GoogleCalendar.shared
        guard !calendar.accounts.isEmpty else { print("google-calendar-live: not connected"); return false }
        var ok = true
        func check(_ condition: Bool, _ label: String) {
            print("google-calendar-live: \(condition ? "ok" : "FAILED") \(label)")
            ok = ok && condition
        }
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        let tomorrow = day.string(from: Date().addingTimeInterval(86_400))
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = calendar.zone
        local.dateFormat = "yyyy-MM-dd'T'HH:mm"
        guard let start = local.date(from: tomorrow + "T09:00") else { return false }
        let created: JSON
        do {
            created = try await calendar.insertForTest(title: "Friday test", start: start, minutes: 30, on: calendar.accounts[0])
        } catch {
            print("google-calendar-live: could not create the test event: \(error.localizedDescription)")
            return false
        }
        let id = created["id"] as? String ?? ""
        check(!id.isEmpty, "test event created")
        let found = await calendar.run("calendar_find", ["query": "Friday test", "day": tomorrow])
        check(((found["events"] as? [JSON]) ?? []).contains { $0["id"] as? String == id }, "found by title and day")
        let renamed = await calendar.run("calendar_change", ["id": id, "title": "Friday test renamed"])
        check(renamed["done"] != nil, "renamed at once: \(renamed["done"] ?? renamed["error"] ?? "")")
        let move: JSON = ["id": id, "start": tomorrow + "T10:00"]
        let ask = await calendar.run("calendar_change", move)
        check(ask["ask"] != nil, "move asks first")
        UserTurns.heard()
        let moved = await calendar.run("calendar_change", move)
        check(((moved["event"] as? JSON)?["when"] as? String)?.contains("10:00 to 10:30") == true, "moved to 10:00, still 30 minutes: \(moved["event"] ?? moved["error"] ?? "")")
        let last = await calendar.run("calendar_find", ["last": true])
        check(((last["events"] as? [JSON])?.first?["id"] as? String) == id, "\"change it\" finds it")
        _ = await calendar.run("calendar_delete", ["id": id])
        UserTurns.heard()
        let deleted = await calendar.run("calendar_delete", ["id": id])
        check(deleted["done"] != nil, "deleted: \(deleted["done"] ?? deleted["error"] ?? "")")
        return ok
    }

    @MainActor
    static func bookSelftest() async -> Bool {
        var ok = true
        func check(_ condition: Bool, _ label: String) {
            print("calendar-book: \(condition ? "ok" : "FAILED") \(label)")
            ok = ok && condition
        }
        let google = GoogleAccounts()
        let keys = [GoogleAccounts.accountsKey: "ada@example.com", GoogleAccounts.refreshKey("ada@example.com"): "refresh", GoogleAccounts.servicesKey("ada@example.com"): "calendar"]
        google.secret = { keys[$0] }
        google.store = { _, _ in }
        let calendar = GoogleCalendar(google: google)
        let london = TimeZone(identifier: "Europe/London")!
        calendar.zone = london
        var clock = ISO8601DateFormatter().date(from: "2026-12-02T12:00:00Z")!
        var turn = Date.distantPast
        calendar.now = { clock }
        calendar.lastTurn = { turn }
        var made: [(query: String, body: JSON)] = []
        calendar.http = { request in
            let url = request.url!
            if url.host == "oauth2.googleapis.com" { return (encodeJSON(["access_token": "token", "expires_in": 3600]), 200) }
            if request.httpMethod == "POST" {
                var event = request.httpBody.flatMap(decodeJSON) ?? [:]
                made.append((url.query ?? "", event))
                event["id"] = "new\(made.count)"
                return (encodeJSON(event), 200)
            }
            return (encodeJSON(["summary": "ada@example.com", "items": []]), 200)
        }
        google.http = calendar.http
        func say() { turn = clock.addingTimeInterval(1); clock = clock.addingTimeInterval(2) }
        let gym: JSON = ["title": "Gym", "start": "2026-12-10T08:30", "account": "ada@example.com"]

        let first = await calendar.book(gym)
        check((first["ask"] as? String) == "Gym, Thursday 10 December, 8:30 to 9:00. Save it?", "read-back: \(first["ask"] ?? first["error"] ?? "")")
        check(made.isEmpty, "nothing saved on the first call")
        let tooSoon = await calendar.book(gym)
        check(tooSoon["done"] == nil && made.isEmpty, "no save without the user speaking")
        say()
        let saved = await calendar.book(gym)
        let body = made.first?.body ?? [:]
        check(saved["done"] != nil && made.count == 1, "saved after a yes: \(saved["done"] ?? saved["error"] ?? "")")
        check((body["summary"] as? String) == "Gym" && body["description"] == nil && body["attendees"] == nil, "title Gym, no description, no guests")
        check(((body["start"] as? JSON)?["dateTime"] as? String) == "2026-12-10T08:30:00Z" && ((body["end"] as? JSON)?["dateTime"] as? String) == "2026-12-10T09:00:00Z", "8:30 to 9:00 London")
        check(made.first?.query.contains("sendUpdates=none") == true, "no email")
        check(calendar.lastEvent?.id == "new1", "remembered for \"change it\"")

        let lunch: JSON = ["title": "Lunch with Max", "start": "2026-12-03T13:00", "account": "ada@example.com"]
        _ = await calendar.book(lunch)
        var later = lunch
        later["start"] = "2026-12-03T13:30"
        say()
        let corrected = await calendar.book(later)
        check(((corrected["ask"] as? String) ?? "").contains("13:30") && made.count == 1, "a correction reads back the new time: \(corrected["ask"] ?? "")")
        say()
        _ = await calendar.book(later)
        check(made.count == 2 && (((made.last?.body["start"] as? JSON)?["dateTime"] as? String) ?? "").hasPrefix("2026-12-03T13:30"), "saved at 13:30 after a yes")

        let coffee: JSON = ["title": "Coffee with Sam", "start": "2026-12-07T15:00", "account": "ada@example.com", "guests": "sam@example.net"]
        let ask = await calendar.book(coffee)
        check(((ask["ask"] as? String) ?? "").contains("with sam@example.net") && ((ask["ask"] as? String) ?? "").contains("send them an email"), "asks about the invitation: \(ask["ask"] ?? "")")
        say()
        let noAnswer = await calendar.book(coffee)
        check(noAnswer["done"] == nil && made.count == 2, "with a guest it needs notify")
        var no = coffee
        no["notify"] = false
        let quiet = await calendar.book(no)
        check(quiet["done"] != nil && made.last?.query.contains("sendUpdates=none") == true && (made.last?.body["attendees"] as? [JSON])?.count == 1, "a no saves with Sam on it and no email")

        let dentist: JSON = ["title": "Dentist", "start": "2026-12-14T10:00", "account": "ada@example.com", "location": "Harley Street"]
        _ = await calendar.book(dentist)
        say()
        _ = await calendar.book(dentist)
        check((made.last?.body["summary"] as? String) == "Dentist" && (made.last?.body["location"] as? String) == "Harley Street", "title Dentist, location Harley Street")

        let ny = CalendarEvent.build(["title": "Call", "start": "2026-12-07T10:00", "account": "a@b.com", "time_zone": "America/New_York"], now: clock, zone: london)
        check((ny["say"] as? String) == "Call, Monday 7 December, 10:00 to 10:30 America/New_York time.", "zone said when not the Mac's: \(ny["say"] ?? "")")
        let past = await calendar.book(["title": "Old", "start": "2026-12-01T10:00", "account": "ada@example.com"])
        check(past["error"] != nil, "past start still refused")
        return ok
    }

    @MainActor
    static func accountsSelftest() async -> Bool {
        var ok = true
        func check(_ condition: Bool, _ label: String) {
            print("calendar-accounts: \(condition ? "ok" : "FAILED") \(label)")
            ok = ok && condition
        }
        let pp = "ada@example.com", mm = "ada@example.org"
        let google = GoogleAccounts()
        var keys = [GoogleAccounts.refreshKey(pp): "r-pp", GoogleAccounts.servicesKey(pp): "calendar",
                    GoogleAccounts.refreshKey(mm): "r-mm", GoogleAccounts.servicesKey(mm): "calendar,mail", GoogleAccounts.accountsKey: mm + "," + pp]
        google.secret = { keys[$0] }
        google.store = { keys[$1] = $0 }
        let calendar = GoogleCalendar(google: google)
        calendar.zone = TimeZone(identifier: "Europe/London")!
        var clock = ISO8601DateFormatter().date(from: "2026-12-02T12:00:00Z")!
        var turn = Date.distantPast
        calendar.now = { clock }
        calendar.lastTurn = { turn }
        func say() { turn = clock.addingTimeInterval(1); clock = clock.addingTimeInterval(2) }
        let owner = ["tok:r-pp": pp, "tok:r-mm": mm]
        var clients: [String: String] = [:]
        var events: [String: [String: JSON]] = [
            pp: ["pp1": ["id": "pp1", "summary": "Gym", "start": ["dateTime": "2026-12-10T08:30:00Z"], "end": ["dateTime": "2026-12-10T09:00:00Z"]]],
            mm: ["mm1": ["id": "mm1", "summary": "Team standup", "start": ["dateTime": "2026-12-10T08:00:00Z"], "end": ["dateTime": "2026-12-10T08:15:00Z"]]],
        ]
        var revoked: [String] = []
        var used: [(account: String, method: String)] = []
        calendar.http = { request in
            let url = request.url!
            if url.path == "/revoke" || url.host == "oauth2.googleapis.com" {
                let form = Dictionary(uniqueKeysWithValues: (String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "")
                    .split(separator: "&").compactMap { pair -> (String, String)? in
                        let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
                        return parts.count == 2 ? (parts[0], parts[1]) : nil
                    })
                if url.path == "/revoke" { revoked.append(form["token"] ?? ""); return (Data(), 200) }
                let refresh = form["refresh_token"] ?? ""
                clients[refresh] = form["client_id"] ?? ""
                return (encodeJSON(["access_token": "tok:" + refresh, "expires_in": 3600]), 200)
            }
            let token = String((request.value(forHTTPHeaderField: "Authorization") ?? "").dropFirst("Bearer ".count))
            guard let account = owner[token] else { return (encodeJSON(["error": ["message": "Invalid token"]]), 401) }
            used.append((account, request.httpMethod ?? "GET"))
            let path = url.path.replacingOccurrences(of: "/calendar/v3/calendars/primary/", with: "")
            if path == "events" {
                if request.httpMethod == "POST" {
                    var event = request.httpBody.flatMap(decodeJSON) ?? [:]
                    event["id"] = "new"
                    events[account]?["new"] = event
                    return (encodeJSON(event), 200)
                }
                return (encodeJSON(["summary": account, "items": Array(events[account]!.values)]), 200)
            }
            let id = String(path.dropFirst("events/".count))
            guard var event = events[account]?[id] else { return (encodeJSON(["error": ["message": "Not Found"]]), 404) }
            if request.httpMethod == "PATCH" {
                for (key, value) in request.httpBody.flatMap(decodeJSON) ?? [:] { event[key] = value }
                events[account]?[id] = event
            }
            return (encodeJSON(event), 200)
        }
        google.http = calendar.http

        let both = await calendar.run("calendar_find", ["day": "2026-12-10"])
        check(calendar.accounts == [mm, pp], "both accounts connected: \(calendar.accounts)")
        check(clients.keys.sorted() == ["r-mm", "r-pp"] && Set(clients.values) == [Config.googleClientID], "each account refreshes its own sign-in with Friday's client: \(clients)")

        let found = (both["events"] as? [JSON]) ?? []
        check(found.map { $0["id"] as? String } == ["mm1", "pp1"] && found.map { $0["account"] as? String } == [mm, pp], "found on both, labelled: \(found)")
        check(both["note"] != nil, "two matches: asks which")
        let secondOnly = await calendar.run("calendar_find", ["day": "2026-12-10", "account": mm])
        check(((secondOnly["events"] as? [JSON]) ?? []).map { $0["id"] as? String } == ["mm1"], "a named calendar searches only that one")
        let unknown = await calendar.run("calendar_find", ["day": "2026-12-10", "account": "ada@elsewhere.net"])
        check(((unknown["error"] as? String) ?? "").contains("isn't connected"), "an account that isn't connected says so")

        let renamed = await calendar.run("calendar_change", ["id": "pp1", "title": "Gym class"])
        check((events[pp]?["pp1"]?["summary"] as? String) == "Gym class" && used.last?.account == pp, "pp1 renamed on example.com")
        check(((renamed["done"] as? String) ?? "").contains("example.com calendar"), "read-back names the calendar: \(renamed["done"] ?? renamed["error"] ?? "")")
        let last = await calendar.run("calendar_find", ["last": true])
        check(((last["events"] as? [JSON])?.first?["account"] as? String) == pp, "\"change it\" remembers the account")
        let move: JSON = ["id": "mm1", "account": mm, "start": "2026-12-10T09:00"]
        _ = await calendar.run("calendar_change", move)
        say()
        _ = await calendar.run("calendar_change", move)
        check((((events[mm]?["mm1"]?["start"] as? JSON)?["dateTime"] as? String) ?? "").hasPrefix("2026-12-10T09:00") && used.last?.account == mm, "mm1 moved on example.org after a yes")

        let booking: JSON = ["title": "Board prep", "start": "2026-12-11T10:00", "account": mm]
        let ask = await calendar.book(booking)
        check(((ask["ask"] as? String) ?? "").contains("on your example.org calendar"), "booking read-back names example.org: \(ask["ask"] ?? ask["error"] ?? "")")
        say()
        let saved = await calendar.book(booking)
        check(saved["done"] != nil && events[mm]?["new"] != nil && events[pp]?["new"] == nil, "saved on example.org only")

        keys[GoogleAccounts.scopesKey(pp)] = (GoogleAccounts.Service.calendar.scopes + GoogleAccounts.Service.mail.scopes).joined(separator: " ")
        let mail = await calendar.run("calendar_connect", ["account": pp, "gmail": true])
        check(mail["done"] != nil && google.accounts(for: .mail) == [mm, pp], "calendar_connect with gmail turns Gmail on from the existing grant: \(mail["done"] ?? mail["error"] ?? "")")
        _ = await google.set(.calendar, on: false, for: mm)
        check(calendar.accounts == [pp] && google.accounts(for: .mail) == [mm, pp] && revoked.isEmpty, "Calendar off on example.org keeps its Gmail and sign-in")
        _ = await google.set(.mail, on: false, for: mm)
        check(google.accounts == [pp] && google.known == [mm, pp] && revoked == ["r-mm"], "both off revokes the sign-in and keeps the account listed")
        let after = await calendar.run("calendar_find", ["day": "2026-12-10"])
        check(((after["events"] as? [JSON]) ?? []).map { $0["account"] as? String } == [pp], "search now covers example.com only")

        func jwt(_ claims: JSON) -> String { "x." + encodeJSON(claims).base64EncodedString().replacingOccurrences(of: "=", with: "") + ".y" }
        let sam = try? google.save(["access_token": "a", "refresh_token": "r-sam", "id_token": jwt(["email": "Sam@Example.net"]),
                                    "scope": "openid email " + GoogleAccounts.Service.calendar.scopes.joined(separator: " ")], wanted: [.calendar, .mail])
        check(sam?.email == "sam@example.net" && google.services("sam@example.net") == [.calendar], "a Gmail box left unticked on Google's page stays off: \(google.services("sam@example.net"))")
        check(google.known == [mm, pp, "sam@example.net"], "the new account is listed: \(google.known)")
        return ok
    }
}
