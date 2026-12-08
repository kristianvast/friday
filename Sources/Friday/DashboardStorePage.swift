import SwiftUI

private struct AddonRow: View {
    let addon: Addon
    @AppStorage private var stored: Bool

    init(addon: Addon) {
        self.addon = addon
        _stored = AppStorage(wrappedValue: addon.defaultAdded, addon.key)
    }


    var body: some View {
        HStack(spacing: FridayStyle.Space.md) {
            StatusDot(color: stored ? FridayStyle.statusOK : FridayStyle.statusMuted)
            VStack(alignment: .leading, spacing: 1) {
                Text(addon.name).font(.body.weight(.medium))
                Text(addon.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button(stored ? "Remove" : "Add") { stored.toggle() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.vertical, 1)
    }
}

struct StorePage: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject private var plugins = Plugins.shared
    @State private var confirming: Plugins.Listing?

    var body: some View {
        if let item = plugins.installed.first(where: { $0.listing.id == model.extensionPanel }), plugins.settings[item.listing.id]?.isEmpty == false {
            ExtensionPanel(item: item) { model.extensionPanel = nil }
        } else {
            list
        }
    }

    private var list: some View {
        DashboardScroll {
            DashboardSection("Built in") {
                ForEach(Array(Addon.allCases.enumerated()), id: \.element) { idx, addon in
                    if idx > 0 { DashboardDivider() }
                    AddonRow(addon: addon)
                }
                DashboardDivider()
                fridayChatRow
            }

            DashboardSection("Installed") {
                if plugins.installed.isEmpty {
                    Text("No extensions yet. Install one from the community list below.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(plugins.installed.enumerated()), id: \.element.listing.id) { idx, item in
                        if idx > 0 { DashboardDivider() }
                        installedRow(item)
                    }
                }
            }

            DashboardSection {
                HStack {
                    Text("Community")
                    Spacer()
                    Button {
                        Task { await plugins.refreshStore() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } content: {
                if let problem = plugins.storeProblem {
                    Text(problem)
                        .font(.callout)
                        .foregroundStyle(FridayStyle.statusError)
                } else if plugins.store.isEmpty {
                    Text("Loading the reviewed extensions…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(plugins.communityStore.enumerated()), id: \.element.id) { idx, listing in
                    if idx > 0 { DashboardDivider() }
                    storeRow(listing)
                }
                DashboardDivider()
                Link("Share your own extension on GitHub", destination: URL(string: "https://github.com/kristianvast/friday-extensions")!)
                    .font(.caption)
            }
        }
        .task { await plugins.refreshStore() }
        .alert(confirming.map { "Install \($0.name)?" } ?? "", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { listing in
            Button("Install") { Task { await plugins.install(listing) } }
            Button("Cancel", role: .cancel) {}
        } message: { listing in
            Text(adds(listing))
        }
    }

    private func adds(_ listing: Plugins.Listing) -> String {
        var lines = [listing.summary, "By \(listing.author), version \(listing.version). It runs as code inside Friday."]
        if !listing.tools.isEmpty { lines.append("Tools: \(listing.tools.joined(separator: ", "))") }
        if let instructions = listing.instructions, !instructions.isEmpty { lines.append("Tells Friday: \(instructions)") }
        if listing.tick == true { lines.append("Runs in the background and can show notes.") }
        if let uses = listing.uses, !uses.isEmpty {
            let plain = ["provider": "route Friday to a model on this Mac", "screen": "see your screen", "input": "use your mouse and keyboard", "model": "call Friday's model", "voice": "speak through Friday", "tasks": "read and run Friday's hand-offs", "account": "use your Friday Cloud sign-in", "notch": "show Live Activities and HUDs in Friday's notch"]
            lines.append("It can " + uses.map { plain[$0] ?? $0 }.joined(separator: ", ") + ".")
        }
        return lines.joined(separator: "\n\n")
    }

    private var fridayChatRow: some View {
        let listing = plugins.fridayChatListing
        let installed = FridayAgents.installed
        let installedVersion = Bundle(path: FridayAgents.app)?.infoDictionary?["CFBundleShortVersionString"] as? String
        let problem = plugins.problems[Plugins.fridayChatID]
        let isBusy = plugins.busy.contains(Plugins.fridayChatID)
        let hasUpdate = installed && listing != nil && installedVersion != listing?.version
        let color = problem != nil ? FridayStyle.statusError : installed ? FridayStyle.statusOK : FridayStyle.statusMuted
        return HStack(spacing: FridayStyle.Space.md) {
            StatusDot(color: color)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: FridayStyle.Space.sm) {
                    Text("Friday Chat").font(.body.weight(.medium))
                    if let version = installedVersion ?? listing?.version {
                        Text(version).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(problem ?? listing?.summary ?? "Friday's coding agent app: Casual and Complex agents that take the jobs Friday hands off.")
                    .font(.caption)
                    .foregroundStyle(problem != nil ? FridayStyle.statusError : .secondary)
                    .lineLimit(2)
            }
            Spacer()
            if isBusy {
                ProgressView().controlSize(.small)
            } else if installed {
                Button(hasUpdate ? "Update" : "Open") {
                    if hasUpdate, let listing {
                        Task { await plugins.install(listing, open: false) }
                    } else {
                        FridayAgents.openApp()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button("Install") {
                    Task { _ = await plugins.installFridayChat(open: false) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 1)
    }

    private func installedRow(_ item: Plugins.Installed) -> some View {
        let problem = plugins.problems[item.listing.id]
        let color = problem != nil ? FridayStyle.statusError : item.enabled ? FridayStyle.statusOK : FridayStyle.statusMuted
        return VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
            HStack(spacing: FridayStyle.Space.md) {
                StatusDot(color: color)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: FridayStyle.Space.sm) {
                        Text(item.listing.name).font(.body.weight(.medium))
                        Text(item.listing.version).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(problem ?? item.listing.summary)
                        .font(.caption)
                        .foregroundStyle(problem != nil ? FridayStyle.statusError : .secondary)
                        .lineLimit(2)
                }
                Spacer()
                if plugins.settings[item.listing.id]?.isEmpty == false {
                    Button {
                        model.extensionPanel = item.listing.id
                    } label: {
                        Image(systemName: "gearshape").font(.caption).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("\(item.listing.name) settings")
                }
                Toggle("", isOn: Binding(get: { item.enabled }, set: { enabled in Task { await plugins.setEnabled(item.listing.id, enabled) } }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Button {
                    plugins.uninstall(item.listing.id)
                } label: {
                    Image(systemName: "trash").font(.caption).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove \(item.listing.name)")
            }
        }
        .padding(.vertical, 1)
    }

    private func storeRow(_ listing: Plugins.Listing) -> some View {
        let current = plugins.installed.first { $0.listing.id == listing.id }?.listing
        let problem = current == nil ? plugins.problems[listing.id] : nil
        return HStack(spacing: FridayStyle.Space.md) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: FridayStyle.Space.sm) {
                    Text(listing.name).font(.body.weight(.medium))
                    Text("by \(listing.author)").font(.caption).foregroundStyle(.secondary)
                }
                Text(problem ?? listing.summary)
                    .font(.caption)
                    .foregroundStyle(problem != nil ? FridayStyle.statusError : .secondary)
                    .lineLimit(2)
            }
            Spacer()
            if plugins.busy.contains(listing.id) {
                ProgressView().controlSize(.small)
            } else if listing.app != nil {
                let have = Plugins.installedVersion(listing)
                let upToDate = have == listing.version && (listing.plugin == nil || current == listing)
                Button(have == nil ? "Install" : upToDate ? "Open" : "Update") {
                    if upToDate { plugins.open(listing) } else { Task { await plugins.install(listing) } }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button(current == nil ? "Install" : current == listing ? "Installed" : "Update") { confirming = listing }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(current == listing)
            }
        }
        .padding(.vertical, 1)
    }
}
