import AppKit
import SwiftUI

struct PrivacyPage: View {
    @ObservedObject private var permissions = Permissions.shared
    @State private var capturePaused = Capture.shared.paused
    @State private var ignoreList = Capture.shared.ignoreList
    @State private var newIgnored = ""
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var showInDock = Config.showInDock
    @State private var launchRequiresApproval = LaunchAtLogin.requiresApproval
    @State private var loginError: String?
    @State private var confirmDelete = false
    @State private var deleteFailed = false

    var body: some View {
        DashboardScroll {
            DashboardSection {
                HStack {
                    Text("macOS Permissions")
                    Spacer()
                    Button("Refresh", action: refresh)
                        .buttonStyle(.plain)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(FridayStyle.accent)
                }
            } content: {
                permissionRow(.microphone, "Lets Friday hear you when you hold the talk key, and listen for her wake word.")
                DashboardDivider()
                permissionRow(.screen, "Lets Friday see the active screen while a voice conversation is open.")
                DashboardDivider()
                permissionRow(.accessibility, "Lets Friday read controls, switch tabs, and act on your desktop when asked.")
            }

            DashboardSection("Memory capture") {
                HStack(spacing: FridayStyle.Space.md) {
                    StatusDot(color: capturePaused ? FridayStyle.statusWarn : FridayStyle.statusOK)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(capturePaused ? "Capture is paused" : "Capturing active window text")
                            .font(.body.weight(.medium))
                        Text("Stored only on this Mac. Window text is kept 7 days, screenshots Friday took 24 hours, daily summaries until deleted.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if capturePaused {
                        Button("Resume") { pauseCapture(0) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    } else {
                        HStack(spacing: FridayStyle.Space.xs) {
                            Text("Pause")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("15 min") { pauseCapture(15) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Button("1 hour") { pauseCapture(60) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Button("Until I resume") { pauseCapture(nil) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }

                DashboardDivider()

                VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                    Text("Ignore list")
                        .font(.body.weight(.medium))
                    HStack(spacing: FridayStyle.Space.sm) {
                        TextField("App name or website (e.g. Slack, mail.google.com)", text: $newIgnored)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(addIgnored)
                        Button("Add", action: addIgnored)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(newIgnored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if !ignoreList.isEmpty {
                        VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                            ForEach(ignoreList, id: \.self) { entry in
                                HStack(spacing: FridayStyle.Space.sm) {
                                    Text(entry)
                                        .font(.callout)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Button {
                                        removeIgnored(entry)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Remove \(entry)")
                                }
                                .padding(.horizontal, FridayStyle.Space.sm)
                                .padding(.vertical, 5)
                                .background(DashboardTileBackground(selected: false))
                            }
                        }
                    }
                }

                DashboardDivider()

                Text("Never captured: password managers, private windows, sign-in pages, and banking or payment sites; secrets are masked automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                DashboardDivider()

                HStack(spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Delete captured activity")
                            .font(.body.weight(.medium))
                        Text(deleteFailed ? "Could not delete everything. Try again." : "Window text, daily summaries and saved screenshots.")
                            .font(.caption)
                            .foregroundStyle(deleteFailed ? FridayStyle.statusWarn : .secondary)
                    }
                    Spacer()
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .confirmationDialog("Delete everything Friday captured?", isPresented: $confirmDelete) {
                    Button("Delete", role: .destructive) { deleteFailed = !ActivityStore.shared.clear() }
                } message: {
                    Text("Removes window text, daily summaries and the screenshots Friday took. Memory notes stay.")
                }
            }

            DashboardSection("Startup") {
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Launch at Login")
                            .font(.body.weight(.medium))
                        Text("Starts Friday quietly in the menu bar. Only the wake word listens, if it is on.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { launchAtLogin },
                        set: { setLaunchAtLogin($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show in Dock")
                            .font(.body.weight(.medium))
                        Text("Keeps Friday's icon in the Dock as well as the menu bar.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { showInDock },
                        set: {
                            showInDock = $0
                            Config.showInDock = $0
                            NSApp.setActivationPolicy(FridayAgents.dockPolicy(chatOpen: FridayAgents.runningApp != nil))
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                if launchRequiresApproval {
                    HStack(spacing: FridayStyle.Space.sm) {
                        Text("Approval needed in System Settings → Login Items.")
                            .font(.caption)
                            .foregroundStyle(FridayStyle.statusWarn)
                        Spacer()
                        Button("Open Login Items") { LaunchAtLogin.openSystemSettings() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                if let loginError {
                    Text(loginError)
                        .font(.caption)
                        .foregroundStyle(FridayStyle.statusError)
                }
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func pauseCapture(_ minutes: Int?) {
        Capture.shared.pause(minutes: minutes)
        capturePaused = Capture.shared.paused
    }

    private func addIgnored() {
        let trimmed = newIgnored.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = Capture.shared.ignoreList
        if !updated.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            updated.append(trimmed)
            Capture.shared.ignoreList = updated
        }
        ignoreList = Capture.shared.ignoreList
        newIgnored = ""
    }

    private func removeIgnored(_ entry: String) {
        Capture.shared.ignoreList = Capture.shared.ignoreList.filter { $0 != entry }
        ignoreList = Capture.shared.ignoreList
    }

    private func permissionRow(_ kind: Permissions.Kind, _ detail: String) -> some View {
        let state = permissions[kind]
        let granted = state == .granted
        let statusText: String = switch state {
        case .granted: "Working"
        case .restart: "Allowed, restart needed"
        case .missing: "Not working"
        }
        return HStack(spacing: FridayStyle.Space.md) {
            StatusDot(color: granted ? FridayStyle.statusOK : FridayStyle.statusWarn)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: FridayStyle.Space.sm) {
                    Text(kind.title)
                        .font(.body.weight(.medium))
                    Text(statusText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(granted ? FridayStyle.statusOK : FridayStyle.statusWarn)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if state == .restart, let restart = URL(string: "friday://restart") {
                Button("Restart Friday") { NSWorkspace.shared.open(restart) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            } else {
                Button("Open Settings") { permissions.request(kind) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 1)
    }

    private func refresh() {
        Task { await permissions.refresh() }
        capturePaused = Capture.shared.paused
        ignoreList = Capture.shared.ignoreList
        launchAtLogin = LaunchAtLogin.isEnabled
        launchRequiresApproval = LaunchAtLogin.requiresApproval
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        launchAtLogin = LaunchAtLogin.isEnabled
        launchRequiresApproval = LaunchAtLogin.requiresApproval
        if enabled, loginError == nil, launchRequiresApproval { LaunchAtLogin.openSystemSettings() }
    }
}
