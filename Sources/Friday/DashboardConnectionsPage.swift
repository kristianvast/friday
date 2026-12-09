import FridayUI
import SwiftUI

struct ConnectionsPage: View {
    let preview: (servers: [Connections.Server], statuses: [String: Connections.Status])?
    @ObservedObject private var connections = Connections.shared
    @ObservedObject private var skills = Skills.shared
    @State private var showingAdd = false
    @State private var registeredApps: [(name: String, path: String)] = []
    @State private var skillCount = 0
    @State private var errorText: String?

    private var servers: [Connections.Server] { preview?.servers ?? connections.servers }
    private var statuses: [String: Connections.Status] { preview?.statuses ?? connections.statuses }

    var body: some View {
        DashboardScroll {
            if let errorText {
                DashboardSection {
                    HStack(spacing: FridayStyle.Space.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(FridayStyle.statusError)
                        Text(errorText)
                            .font(.callout)
                        Spacer()
                        Button("Dismiss") { self.errorText = nil }
                            .buttonStyle(.borderless)
                            .font(.caption)
                    }
                }
            }

            DashboardSection(collapseKey: "collapsed.connections.mcp") {
                HStack {
                    Text("MCP Servers")
                    Spacer()
                    Button {
                        showingAdd = true
                    } label: {
                        Label("Add Server", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } content: {
                if servers.isEmpty {
                    Text("No MCP servers configured. Add a stdio server or Friday will also discover servers from Claude configs.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(servers.enumerated()), id: \.element.name) { idx, server in
                        if idx > 0 { DashboardDivider() }
                        serverRow(server)
                    }
                }
            }

            DashboardSection("Skills", collapseKey: "collapsed.connections.skills") {
                ForEach(Array(FridayOnboardingCatalog.skills.enumerated()), id: \.element.id) { idx, skill in
                    if idx > 0 { DashboardDivider() }
                    skillRow(skill)
                }
            }

            DashboardSection("Friday in other apps", collapseKey: "collapsed.connections.apps") {
                GoogleRows()
                DashboardDivider()
                GitHubRow()
                DashboardDivider()
                if registeredApps.isEmpty {
                    Text("Friday is not registered in any MCP clients yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(registeredApps.enumerated()), id: \.element.name) { idx, entry in
                        if idx > 0 { DashboardDivider() }
                        HStack(spacing: FridayStyle.Space.md) {
                            StatusDot(color: FridayStyle.statusOK)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.name)
                                    .font(.body.weight(.medium))
                                Text(entry.path)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                    if skillCount > 0 {
                        DashboardDivider()
                        Text("Also installed Friday’s SKILL.md in \(skillCount) agent skill \(skillCount == 1 ? "folder" : "folders").")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                DashboardDivider()

                HStack(spacing: FridayStyle.Space.sm) {
                    Button("Re-register") {
                        runAction {
                            try MCPRegistration.registerAll()
                            loadRegistrations()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Remove") {
                        runAction {
                            try MCPRegistration.unregisterAll()
                            loadRegistrations()
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(registeredApps.isEmpty && skillCount == 0)

                    Spacer()
                }
            }
        }
        .onAppear(perform: loadRegistrations)
        .sheet(isPresented: $showingAdd) {
            AddMCPServerSheet { server in
                try Connections.shared.add(server)
                errorText = nil
            }
        }
    }

    private func skillRow(_ skill: FridayHermesSkill) -> some View {
        let state = skills.availability(skill.id)
        let note = state == .needsSetup ? (skills.setupNote(skill.id) ?? skill.subtitle) : skill.subtitle
        return HStack(spacing: FridayStyle.Space.md) {
            StatusDot(color: skillDotColor(for: state))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: FridayStyle.Space.sm) {
                    Text(skill.displayName)
                        .font(.body.weight(.medium))
                    Text(skillStatusLabel(state))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { skills.isEnabled(skill.id) },
                set: { skills.setEnabled(skill.id, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(state == .unavailable)
        }
        .padding(.vertical, 1)
    }

    private func skillDotColor(for availability: Skills.Availability) -> Color {
        switch availability {
        case .ready: return FridayStyle.statusOK
        case .needsSetup: return FridayStyle.statusWarn
        case .unavailable: return FridayStyle.statusMuted
        }
    }

    private func skillStatusLabel(_ availability: Skills.Availability) -> String {
        switch availability {
        case .ready: return "Ready"
        case .needsSetup: return "Needs setup"
        case .unavailable: return "Unavailable"
        }
    }

    private func serverRow(_ server: Connections.Server) -> some View {
        let status = statuses[server.name] ?? Connections.Status(phase: server.enabled ? .connecting : .disabled)
        return HStack(spacing: FridayStyle.Space.md) {
            StatusDot(color: dotColor(for: status.phase))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: FridayStyle.Space.sm) {
                    Text(server.name)
                        .font(.body.weight(.medium))
                    Text(statusLabel(status))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(([server.command] + server.args).joined(separator: " "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { server.enabled },
                set: { enabled in
                    runAction { try Connections.shared.setEnabled(server.name, enabled) }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)

            Button {
                runAction { try Connections.shared.remove(server.name) }
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Remove \(server.name)")
        }
        .padding(.vertical, 1)
    }

    private func runAction(_ work: () throws -> Void) {
        do {
            try work()
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func dotColor(for phase: Connections.Phase) -> Color {
        switch phase {
        case .ready: return FridayStyle.statusOK
        case .connecting: return FridayStyle.statusWarn
        case .failed: return FridayStyle.statusError
        case .disabled: return FridayStyle.statusMuted
        }
    }

    private func statusLabel(_ status: Connections.Status) -> String {
        switch status.phase {
        case .ready: return "Ready · \(status.toolCount) \(status.toolCount == 1 ? "tool" : "tools")"
        case .connecting: return "Connecting…"
        case .failed: return status.reason ?? "Failed"
        case .disabled: return "Disabled"
        }
    }

    private func loadRegistrations() {
        let url = Config.home.appendingPathComponent("mcp-registration.json")
        guard let data = try? Data(contentsOf: url),
              let ledger = decodeJSON(data),
              let records = ledger[MCPRegistration.userHome.path] as? [String: JSON] else {
            registeredApps = []
            skillCount = 0
            return
        }
        var apps: [(name: String, path: String)] = []
        var skills = 0
        for (name, details) in records {
            if name.hasSuffix("SKILL.md") {
                skills += 1
            } else {
                apps.append((name, details["path"] as? String ?? ""))
            }
        }
        registeredApps = apps.sorted { $0.name < $1.name }
        skillCount = skills
    }
}

/// Google in "Friday in other apps": each account with its Calendar and Gmail switches, and a button to add one.
private struct GoogleRows: View {
    @State private var known: [String] = []
    @State private var services: [String: Set<GoogleAccounts.Service>] = [:]
    @State private var busy: String?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.md) {
            ForEach(known, id: \.self) { email in
                accountRow(email)
                DashboardDivider()
            }
            HStack(spacing: FridayStyle.Space.md) {
                StatusDot(color: busy == "" ? FridayStyle.statusWarn : FridayStyle.statusMuted)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Google").font(.body.weight(.medium))
                    Text(busy == "" ? "Waiting for Google sign-in in your browser…" : known.isEmpty ? "Calendar and Gmail for your Google accounts" : "Add another Google account")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Add account") { run("") { do { _ = try await GoogleAccounts.shared.signIn([.calendar]); return nil } catch { return error.localizedDescription } } }
                    .buttonStyle(.bordered).controlSize(.small).disabled(busy != nil)
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            }
        }
        .task { refresh() }
    }

    private func accountRow(_ email: String) -> some View {
        let on = services[email] ?? []
        return HStack(spacing: FridayStyle.Space.md) {
            StatusDot(color: busy == email ? FridayStyle.statusWarn : on.isEmpty ? FridayStyle.statusMuted : FridayStyle.statusOK)
            VStack(alignment: .leading, spacing: 1) {
                Text(email).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(busy == email ? "Waiting for Google in your browser…" : on.isEmpty ? "Off" : on.map(\.label).sorted().joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            ForEach(GoogleAccounts.Service.allCases, id: \.self) { service in
                Toggle(service == .calendar ? "Calendar" : "Gmail", isOn: Binding(
                    get: { on.contains(service) },
                    set: { value in run(email) { await GoogleAccounts.shared.set(service, on: value, for: email) } }
                ))
                .toggleStyle(.switch).controlSize(.small).disabled(busy != nil)
            }
            Button {
                run(email) { await GoogleAccounts.shared.disconnect(email); return nil }
            } label: {
                Image(systemName: "trash").font(.caption).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).disabled(busy != nil)
        }
    }

    private func run(_ key: String, _ action: @escaping () async -> String?) {
        busy = key
        message = nil
        Task {
            message = await action()
            busy = nil
            refresh()
        }
    }

    private func refresh() {
        let google = GoogleAccounts.shared
        known = google.known
        services = Dictionary(uniqueKeysWithValues: known.map { ($0, google.services($0)) })
    }
}

/// GitHub in "Friday in other apps": the signed-in account, or a field to paste a token. The gh CLI sign-in counts.
private struct GitHubRow: View {
    @State private var status: GitHub.Status?
    @State private var token = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
            HStack(spacing: FridayStyle.Space.md) {
                StatusDot(color: dot)
                VStack(alignment: .leading, spacing: 1) {
                    Text("GitHub").font(.body.weight(.medium))
                    Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if status?.source == .keychain {
                    Button("Disconnect") { run { await GitHub.shared.disconnect(); return nil } }
                        .buttonStyle(.bordered).controlSize(.small)
                }
            }
            if status != nil, status?.login == nil || status?.source == .cli {
                HStack(spacing: FridayStyle.Space.sm) {
                    SecureField("Personal access token", text: $token)
                        .textFieldStyle(.roundedBorder).controlSize(.small)
                    Button("Save") { let value = token; run { await GitHub.shared.save(value) } }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                    Button("Get a token") { NSWorkspace.shared.open(URL(string: "https://github.com/settings/personal-access-tokens/new")!) }
                        .buttonStyle(.borderless).controlSize(.small)
                }
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .task { status = await GitHub.shared.status() }
    }

    private var dot: Color {
        guard let status else { return FridayStyle.statusMuted }
        if status.login != nil { return FridayStyle.statusOK }
        return status.error == nil ? FridayStyle.statusMuted : FridayStyle.statusError
    }

    private var line: String {
        guard let status else { return "Checking…" }
        if busy { return "Checking the token with GitHub…" }
        if let login = status.login { return "Connected · \(login)" + (status.source == .cli ? " (GitHub CLI sign-in)" : "") }
        if let error = status.error { return error }
        return "Not connected: paste a token, or run gh auth login"
    }

    private func run(_ action: @escaping () async -> String?) {
        Task {
            busy = true
            message = await action()
            if message == nil { token = "" }
            status = await GitHub.shared.status()
            busy = false
        }
    }
}

private struct AddMCPServerSheet: View {
    let onAdd: (Connections.Server) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var command = ""
    @State private var argsText = ""
    @State private var envText = ""
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.lg) {
            Text("Add MCP Server")
                .font(.title3.weight(.semibold))

            Form {
                TextField("Name", text: $name, prompt: Text("e.g. filesystem"))
                TextField("Command", text: $command, prompt: Text("e.g. npx or /usr/local/bin/server"))
                TextField("Arguments", text: $argsText, prompt: Text("Space-separated, e.g. -y @modelcontextprotocol/server-github"))
                VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                    Text("Environment (KEY=VALUE, one per line)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $envText)
                        .font(.system(.callout, design: .monospaced))
                        .frame(height: 84)
                        .overlay(
                            RoundedRectangle(cornerRadius: FridayStyle.Radius.sm, style: .continuous)
                                .strokeBorder(FridayStyle.border, lineWidth: 1)
                        )
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 230)

            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(FridayStyle.statusError)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add Server") { submit() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || command.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(FridayStyle.Space.xl)
        .frame(width: 460)
        .tint(FridayStyle.accent)
    }

    private func submit() {
        let args = argsText.split(whereSeparator: \.isWhitespace).map(String.init)
        var env: [String: String] = [:]
        for line in envText.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { env[key] = value }
        }
        let server = Connections.Server(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            command: command.trimmingCharacters(in: .whitespacesAndNewlines),
            args: args,
            env: env,
            enabled: true
        )
        do {
            try onAdd(server)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
