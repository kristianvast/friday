import AppKit
import SwiftUI

struct UpdatesPage: View {
    @ObservedObject private var updater = Updater.shared
    @State private var showCLADocument = false
    @AppStorage("autoUpdate") private var autoUpdate = true

    private static let relativeDate: RelativeDateTimeFormatter = {
        let fmt = RelativeDateTimeFormatter()
        fmt.unitsStyle = .abbreviated
        return fmt
    }()

    var body: some View {
        DashboardScroll {
            versionSection
            if updater.build.channel == .local {
                localBuildSection
            } else {
                releaseSection
            }
            claSection
        }
        .task {
            if updater.lastChecked == nil {
                await updater.checkNow(userInitiated: false)
            } else if updater.claStatus == .unknown {
                await updater.checkCLAStatus()
            }
        }
    }

    private var versionSection: some View {
        DashboardSection("Current Build") {
            HStack(spacing: FridayStyle.Space.md) {
                Image(systemName: updater.build.channel == .local ? "hammer.circle.fill" : "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(FridayStyle.accent)
                    .frame(width: 32)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: FridayStyle.Space.sm) {
                        Text("Friday \(updater.build.displayVersion)")
                            .font(.headline)
                        pill(
                            updater.build.channel == .local ? "Local build" : "Release",
                            color: updater.build.channel == .local ? FridayStyle.statusWarn : FridayStyle.accent
                        )
                        if !updater.build.shortCommit.isEmpty {
                            Text(updater.build.shortCommit)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text(lastCheckedLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    Task { await updater.checkNow(userInitiated: true) }
                } label: {
                    if updater.phase == .checking {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Check Now", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(updater.isBusy)
            }

            phaseStatusView

            DashboardDivider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Update automatically")
                        .font(.body)
                    Text(updater.build.channel == .local
                        ? "Restarts into newer Friday, Friday Chat and extension builds you installed while you're away, never while an agent is working."
                        : "Friday, Friday Chat and extensions download in the background and install while you're away, never while an agent is working.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: $autoUpdate).labelsHidden().toggleStyle(.switch)
            }
            .onChange(of: autoUpdate) { _, on in
                if on, updater.build.channel == .release { Task { await updater.checkNow(userInitiated: false) } }
            }
        }
    }

    @ViewBuilder
    private var phaseStatusView: some View {
        switch updater.phase {
        case .downloading(let progress):
            DashboardDivider()
            VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                HStack {
                    Text("Downloading Friday update…")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int(progress * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: progress)
            }
        case .verifying:
            DashboardDivider()
            busyRow("Verifying SHA-256 checksum and Developer ID signature…")
        case .merging:
            DashboardDivider()
            busyRow("Merging upstream main into your local branch…")
        case .building:
            DashboardDivider()
            busyRow("Rebuilding and reinstalling Friday…")
        case .error(let message):
            DashboardDivider()
            HStack(alignment: .top, spacing: FridayStyle.Space.sm) {
                StatusDot(color: FridayStyle.statusError)
                    .padding(.top, 4)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(FridayStyle.statusError)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .idle, .checking:
            if !updater.statusMessage.isEmpty {
                DashboardDivider()
                HStack(alignment: .top, spacing: FridayStyle.Space.sm) {
                    StatusDot(color: FridayStyle.statusOK)
                        .padding(.top, 4)
                    Text(updater.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var releaseSection: some View {
        DashboardSection("Release Updates") {
            if let manifest = updater.manifest, manifest.isNewer(than: updater.build) {
                VStack(alignment: .leading, spacing: FridayStyle.Space.md) {
                    HStack(spacing: FridayStyle.Space.sm) {
                        StatusDot(color: FridayStyle.accent)
                        Text("Friday \(manifest.version) (build \(manifest.build)) is available")
                            .font(.body.weight(.semibold))
                        Spacer()
                        if manifest.size > 0 {
                            Text(ByteCountFormatter.string(fromByteCount: manifest.size, countStyle: .file))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if !manifest.notes.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("What's new")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(Array(manifest.notes.prefix(6).enumerated()), id: \.offset) { _, line in
                                HStack(alignment: .top, spacing: 6) {
                                    Text("•")
                                        .foregroundStyle(.secondary)
                                    Text(line)
                                        .font(.caption)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(FridayStyle.Space.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DashboardTileBackground(selected: false))
                    }

                    if updater.readyBuild == manifest.build {
                        Text(autoUpdate ? "Downloaded. Friday installs it the next time you're away." : "Downloaded and ready to install.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: FridayStyle.Space.sm) {
                        Button(updater.readyBuild == manifest.build ? "Restart Now" : "Download & Install") {
                            Task { await updater.installReleaseUpdate() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(updater.isBusy)

                        if let url = URL(string: manifest.url) {
                            Button("Download DMG") {
                                NSWorkspace.shared.open(url)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            } else {
                HStack(spacing: FridayStyle.Space.sm) {
                    StatusDot(color: FridayStyle.statusOK)
                    Text(updater.lastChecked == nil
                        ? "Checking friday.vastveit.dev for new releases…"
                        : "You're running the latest release of Friday.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var localBuildSection: some View {
        DashboardSection("Local Checkout & Upstream main") {
            if let status = updater.localStatus {
                VStack(alignment: .leading, spacing: FridayStyle.Space.md) {
                    HStack(spacing: FridayStyle.Space.sm) {
                        Image(systemName: "arrow.triangle.branch")
                            .foregroundStyle(FridayStyle.accent)
                        Text(status.branch)
                            .font(.body.weight(.semibold).monospaced())
                        Text("vs \(status.upstreamLabel)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        mergePreviewBadge(status.mergePreview)
                    }

                    Text(status.repoPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: FridayStyle.Space.sm) {
                        pill(
                            status.behindCount == 0 ? "Up to date with main" : "↓ \(status.behindCount) new on main",
                            color: status.behindCount > 0 ? FridayStyle.statusWarn : FridayStyle.statusOK
                        )
                        if status.aheadCount > 0 {
                            pill("+\(status.aheadCount) local commit\(status.aheadCount == 1 ? "" : "s")", color: FridayStyle.accent)
                        }
                        if !status.dirtyFiles.isEmpty {
                            pill("\(status.dirtyFiles.count) uncommitted", color: FridayStyle.statusWarn)
                        }
                    }

                    if case .conflicts(let files) = status.mergePreview {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                StatusDot(color: FridayStyle.statusWarn)
                                Text("Merge conflicts detected in \(files.count) file\(files.count == 1 ? "" : "s") (working tree untouched):")
                                    .font(.caption.weight(.semibold))
                            }
                            ForEach(files, id: \.self) { file in
                                Text(file)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(FridayStyle.Space.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DashboardTileBackground(selected: false))
                    }

                    if !status.upstreamCommits.isEmpty {
                        commitList(title: "New on \(status.upstreamLabel)", commits: status.upstreamCommits)
                    }

                    if !status.localCommits.isEmpty {
                        commitList(title: "Your local commits", commits: status.localCommits)
                    }

                    if !status.dirtyFiles.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Uncommitted changes")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(status.dirtyFiles.prefix(4), id: \.self) { file in
                                Text(file)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            if status.dirtyFiles.count > 4 {
                                Text("+\(status.dirtyFiles.count - 4) more files")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(FridayStyle.Space.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DashboardTileBackground(selected: false))
                    }

                    HStack(spacing: FridayStyle.Space.sm) {
                        if status.needsMerge {
                            if status.mergePreview == .clean {
                                Button("Merge main & Rebuild") {
                                    Task { await updater.mergeUpstreamAndRebuild() }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(updater.isBusy)
                            } else {
                                Button("Open in Terminal") {
                                    updater.openInTerminal()
                                }
                                .buttonStyle(.borderedProminent)

                                Button("Copy Agent Merge Prompt") {
                                    updater.copyAgentMergePrompt()
                                }
                                .buttonStyle(.bordered)
                            }
                        } else if status.builtCommitDiffers {
                            Button("Rebuild & Relaunch") {
                                Task { await updater.rebuildLocal() }
                            }
                            .buttonStyle(.bordered)
                            .disabled(updater.isBusy)
                        }

                        if status.hasLocalChanges {
                            let prLabel = status.openPRNumber.map { "View Open PR #\($0)" } ?? "Open PR to main"
                            let prButton = Button(prLabel) {
                                Task { await updater.openPullRequest() }
                            }
                            .disabled(updater.isBusy)

                            if !status.needsMerge {
                                prButton.buttonStyle(.borderedProminent)
                            } else {
                                prButton.buttonStyle(.bordered)
                            }
                        }

                        if !(status.needsMerge && status.mergePreview != .clean) {
                            Button("Terminal") {
                                updater.openInTerminal()
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    if status.hasLocalChanges {
                        Text("Built a fix or feature locally? Merge main cleanly and open a pull request so everyone gets it.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                HStack(spacing: FridayStyle.Space.sm) {
                    StatusDot(color: FridayStyle.statusMuted)
                    Text(updater.build.sourceRepo == nil
                        ? "Local build detected without a linked git checkout. Rebuild via scripts/bundle.sh to link this repo."
                        : "Inspecting local checkout…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var claSection: some View {
        DashboardSection("Contributor License Agreement (CLA)") {
            Text("Before your first pull request to Friday can be merged, sign the CLA once by commenting on your PR. You keep copyright to your work.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: FridayStyle.Space.sm) {
                TextField("GitHub username", text: $updater.githubUsername)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
                    .onSubmit {
                        Task { await updater.checkCLAStatus() }
                    }

                Button {
                    Task { await updater.checkCLAStatus() }
                } label: {
                    if updater.claBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Check CLA")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(updater.claBusy)

                Spacer()
            }

            claStatusRow

            if case .notSigned(_, let prNumber, let prURL) = updater.claStatus {
                VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                    Text(Updater.claPhrase)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .padding(FridayStyle.Space.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DashboardTileBackground(selected: false))

                    HStack(spacing: FridayStyle.Space.sm) {
                        if let prNumber {
                            Button("Sign CLA on PR #\(prNumber)") {
                                Task { await updater.signCLAOnOpenPR(prNumber: prNumber) }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(updater.claBusy)
                        }

                        Button("Copy CLA Phrase") {
                            updater.copyCLAPhrase()
                        }
                        .buttonStyle(.bordered)

                        if let url = URL(string: prURL ?? "\(Config.repoURL)/pulls") {
                            Button(prNumber != nil ? "Open PR" : "Open Pull Requests") {
                                NSWorkspace.shared.open(url)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }

            if !updater.claActionMessage.isEmpty {
                Text(updater.claActionMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DashboardDivider()

            DisclosureGroup("Read CLA.md", isExpanded: $showCLADocument) {
                VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                    if updater.claDocument.isEmpty {
                        Text("Open CLA.md on GitHub to read the full agreement.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            Text(updater.claDocument)
                                .font(.caption)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 220)
                        .padding(FridayStyle.Space.sm)
                        .background(DashboardTileBackground(selected: false))
                    }

                    if let url = URL(string: "\(Config.repoURL)/blob/main/CLA.md") {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Label("Open CLA.md on GitHub", systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.top, FridayStyle.Space.xs)
            }
            .font(.callout.weight(.medium))
        }
    }

    @ViewBuilder
    private var claStatusRow: some View {
        switch updater.claStatus {
        case .unknown:
            HStack(spacing: 6) {
                StatusDot(color: FridayStyle.statusMuted)
                Text("Enter your GitHub handle to check whether you've signed the CLA.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .checking:
            busyRow("Checking CLA status on GitHub…")
        case .exempt(let user):
            HStack(spacing: 6) {
                StatusDot(color: FridayStyle.statusOK)
                Text("@\(user) is on the maintainer allowlist (CLA automatically satisfied).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .signed(let user, let pr, _):
            HStack(spacing: 6) {
                StatusDot(color: FridayStyle.statusOK)
                Text(pr.map { "@\(user) signed the CLA on PR #\($0)." } ?? "@\(user) has signed the CLA.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .notSigned(let user, let pr, _):
            HStack(spacing: 6) {
                StatusDot(color: FridayStyle.statusWarn)
                Text(pr.map { "@\(user) hasn't signed yet — click below to sign on PR #\($0)." }
                    ?? "@\(user) hasn't signed the CLA yet. Reply with the phrase below on your first PR.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .error(let msg):
            HStack(spacing: 6) {
                StatusDot(color: FridayStyle.statusError)
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(FridayStyle.statusError)
            }
        }
    }

    private func commitList(title: String, commits: [CommitSummary]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(commits.prefix(3)) { commit in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(commit.sha)
                        .font(.caption.monospaced())
                        .foregroundStyle(FridayStyle.accent)
                    Text(commit.subject)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            if commits.count > 3 {
                Text("+\(commits.count - 3) more commits")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(FridayStyle.Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DashboardTileBackground(selected: false))
    }

    private func mergePreviewBadge(_ preview: MergePreview) -> some View {
        switch preview {
        case .upToDate:
            return pill("Up to date", color: FridayStyle.statusOK)
        case .clean:
            return pill("Clean merge", color: FridayStyle.statusOK)
        case .conflicts(let files):
            return pill("\(files.count) conflict\(files.count == 1 ? "" : "s")", color: FridayStyle.statusWarn)
        case .unknown:
            return pill("Check in Terminal", color: FridayStyle.statusMuted)
        }
    }

    private func busyRow(_ text: String) -> some View {
        HStack(spacing: FridayStyle.Space.sm) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    private var lastCheckedLine: String {
        guard let lastChecked = updater.lastChecked else {
            return "Automatic checks run on launch and every 4 hours."
        }
        let rel = Self.relativeDate.localizedString(for: lastChecked, relativeTo: Date())
        return "Last checked \(rel)."
    }
}
