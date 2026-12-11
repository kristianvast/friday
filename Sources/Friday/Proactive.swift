import Foundation
import FridayChat

@MainActor
final class Proactive {
    static let shared = Proactive(file: Config.home.appendingPathComponent("proactive.json"))
    typealias Generate = (_ instruction: String, _ prompt: String) async throws -> JSON

    struct Reminder: Codable, Identifiable {
        let id: String
        let text: String
        var at: Date
        let `repeat`: String
        let everyMinutes: Int?
        let prompt: Bool
    }

    private struct Settings: Codable {
        var nudges = true
        var morningBrief = false
        var morningTime = "08:45"
        var eveningWrap = false
        var eveningTime = "16:45"
        var headsUps: Bool?
    }

    private struct Loop: Codable {
        let id: String
        let topic: String
        let keyword: String
        var asks: Int
        var next: Date
    }

    private struct Message: Codable {
        let at: Date
        let kind: String
        let text: String
    }

    private struct Store: Codable {
        var reminders: [Reminder] = []
        var settings = Settings()
        var lastBrief: [String: String] = [:]
        var history: [Message] = []
        var loops: [Loop]?
        var seen: [String]?
        var headsUpChat: String?
        var lastScan: Date?
    }

    private static let slots = [("morning", "09:30", "12:00"), ("evening", "20:00", "23:00"), ("week", "19:00", "23:00")]
    private static let dailyHeadsUps = 2

    private let file: URL
    private var store: Store
    private var deliver: ((String) -> Void)?
    private var generate: Generate?
    private var share: ((String) async -> Void)?
    private var timer: Timer?
    private var checking = false
    private var connected: () -> Bool = { !GoogleAccounts.shared.accounts(for: .mail).isEmpty || GoogleCalendar.shared.connected }
    private var mail: (String) async -> [JSON] = { query in
        do { return try await Gmail.shared.recent(query, limit: 10) } catch {
            Log.write("proactive: mail failed: \(error.localizedDescription)")
            return []
        }
    }
    private var events: (Date, Date) async -> [JSON] = { await GoogleCalendar.shared.upcoming(from: $0, to: $1) }
    private var thread: (String) async -> [FridayChat.ChatMessage] = { await Chat.shared.engine.latest($0)?.messages ?? [] }

    init(file: URL) {
        self.file = file
        store = (try? JSONDecoder().decode(Store.self, from: Data(contentsOf: file))) ?? Store()
    }

    var reminders: [Reminder] { store.reminders.sorted { $0.at < $1.at } }

    var nudges: Bool {
        get { store.settings.nudges }
        set { updateSettings { $0.nudges = newValue } }
    }
    var morningBrief: Bool {
        get { store.settings.morningBrief }
        set { updateSettings { $0.morningBrief = newValue } }
    }
    var morningTime: String {
        get { store.settings.morningTime }
        set { if Self.validTime(newValue) { updateSettings { $0.morningTime = newValue } } }
    }
    var eveningWrap: Bool {
        get { store.settings.eveningWrap }
        set { updateSettings { $0.eveningWrap = newValue } }
    }
    var eveningTime: String {
        get { store.settings.eveningTime }
        set { if Self.validTime(newValue) { updateSettings { $0.eveningTime = newValue } } }
    }
    var headsUps: Bool {
        get { store.settings.headsUps ?? true }
        set { updateSettings { $0.headsUps = newValue } }
    }

    private func updateSettings(_ update: (inout Settings) -> Void) {
        var next = store
        update(&next.settings)
        save(next)
    }

    @discardableResult
    func cancel(_ id: String) -> Bool {
        var next = store
        guard let index = next.reminders.firstIndex(where: { $0.id == id }) else { return false }
        next.reminders.remove(at: index)
        return save(next)
    }

    func start(deliver: @escaping (String) -> Void, generate: @escaping Generate = { instruction, prompt in
        try await Vertex.structured(model: Config.memoryModel, instruction: instruction, prompt: prompt)
    }) {
        self.deliver = deliver
        self.generate = generate
        share = { [weak self] in await self?.shareToChat($0) }
        timer?.invalidate()
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { await self?.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func check(now: Date = Date()) async {
        guard deliver != nil, !checking else { return }
        checking = true
        defer { checking = false }
        let dayFormatter = Self.formatter("yyyy-MM-dd")
        let day = dayFormatter.string(from: now)
        for reminder in reminders where reminder.at <= now {
            guard store.reminders.contains(where: { $0.id == reminder.id }) else { continue }
            let kind = reminder.prompt ? "prompt" : "reminder"
            var text = "Reminder: \(reminder.text)"
            if reminder.prompt {
                let summary = Self.activity(day)
                guard let message = await generated(
                    Prompts.scheduledRequest,
                    "Request: \(reminder.text)\nToday's activity (JSON): \(summary)"
                ) else { continue }
                text = message
            }
            var next = store
            guard let index = next.reminders.firstIndex(where: { $0.id == reminder.id }) else { continue }
            if let date = Self.nextDate(for: reminder, after: now) {
                next.reminders[index].at = date
            } else {
                next.reminders.remove(at: index)
            }
            record(text, kind: kind, at: now, next: next)
        }

        let time = Self.formatter("HH:mm").string(from: now)
        for kind in ["morning", "evening"] {
            let morning = kind == "morning"
            func due() -> Bool {
                store.lastBrief[kind] != day && (morning
                    ? morningBrief && time >= morningTime && time < "12:00"
                    : eveningWrap && time >= eveningTime)
            }
            guard due() else { continue }
            let period = morning
                ? dayFormatter.string(from: Calendar.current.startOfDay(for: now).addingTimeInterval(-1))
                : day
            let summary = Self.activity(period)
            var context = "Activity for \(period) (JSON): \(summary)"
            if connected() {
                let start = Calendar.current.startOfDay(for: now)
                let calendar = await events(morning ? start : now, start.addingTimeInterval(morning ? 86_400 : 2 * 86_400))
                let unread = await mail("is:unread in:inbox newer_than:1d -category:promotions -category:social")
                context += "\nCalendar (JSON): \(Self.text(calendar))\nUnread mail (JSON): \(Self.text(unread))"
            }
            if morning, let item = Memory.shared.resurface(near: summary) {
                let from = [item.origin?.collection, item.origin?.source].compactMap { $0 }.joined(separator: ", ")
                context += "\nSaved item: \(item.title): \(item.text)\(from.isEmpty ? "" : " (\(from))")"
            }
            guard let message = await generated(Prompts.brief(morning: morning), context), due() else { continue }
            let words = message.split(whereSeparator: \.isWhitespace)
            let text = words.count <= 90 ? message : words.prefix(90).joined(separator: " ")
            var next = store
            next.lastBrief[kind] = day
            record(text, kind: kind, at: now, next: next)
        }
        await scan(now: now, day: day, time: time)
    }

    private func scan(now: Date, day: String, time: String) async {
        guard headsUps, connected() else { return }
        let calendar = Calendar.current
        let today = calendar.component(.weekday, from: now) == 1 ? ["morning", "week"] : ["morning", "evening"]
        let slot = Self.slots.first { name, from, to in
            today.contains(name) && time >= from && time < to && store.lastBrief["heads-" + name] != day
        }?.0
        let urgent = slot == nil && time >= "08:00" && time < "21:30"
            && now.timeIntervalSince(store.lastScan ?? .distantPast) >= 1800
        guard slot != nil || urgent else { return }
        var next = store
        next.lastScan = now
        if let slot { next.lastBrief["heads-" + slot] = day }
        let sent = store.history.filter { $0.kind == "heads-up" && calendar.isDate($0.at, inSameDayAs: now) }.count
        guard sent < Self.dailyHeadsUps || slot == "week" else { save(next); return }

        let seen = Set(store.seen ?? [])
        let fresh = await mail("in:inbox newer_than:2d -category:promotions -category:social").filter { !seen.contains(Self.key($0)) }
        guard slot != nil || !fresh.isEmpty else { save(next); return }
        let due = (store.loops ?? []).filter { $0.next <= now }
        let release = due.filter { $0.asks >= 3 }
        let follow = due.filter { $0.asks < 3 }
        let calendarEvents = await events(now, now.addingTimeInterval(slot == "week" ? 7 * 86_400 : 2 * 86_400))
        var chat: [FridayChat.ChatMessage] = []
        if let id = store.headsUpChat { chat = await thread(id) }
        let stamp = Self.formatter("EEEE yyyy-MM-dd HH:mm")
        let context: JSON = [
            "check": slot ?? "urgent",
            "now": stamp.string(from: now),
            "core_memory": Memory.shared.core,
            "new_mail": fresh,
            "calendar": calendarEvents,
            "open_loops": follow.map { ["id": $0.id, "topic": $0.topic, "asked": $0.asks] },
            "let_go": release.map { ["topic": $0.topic, "keyword": $0.keyword] },
            "chat": chat.suffix(8).map { ["from": $0.role == .user ? "user" : "friday", "at": stamp.string(from: Date(timeIntervalSince1970: $0.at)),
                                          "text": String($0.text.prefix(600))] },
        ]
        guard let generate else { return }
        let result: JSON
        do {
            result = try await generate(Prompts.headsUp, Self.text(context))
        } catch {
            Log.write("proactive: heads-up check failed")
            save(next)
            return
        }
        let message = (result["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = Set(result["resolved"] as? [String] ?? [])
        let dueIDs = Set(due.map(\.id))
        var loops = (store.loops ?? []).filter { loop in
            !resolved.contains(loop.id) && !(message.isEmpty == false && release.contains { $0.id == loop.id })
        }
        for index in loops.indices where dueIDs.contains(loops[index].id) && loops[index].asks < 3 {
            loops[index].asks += 1
            loops[index].next = now.addingTimeInterval(Double(loops[index].asks + 1) * 86_400)
        }
        for row in result["loops"] as? [JSON] ?? [] {
            guard let topic = (row["topic"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !topic.isEmpty,
                  let keyword = (row["keyword"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !keyword.isEmpty else { continue }
            loops.append(Loop(id: String(UUID().uuidString.prefix(8)).lowercased(), topic: topic, keyword: keyword, asks: 0,
                              next: now.addingTimeInterval(2 * 86_400)))
        }
        next.loops = Array(loops.suffix(12))
        next.seen = Array(((store.seen ?? []) + fresh.map(Self.key)).suffix(400))
        if message.isEmpty { save(next) } else { record(message, kind: "heads-up", at: now, next: next) }
    }

    private func shareToChat(_ text: String) async {
        let id = await Chat.shared.engine.post(text, to: store.headsUpChat, title: "Heads-ups")
        if store.headsUpChat != id {
            var next = store
            next.headsUpChat = id
            save(next)
        }
        await Chat.shared.land(text, in: id)
        guard let account = MacAccount.current else { return }
        do {
            try await ContextClient(account: account).sendPush(title: "Friday", body: text, eventID: id,
                                                               kind: "friday_headsup", agent: nil, sessionID: nil)
        } catch {
            Log.write("proactive: push failed: \(error.localizedDescription)")
        }
    }

    private static func key(_ thread: JSON) -> String {
        "\(thread["id"] as? String ?? ""):\(thread["messages"] as? Int ?? 0)"
    }

    private static func text(_ value: Any) -> String {
        String(decoding: encodeJSON(value), as: UTF8.self)
    }

    private static func nextDate(for reminder: Reminder, after now: Date) -> Date? {
        if let minutes = reminder.everyMinutes, minutes > 0 {
            let seconds = Double(minutes) * 60
            let elapsed = now.timeIntervalSince(reminder.at)
            return reminder.at.addingTimeInterval((floor(elapsed / seconds) + 1) * seconds)
        }
        guard reminder.repeat == "daily" || reminder.repeat == "weekly" else { return nil }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: reminder.at),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        let step = reminder.repeat == "daily" ? 1 : 7
        let offset = max(step, days / step * step)
        if let candidate = calendar.date(byAdding: .day, value: offset, to: reminder.at), candidate > now {
            return candidate
        }
        return calendar.date(byAdding: .day, value: offset + step, to: reminder.at)
    }

    private static func activity(_ period: String) -> String {
        String(decoding: encodeJSON(Chronicle.activitySummary(period: period)), as: UTF8.self)
    }

    private func generated(_ instruction: String, _ prompt: String) async -> String? {
        guard let generate else { return nil }
        do {
            let result = try await generate(instruction, prompt)
            if let text = result["message"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text
            }
        } catch {
            Log.write("proactive: message generation failed")
        }
        return nil
    }

    @discardableResult
    func nudge(_ text: String, now: Date = Date()) -> Bool {
        let calendar = Calendar.current
        guard nudges, store.history.lazy.filter({
            $0.kind == "nudge" && calendar.isDate($0.at, inSameDayAs: now)
        }).prefix(4).count < 4 else { return false }
        return record(text, kind: "nudge", at: now, next: store)
    }

    @discardableResult
    private func record(_ text: String, kind: String, at: Date, next: Store) -> Bool {
        guard let deliver else { return false }
        var next = next
        next.history.append(Message(at: at, kind: kind, text: text))
        next.history = Array(next.history.suffix(100))
        guard save(next) else { return false }
        deliver(text)
        if let share { Task { await share(text) } }
        return true
    }

    @discardableResult
    private func save(_ next: Store) -> Bool {
        do {
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
            store = next
            return true
        } catch {
            Log.write("proactive: save failed: \(error.localizedDescription)")
            return false
        }
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = format
        return formatter
    }

    private static func validTime(_ text: String) -> Bool {
        text.range(of: #"^(?:[01][0-9]|2[0-3]):[0-5][0-9]\z"#, options: .regularExpression) != nil
    }

    private static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    nonisolated static func runTool(_ name: String, _ arguments: JSON) async -> JSON? {
        guard Tools.reminders.contains(where: { $0["name"] as? String == name }) else { return nil }
        return await MainActor.run { shared.runTool(name, arguments, now: Date()) }
    }

    private func runTool(_ name: String, _ arguments: JSON, now: Date) -> JSON? {
        let local = Self.formatter("yyyy-MM-dd HH:mm")
        let saveError = ["error": "Could not save proactive settings."]
        switch name {
        case "set_reminder":
            guard let text = (arguments["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return ["error": "Provide reminder text."] }
            let at: Date
            switch (arguments["when"], arguments["in_minutes"]) {
            case let (raw?, nil):
                guard let when = raw as? String, let date = local.date(from: when), local.string(from: date) == when
                else { return ["error": "Use a valid local time in YYYY-MM-DD HH:mm format."] }
                guard date > now else { return ["error": "The reminder time must be in the future."] }
                at = date
            case let (nil, raw?):
                guard Self.boolean(raw) == nil, let minutes = raw as? Int, minutes > 0
                else { return ["error": "Use positive whole minutes for in_minutes."] }
                at = now.addingTimeInterval(Double(minutes) * 60)
            default: return ["error": "Provide either when or in_minutes, not both."]
            }
            let repetition = arguments["repeat"] as? String ?? "none"
            let every = arguments["every_minutes"] as? Int
            let prompt = Self.boolean(arguments["prompt"])
            guard arguments["repeat"] == nil || arguments["repeat"] is String,
                  ["none", "daily", "weekly"].contains(repetition)
            else { return ["error": "Use none, daily, or weekly for repeat."] }
            if arguments["every_minutes"] != nil,
               Self.boolean(arguments["every_minutes"]) != nil || (every ?? 0) <= 0 || repetition != "none" {
                return ["error": "Use positive whole minutes for every_minutes without daily or weekly repeat."]
            }
            if arguments["prompt"] != nil, prompt == nil { return ["error": "Use true or false for prompt."] }
            let reminder = Reminder(id: UUID().uuidString, text: text, at: at, repeat: repetition,
                                    everyMinutes: every, prompt: prompt ?? false)
            var next = store
            next.reminders.append(reminder)
            return save(next) ? ["id": reminder.id, "when": local.string(from: at)] : saveError
        case "list_reminders":
            return ["reminders": reminders.map { reminder -> JSON in
                var row: JSON = ["id": reminder.id, "text": reminder.text, "when": local.string(from: reminder.at),
                                 "repeat": reminder.repeat, "prompt": reminder.prompt]
                if let minutes = reminder.everyMinutes { row["every_minutes"] = minutes }
                return row
            }]
        case "cancel_reminder":
            let matches: [Reminder]
            switch (arguments["id"] as? String, arguments["text"] as? String) {
            case let (id?, nil): matches = store.reminders.filter { $0.id == id }
            case let (nil, text?): matches = store.reminders.filter { $0.text == text }
            default: return ["error": "Provide either a reminder id or its exact text."]
            }
            guard let match = matches.first else { return ["error": "No matching reminder."] }
            guard matches.count == 1 else { return ["error": "Multiple reminders match; cancel by id."] }
            return cancel(match.id) ? ["id": match.id, "cancelled": true] : saveError
        case "nudge_history":
            let query = (arguments["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let timestamp = Self.formatter("yyyy-MM-dd HH:mm:ss")
            return ["history": store.history.reversed().filter {
                query.isEmpty || $0.text.localizedCaseInsensitiveContains(query)
            }.map { ["at": timestamp.string(from: $0.at), "kind": $0.kind, "text": $0.text] }]
        case "set_briefs":
            var next = store
            for key in ["morning", "evening"] {
                if let raw = arguments[key] {
                    guard let enabled = Self.boolean(raw) else { return ["error": "Use true or false for \(key)."] }
                    if key == "morning" { next.settings.morningBrief = enabled }
                    else { next.settings.eveningWrap = enabled }
                }
                if let raw = arguments["\(key)_time"] {
                    guard let time = raw as? String, Self.validTime(time) else { return ["error": "Use HH:mm for \(key)_time."] }
                    if key == "morning" { next.settings.morningTime = time }
                    else { next.settings.eveningTime = time }
                }
            }
            guard save(next) else { return saveError }
            return ["morning": morningBrief, "morning_time": morningTime, "evening": eveningWrap, "evening_time": eveningTime]
        default: return nil
        }
    }

    static func selftest() async -> Bool {
        guard let home = Env.home else {
            print("reminders: FRIDAY_HOME must be set")
            return false
        }
        let file = Config.home.appendingPathComponent("proactive-selftest-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let calendar = Calendar(identifier: .gregorian)
        func date(_ day: Int, _ hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2025, month: 1, day: day, hour: hour))!
        }

        var messages: [String] = []
        var google = false
        var mailRound = 0
        func open() -> Proactive {
            let proactive = Proactive(file: file)
            proactive.deliver = { messages.append($0) }
            proactive.connected = { google }
            proactive.mail = { _ in [["id": "t\(mailRound)", "messages": 1, "subject": "Letter in Altinn"]] }
            proactive.events = { _, _ in [] }
            proactive.thread = { _ in [] }
            proactive.generate = { instruction, prompt in
                guard instruction == Prompts.headsUp else {
                    return ["message": prompt.hasPrefix("Request: ") ? "Stub prompt answer" : "Stub brief"]
                }
                let context = decodeJSON(Data(prompt.utf8)) ?? [:]
                if context["check"] as? String == "week" { return ["message": "Your week at a glance"] }
                if (context["now"] as? String ?? "").hasPrefix("Sunday") { return ["message": "Sunday \(context["check"] ?? "")"] }
                if let gone = (context["let_go"] as? [JSON])?.first {
                    return ["message": "I'll leave \(gone["topic"] ?? "") with you. Say \(gone["keyword"] ?? "") to pick it back up."]
                }
                if (context["open_loops"] as? [JSON])?.isEmpty == false { return ["message": "Any news on the letter?"] }
                if (context["new_mail"] as? [JSON])?.isEmpty == false {
                    return ["message": "Heads-up: letter waiting", "loops": [["topic": "Altinn letter", "keyword": "altinn"]]]
                }
                return ["message": ""]
            }
            return proactive
        }
        var proactive = open()
        func schedule(_ text: String, at: Date, extra: JSON = [:]) -> Bool {
            var arguments = extra
            arguments["text"] = text
            arguments["when"] = formatter("yyyy-MM-dd HH:mm").string(from: at)
            return proactive.runTool("set_reminder", arguments, now: date(6, 8))?["id"] is String
        }
        func check(_ label: String, at: Date, expects expected: [String]) async -> Bool {
            let start = messages.count
            await proactive.check(now: at)
            let seen = Array(messages.dropFirst(start))
            print("reminders: \(label): \(seen)")
            return seen == expected
        }

        guard schedule("One time", at: date(6, 9)),
              await check("overdue one-shot", at: date(6, 10), expects: ["Reminder: One time"]),
              await check("one-shot second check", at: date(6, 10), expects: []) else { return false }
        proactive = open()
        guard await check("one-shot after reload", at: date(6, 10), expects: []),
              schedule("Daily", at: date(6, 9), extra: ["repeat": "daily"]),
              await check("daily first delivery", at: date(6, 10), expects: ["Reminder: Daily"]),
              proactive.reminders.first?.at == date(7, 9),
              await check("daily next day", at: date(7, 9), expects: ["Reminder: Daily"]),
              await check("daily second check", at: date(7, 9), expects: []),
              proactive.reminders.first?.at == date(8, 9),
              let daily = proactive.reminders.first, proactive.cancel(daily.id),
              schedule("Summarize progress", at: date(7, 9), extra: ["prompt": true]),
              await check("scheduled prompt", at: date(7, 10), expects: ["Stub prompt answer"]) else { return false }

        proactive.morningBrief = true
        guard await check("morning at 09:00", at: date(8, 9), expects: ["Stub brief"]),
              await check("morning second check", at: date(8, 9), expects: []) else { return false }
        proactive = open()
        guard await check("morning after reload", at: date(8, 9), expects: []),
              await check("fresh day at 13:00", at: date(9, 13), expects: []) else { return false }

        let nudged = (1...5).map { proactive.nudge("Nudge \($0)", now: date(9, 13)) }
        print("reminders: nudge results: \(nudged)")
        let history = proactive.runTool("nudge_history", [:], now: date(9, 13))?["history"] as? [JSON]
        let texts = history?.compactMap { $0["text"] as? String } ?? []
        print("reminders: history: \(texts)")
        let past = proactive.runTool("set_reminder", ["text": "Past", "when": "2025-01-06 07:00"], now: date(6, 8))
        let error = past?["error"] as? String
        print("reminders: past time: \(error ?? "no error")")
        guard nudged == [true, true, true, true, false]
            && texts == Array(messages.reversed()) && history?.count == 9
            && error == "The reminder time must be in the future." else { return false }

        google = true
        proactive.morningBrief = false
        let letGo = "I'll leave Altinn letter with you. Say altinn to pick it back up."
        guard await check("heads-up from new mail", at: date(13, 10), expects: ["Heads-up: letter waiting"]),
              proactive.store.loops?.count == 1,
              await check("same mail later", at: date(13, 11), expects: []),
              await check("quiet morning", at: date(14, 10), expects: []),
              await check("first follow-up", at: date(15, 10), expects: ["Any news on the letter?"]),
              await check("backoff day", at: date(16, 10), expects: []),
              await check("second follow-up", at: date(17, 10), expects: ["Any news on the letter?"]),
              await check("third follow-up", at: date(20, 10), expects: ["Any news on the letter?"]),
              await check("let go", at: date(24, 10), expects: [letGo]),
              proactive.store.loops?.isEmpty == true,
              await check("sunday morning", at: date(26, 10), expects: ["Sunday morning"]),
              await check("no sunday evening slot", at: date(26, 20).addingTimeInterval(-5400), expects: []),
              await check("week preview", at: date(26, 20), expects: ["Your week at a glance"]) else { return false }
        mailRound = 1
        guard await check("budget first", at: date(27, 10), expects: ["Heads-up: letter waiting"]) else { return false }
        mailRound = 2
        guard await check("budget second", at: date(27, 11), expects: ["Heads-up: letter waiting"]) else { return false }
        mailRound = 3
        return await check("budget spent", at: date(27, 12), expects: [])
    }
}
