import Foundation

@MainActor
enum MCPSelftest {
    static func run(_ args: [String]) async -> Int32 {
        do {
            guard Env.home != nil, Env.registerHome != nil,
                  MCPRegistration.userHome.resolvingSymlinksInPath().standardizedFileURL.path
                    != FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL.path else {
                throw FridayError("Use scratch FRIDAY_HOME and FRIDAY_REGISTER_HOME for MCP selftests")
            }
            switch args.first {
            case "register": try MCPRegistration.registerAll()
            case "unregister": try MCPRegistration.unregisterAll()
            case "cloud-coding": try codingRegistration()
            case "everything":
                guard args.count >= 2 else { throw FridayError("Usage: --selftest mcp everything <command> [args...]") }
                try await exercise(
                    Connections.Server(name: "everything", command: args[1], args: Array(args.dropFirst(2)),
                                       env: ProcessInfo.processInfo.environment.filter { $0.key.lowercased().hasPrefix("npm_config_") }),
                    tool: "mcp__everything__echo", parameters: ["message": "Friday MCP echo"], expected: "Friday MCP echo"
                )
            case nil:
                guard let binary = Bundle.main.executablePath else { throw FridayError("Friday executable path is unavailable") }
                try await exercise(
                    Connections.Server(name: "loopback", command: "/usr/bin/env", args: [binary, "--mcp"]),
                    tool: "mcp__loopback__friday_core_memory", parameters: [:],
                    expected: "Friday MCP selftest fixture", seed: true
                )
            default: throw FridayError("Unknown MCP selftest action")
            }
            print("SELFTEST PASS mcp")
            return 0
        } catch {
            print("SELFTEST FAIL mcp: \(error.localizedDescription)")
            return 1
        }
    }

    private static func codingRegistration() throws {
        let agent = MCPRegistration.userHome.appendingPathComponent(".omo/agent")
        let models = agent.appendingPathComponent("models.json"), auth = agent.appendingPathComponent("auth.json")
        try FileManager.default.createDirectory(at: agent, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: Account.file)
        let ollama: JSON = ["type": "api_key", "key": "fixture-ollama"]
        try encodeJSON(["providers": ["ollama": ["baseUrl": "http://localhost:11434/v1"],
                                     CloudCoding.provider: ["apiKey": "fixture-old-key"]]]).write(to: models)
        try encodeJSON(["ollama": ollama]).write(to: auth)
        func read(_ url: URL) throws -> JSON { decodeJSON(try Data(contentsOf: url)) ?? [:] }

        try MCPRegistration.registerAll()
        let providers = try read(models)["providers"] as? JSON ?? [:]
        let credentials = try read(auth)
        let ledger = try String(contentsOf: Config.home.appendingPathComponent("mcp-registration.json"), encoding: .utf8)
        let secret = try String(contentsOf: CloudCoding.keyFile, encoding: .utf8)
        guard (providers[CloudCoding.provider] as? JSON)?["apiKey"] == nil, providers["ollama"] != nil,
              (credentials[CloudCoding.provider] as? JSON)?["key"] as? String == secret, credentials["ollama"] != nil,
              (try FileManager.default.attributesOfItem(atPath: auth.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600,
              !ledger.contains(secret), !ledger.contains("fixture-old-key") else {
            throw FridayError("Friday Cloud registration left a key in models.json or the ledger, or lost a provider")
        }

        try MCPRegistration.unregisterAll()
        guard (try read(models)["providers"] as? JSON)?[CloudCoding.provider] == nil, (try read(models)["providers"] as? JSON)?["ollama"] != nil,
              try read(auth)[CloudCoding.provider] == nil, try read(auth)["ollama"] != nil else {
            throw FridayError("Friday Cloud unregistration left its entries or removed other providers")
        }
    }

    private static func exercise(_ server: Connections.Server, tool: String, parameters: JSON, expected: String, seed: Bool = false) async throws {
        if seed { Memory.shared.core = expected }
        let connections = Connections()
        defer { connections.shutdown() }
        try connections.add(server)
        connections.start()
        for _ in 0..<450 {
            if connections.statuses[server.name]?.phase == .ready { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard let status = connections.statuses[server.name], status.phase == .ready else {
            throw FridayError(connections.statuses[server.name]?.reason ?? "\(server.name) did not become ready")
        }
        print("ready: \(server.name), tools=\(status.toolCount)")
        print(String(decoding: encodeJSON(connections.declarations()), as: UTF8.self))
        guard await connections.run("not_ours", [:]) == nil,
              let result = await connections.run(tool, parameters),
              result["isError"] as? Bool != true,
              String(decoding: encodeJSON(result), as: UTF8.self).contains(expected) else {
            throw FridayError("Missing expected \(tool) call result")
        }
        print(String(decoding: encodeJSON(result), as: UTF8.self))
    }
}
