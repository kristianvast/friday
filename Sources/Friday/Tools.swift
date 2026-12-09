import Foundation

enum Tools {
    static func declarations(live: Bool) -> [JSON] {
        let agentTools: [JSON]
        if !Addon.agents.added { agentTools = [] }
        else { agentTools = live ? agentSessions : agentSessionsChat }
        let handoff = FridayAgents.omoInstalled ? [listProjects, handOff, listThreads, openThread] + (live ? handoffVoice : []) : []
        let mail = GoogleAccounts.shared.accounts(for: .mail).isEmpty ? [] : gmail
        let list = shared + seeing + keyboard + mouse + [guide] + handoff + [reportIssue] + reminders + [calendarEvent, calendarDay] + googleCalendar + mail + github + agentTools + Connections.shared.declarations() + Plugins.shared.declarations(live: live)
        guard live else { return list + chatOnly }
        let deferred = Plugins.shared.narrated.union(["draw"])
        return (list + liveOnly).map { $0.merging(["behavior": deferred.contains(($0["name"] as? String) ?? "") ? "NON_BLOCKING" : "BLOCKING"]) { $1 } }
    }

    static let showsScreen: Set<String> = ["look_at_screen", "show_screen", "calendar_event", "calendar_day", "open_app", "open_url", "switch_tab", "move_mouse", "click", "drag", "scroll", "type_text", "press_keys"]

    static func describe(_ name: String, _ arguments: JSON) -> String {
        let text = { (key: String) in String(((arguments[key] as? String) ?? "").prefix(40)) }
        switch name {
        case "open_app": return "Opening \(text("name"))"
        case "open_url": return "Opening \(text("url"))"
        case "calendar_event": return "Booking an event"
        case "calendar_day": return "Opening a calendar day"
        case "calendar_find": return "Checking your calendar"
        case "calendar_change": return "Changing an event"
        case "calendar_delete": return "Deleting an event"
        case "calendar_connect": return "Connecting Google Calendar"
        case "mail_find": return "Searching your mail"
        case "mail_read": return "Reading an email"
        case "mail_draft": return "Writing a draft"
        case "github_inbox": return "Checking GitHub notifications"
        case "github_my_work": return "Checking your GitHub work"
        case "github_search": return "Searching GitHub"
        case "github_read": return "Reading \(text("ref"))"
        case "github_comment": return "Commenting on GitHub"
        case "github_connect": return "Connecting GitHub"
        case "move_mouse": return "Moving the pointer"
        case "click": return "Clicking"
        case "drag": return "Dragging"
        case "scroll": return "Scrolling"
        case "type_text": return "Typing"
        case "press_keys": return "Pressing \(text("keys"))"
        case "list_open": return "Checking what is open"
        case "list_tabs": return "Checking your tabs"
        case "switch_tab": return "Switching tab"
        case "show_screen": return "Looking at another screen"
        case "look_at_screen": return "Looking at the screen"
        case "ignore_audio": return "Ignoring background sound"
        case "run_shell": return "Running a command"
        case "draw": return "Drawing on your screen"
        case "web_search": return "Searching the web"
        case "list_files": return "Looking through \(text("path"))"
        case "read_file": return "Reading \((text("path") as NSString).lastPathComponent)"
        case "search_files": return "Searching for \(text("query"))"
        case "read_field": return "Reading the field"
        case "write_text": return "Writing"
        case "replay_lesson": return "Replaying a lesson"
        case "remember": return "Saving to memory"
        case "recall": return "Checking memory"
        case "read_snapshots": return "Reading saved screen text"
        case "pause_capture": return "Updating capture"
        case Guide.name: return "Checking Friday's guide"
        case "set_reminder": return "Setting a reminder"
        case "list_reminders", "nudge_history": return "Checking reminders"
        case "cancel_reminder": return "Cancelling a reminder"
        case "set_briefs": return "Updating your briefs"
        case "ask_question": return "Asking you a question"
        case "agent_list_sessions": return "Checking open coding agents"
        case "agent_read_context": return "Reading agent context"
        case "agent_send_prompt": return "Prompting your agent"
        case "agent_stop": return "Stopping your agent"
        case "agent_answer_question": return "Answering your agent"
        case "hand_off_task": return "Handing it off"
        case "list_projects": return "Checking your projects"
        case "list_agent_threads": return "Checking your agent threads"
        case "open_agent_thread": return "Opening the thread"
        case "friday_agents_tasks": return "Checking your handed-off jobs"
        case "friday_agents_reply": return "Sending follow-up to agent"
        case "friday_agents_answer": return "Answering your agent"
        case IssueReporter.name: return "Opening a GitHub issue"
        default: return name
        }
    }

    static func run(_ name: String, _ arguments: JSON) async -> JSON {
        finished(await dispatch(name, arguments))
    }

    static let resultLimit = 20_000

    static func finished(_ raw: JSON) -> JSON {
        var result = raw
        result["status"] = raw["error"] == nil ? "ok" : "error"
        if let message = raw["error"] ?? raw["note"] { result["message"] = message }
        for key in ["ok", "error", "note"] { result[key] = nil }
        let data = encodeJSON(result)
        guard data.count > resultLimit, let text = String(data: data, encoding: .utf8) else { return result }
        return ["status": "ok", "result_start": String(text.prefix(resultLimit)),
                "message": "Cut to the first \(resultLimit) of \(text.count) characters. Ask the tool for something narrower if you need more."]
    }

    private static func dispatch(_ name: String, _ arguments: JSON) async -> JSON {
        let text = { (key: String) in (arguments[key] as? String) ?? "" }
        let number = { (key: String) in (arguments[key] as? NSNumber)?.doubleValue ?? 0 }
        let computer = Computer.shared
        if let result = await Proactive.runTool(name, arguments) { return result }
        if let result = await GoogleCalendar.runTool(name, arguments) { return result }
        if let result = await Gmail.runTool(name, arguments) { return result }
        if let result = await GitHub.runTool(name, arguments) { return result }
        if let result = await AgentBridge.runTool(name, arguments) { return result }
        if let result = await Connections.shared.run(name, arguments) { return result }
        if let result = await Plugins.shared.run(name, arguments) { return result }
        switch name {
        case "web_search":
            do { return try await Provider.webSearch(text("query"), snapshot: await MainActor.run { Provider.shared.snapshot() }) }
            catch { return ["error": (error as? FridayError)?.message ?? error.localizedDescription] }
        case "list_files": return await offMain { Files.list(text("path")) }
        case "read_file": return await offMain { Files.read(text("path"), from: Int(number("from_line"))) }
        case "search_files": return await offMain { Files.search(text("path"), for: text("query")) }
        case "read_field": return await Writer.shared.readField()
        case "write_text": return await Writer.shared.write(text("text"), whole: arguments["replace_all"] as? Bool ?? false)
        case "open_app": return await input { computer.openApp(text("name")) }
        case "open_url": return await input { computer.openURL(text("url")) }
        case "calendar_event": return await GoogleCalendar.shared.book(arguments)
        case "calendar_day": return await CalendarEvent.openDay(arguments)
        case "move_mouse": return await input { computer.move(x: number("x"), y: number("y")) }
        case "click": return await input { computer.click(x: number("x"), y: number("y"), right: arguments["right"] as? Bool ?? false, double: arguments["double"] as? Bool ?? false) }
        case "drag": return await input { computer.drag(fromX: number("from_x"), fromY: number("from_y"), toX: number("to_x"), toY: number("to_y")) }
        case "scroll": return await input { computer.scroll(x: number("x"), y: number("y"), pages: number("pages"), to: text("to"), horizontal: arguments["horizontal"] as? Bool ?? false) }
        case "type_text": return await input { computer.typeText(text("text")) }
        case "press_keys": return await input { computer.pressKeys(text("keys")) }
        case "list_open": return await offMain { computer.listOpen() }
        case "list_tabs": return await offMain { computer.listTabs() }
        case "switch_tab": return await input { computer.switchTab(text("id")) }
        case "show_screen": return Screen.show(Int(number("screen")))
        case "run_shell": return await offMain { computer.shell(text("command")) }
        case "draw": return await Lessons.shared.draw(request: text("request"), speak: false)
        case "hand_off_task": return await Subagents.shared.handOff(goal: text("goal"), folder: text("folder"), agent: text("agent"), casual: text("kind") == "casual", newProject: text("new_project"), screenshot: arguments["screenshot"] as? Bool ?? false, paths: (arguments["files"] as? [Any])?.compactMap { $0 as? String } ?? [], finderSelection: arguments["finder_selection"] as? Bool ?? false, draft: arguments["draft"] as? Bool ?? false)
        case "list_projects":
            switch await Subagents.shared.projects() {
            case .failure(let error):
                return ["error": "The project list could not be read: \(error.message) Tell the user the lookup failed; list_files on ~/projects still shows their folders."]
            case .success(let projects) where projects.isEmpty:
                return ["projects": [JSON](), "message": "Friday Chat has no projects yet."]
            case .success(let projects):
                return ["projects": projects.map { ["name": $0.title, "folder": $0.path] }]
            }
        case "list_agent_threads": return await Subagents.shared.agentThreads(kind: text("kind"))
        case "open_agent_thread": return await Subagents.shared.openAgentThread(text("id"))
        case "friday_agents_tasks":
            let id = text("id")
            return await Subagents.shared.serve(id.isEmpty ? ["op": "tasks"] : ["op": "read", "id": id, "limit": 8])
        case "friday_agents_reply":
            return await Subagents.shared.serve(["op": "reply", "id": text("id"), "text": text("text")])
        case "friday_agents_answer":
            return await Subagents.shared.serve(["op": "answer", "id": text("id"), "answers": arguments["answers"] as? [JSON] ?? []])
        case "replay_lesson": return await Lessons.shared.replay(text("name"))
        case "remember":
            if !text("url").isEmpty { return await Saved.save(text("url"), note: text("text")) }
            let kind = text("kind")
            let title = text("title")
            let value = { (key: String) in text(key).isEmpty ? nil : text(key) }
            let origin = Memory.Origin(source: value("source"), collection: value("collection"))
            let added = Memory.shared.add(kind: kind.isEmpty ? (origin == Memory.Origin() ? "fact" : "saved") : kind, text: text("text"),
                                          title: title.isEmpty ? nil : title, origin: origin == Memory.Origin() ? nil : origin)
            return ["ok": true, "stored": added]
        case "recall":
            let scope = text("scope")
            let days = Int(number("days"))
            return Memory.shared.recall(query: text("query"), scope: scope.isEmpty ? "all" : scope, days: days > 0 ? days : 30)
        case "read_snapshots":
            return Chronicle.readSnapshots(ids: text("ids"))
        case "pause_capture":
            let minutes = arguments["minutes"] as? Int
            if arguments["minutes"] != nil, (minutes ?? -1) < 0 { return ["error": "Use nonnegative whole minutes."] }
            Capture.shared.pause(minutes: minutes)
            return ["paused": Capture.shared.paused]
        case Guide.name: return Guide.run(arguments)
        case IssueReporter.name: return await IssueReporter.shared.report(title: text("title"), description: text("description"), labels: text("labels"))
        default:
            return ["error": "Unknown tool \(name)"]
        }
    }

    private static func offMain<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }

    private static func input(_ work: @escaping () -> JSON) async -> JSON {
        var result = await offMain(work)
        await Screen.settle()
        if result["error"] == nil { result["front"] = await offMain { Computer.shared.front() } }
        return result
    }
}
