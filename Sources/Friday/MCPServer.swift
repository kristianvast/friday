import CoreFoundation
import Darwin
import Foundation

enum MCPCommandLine {
    static func runIfRequested() {
        let arguments = CommandLine.arguments
        if arguments.dropFirst().first == "--mcp" {
            Task { @MainActor in exit(await MCPServer.run()) }
            dispatchMain()
        }
        if let flag = arguments.firstIndex(of: "--selftest"),
           arguments.dropFirst(flag + 1).first == "mcp" {
            Task { @MainActor in exit(await Selftest.run(Array(arguments.dropFirst(flag + 1)))) }
            dispatchMain()
        }
    }
}

enum MCPWire {
    static let current = "2026-07-28"
    static let legacy = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05", "2024-10-07"]
    static let prefix = "io.modelcontextprotocol/"
    static let identity = ["name": "friday", "version": "1.0.0"]

    static func frame(_ object: JSON) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) + Data([10])
    }
}

@MainActor
final class MCPServer {
    private var initialized = false

    private init() {}

    static func run() async -> Int32 {
        let fd = dup(STDOUT_FILENO)
        guard fd >= 0 else { return 1 }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) != -1,
              dup2(STDERR_FILENO, STDOUT_FILENO) != -1 else { return 1 }
        signal(SIGPIPE, SIG_IGN)
        let server = MCPServer()
        while let line = await nextLine() {
            do {
                if let reply = server.handle(line) {
                    try output.write(contentsOf: MCPWire.frame(reply))
                }
            } catch {
                Log.write("mcp: stdout closed: \(error.localizedDescription)")
                return 1
            }
        }
        return 0
    }

    private nonisolated static func nextLine() async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: readLine()) }
        }
    }

    private func handle(_ line: String) -> JSON? {
        func failure(_ id: Any, _ code: Int, _ message: String) -> JSON {
            ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
        }
        let null = NSNull()
        guard let raw = try? JSONSerialization.jsonObject(with: Data(line.utf8), options: [.fragmentsAllowed]) else {
            return failure(null, -32700, "Parse error")
        }
        guard let request = raw as? JSON,
              request["jsonrpc"] as? String == "2.0",
              let method = request["method"] as? String else {
            return failure(null, -32600, "Invalid request")
        }
        guard let id = request["id"] else { return nil }
        let number = id as? NSNumber
        guard id is String || (number.map { CFGetTypeID($0) != CFBooleanGetTypeID() } ?? false) else {
            return failure(null, -32600, "Invalid request ID")
        }
        guard let params = (request["params"] ?? JSON()) as? JSON else {
            return failure(id, -32602, "Expected an object for params")
        }
        let version = (params["_meta"] as? JSON)?[MCPWire.prefix + "protocolVersion"]
        let modern = version != nil || method == "server/discover"
        func success(_ result: JSON) -> JSON {
            var result = result
            if modern {
                result["_meta"] = [MCPWire.prefix + "serverInfo": MCPWire.identity]
                result["resultType"] = "complete"
            }
            return ["jsonrpc": "2.0", "id": id, "result": result]
        }
        let capabilities: JSON = ["tools": JSON()]
        if let version, version as? String != MCPWire.current {
            return ["jsonrpc": "2.0", "id": id, "error": [
                "code": -32022, "message": "Unsupported protocol version",
                "data": ["requested": version, "supported": [MCPWire.current]],
            ] as JSON]
        }
        switch method {
        case "server/discover":
            return success(["supportedVersions": [MCPWire.current], "capabilities": capabilities])
        case "initialize" where !modern:
            guard let offered = params["protocolVersion"] as? String else {
                return failure(id, -32602, "Expected a string protocolVersion")
            }
            initialized = true
            return success(["protocolVersion": MCPWire.legacy.contains(offered) ? offered : MCPWire.legacy[0],
                            "capabilities": capabilities, "serverInfo": MCPWire.identity])
        case "ping" where !modern:
            return success([:])
        case "tools/list", "tools/call":
            guard version != nil || initialized else {
                return failure(id, -32600, "Initialize first or supply the current protocol version in _meta")
            }
            if method == "tools/list" {
                guard params["cursor"] == nil else { return failure(id, -32602, "Invalid cursor") }
                return success(["tools": Self.tools.map(\.schema)])
            }
            guard let name = params["name"] as? String,
                  let tool = Self.tools.first(where: { $0.name == name }) else {
                return failure(id, -32602, "Missing or unknown tool name")
            }
            guard let args = (params["arguments"] ?? JSON()) as? JSON,
                  args.allSatisfy({ key, value in tool.fields[key] != nil && value is String }),
                  tool.required.allSatisfy({ key in
                      (args[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                  }) else {
                return failure(id, -32602, "Invalid arguments for \(name)")
            }
            do {
                let result = try call(name, args)
                let text = String(decoding: encodeJSON(result), as: UTF8.self)
                var payload: JSON = ["content": [["type": "text", "text": text]]]
                if modern { payload["structuredContent"] = result }
                return success(payload)
            } catch {
                return success(["content": [["type": "text", "text": error.localizedDescription]], "isError": true])
            }
        default:
            return failure(id, -32601, "Method not found")
        }
    }

    private func call(_ name: String, _ args: JSON) throws -> JSON {
        let result: JSON
        switch name {
        case "friday_core_memory":
            return ["core": Memory.shared.core]
        case "friday_recall":
            let query = (args["query"] as? String) ?? ""
            let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let scope = (args["scope"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let days = (args["days"] as? String).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 30
            let effectiveScope: String
            if !scope.isEmpty {
                effectiveScope = scope
            } else if trimmedQuery.isEmpty || trimmedQuery == "*" {
                effectiveScope = "memory"
            } else {
                effectiveScope = "all"
            }
            result = Memory.shared.recall(query: query, scope: effectiveScope, days: days)
        case "friday_remember":
            let kind = (args["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let value = { (key: String) in (args[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
            let origin = Memory.Origin(source: value("source"), collection: value("collection"), project: value("project"))
            let saved = origin.source != nil || origin.collection != nil
            return ["stored": Memory.shared.add(kind: kind.isEmpty ? (saved ? "saved" : "fact") : kind, text: args["text"] as? String ?? "",
                                                title: title.isEmpty ? nil : title, origin: origin == Memory.Origin() ? nil : origin)]
        case "friday_snapshots":
            result = Chronicle.readSnapshots(ids: args["ids"] as? String ?? "")
        case "friday_chronicle":
            result = Chronicle.activitySummary(period: args["period"] as? String ?? "")
        default:
            throw FridayError("Unknown tool \(name)")
        }
        if let error = result["error"] as? String { throw FridayError(error) }
        return result
    }

    private struct Tool {
        let name: String
        let description: String
        var fields: [String: String] = [:]
        var required: [String] = []

        var schema: JSON {
            ["name": name, "description": description,
             "inputSchema": ["type": "object", "properties": fields.mapValues { ["type": "string", "description": $0] },
                             "required": required, "additionalProperties": false] as JSON]
        }
    }

    private static let tools = [
        Tool(name: "friday_core_memory", description: "Read Friday's short standing core notes about the user (memory/core.md)."),
        Tool(name: "friday_recall", description: "Search Friday's Markdown memory (facts, preferences, procedures, people), daily summaries, and screen activity. Pass scope 'all' (default), 'memory', 'activity', 'recent' (minutes in query, default 30), or 'summary'. Open snapshot ids with friday_snapshots before quoting.",
             fields: ["query": "Terms to look up, empty or '*' for recent notes, or minutes for scope=recent",
                      "scope": "all, memory, activity, recent, or summary",
                      "days": "Days back for activity search, default 30"]),
        Tool(name: "friday_remember", description: "Save a durable note to Friday's Markdown memory, or kind 'core' to add a standing core note.",
             fields: ["text": "One self-contained note", "kind": "fact, preference, procedure, person, lesson, saved, or core; defaults to fact", "title": "Optional short title",
                       "source": "Optional link or origin of a saved item", "collection": "Optional short plural label for a saved item, e.g. Recipes",
                       "project": "Absolute path of the project folder when the note is about that project only"], required: ["text"]),
        Tool(name: "friday_snapshots", description: "Read the full captured text of activity snapshots by comma-separated id.",
             fields: ["ids": "Comma-separated snapshot ids from friday_recall"], required: ["ids"]),
        Tool(name: "friday_chronicle", description: "Read Friday's daily summaries of what the user did in a period.",
             fields: ["period": "today, yesterday, this week, last week, this month, last month, or YYYY-MM-DD"], required: ["period"]),
    ]
}
