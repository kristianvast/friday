import AppKit
import Combine
import CryptoKit
import Foundation
import FridayChat

@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    static let outdatedForCloud = "Friday needs an update to keep using Friday Cloud. Updating now."
    static let claPhrase = "I have read the CLA Document and I hereby sign the CLA"
    static let claAllowlist: Set<String> = ["kristianvast"]
    static let repoSlug = "kristianvast/friday"
    static let checkInterval: TimeInterval = 4 * 3600

    enum Phase: Equatable, Sendable {
        case idle
        case checking
        case downloading(Double)
        case verifying
        case merging
        case building
        case error(String)
    }

    let build: BuildInfo
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var manifest: ReleaseManifest?
    @Published private(set) var localStatus: LocalRepoStatus?
    @Published private(set) var lastChecked: Date?
    @Published private(set) var readyBuild: Int?
    @Published private(set) var statusMessage: String = ""
    @Published private(set) var claStatus: CLAStatus = .unknown
    @Published private(set) var claDocument: String = ""
    @Published private(set) var claBusy: Bool = false
    @Published private(set) var claActionMessage: String = ""
    @Published var githubUsername: String = Config.githubUsername {
        didSet {
            let clean = githubUsername.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
            if Config.githubUsername != clean {
                Config.githubUsername = clean
            }
        }
    }

    private var timer: Timer?
    private var awayTimer: Timer?
    private var deliverNudge: ((String) -> Void)?
    private var inUse: (() async -> Bool)?
    private var restart: ((Bool) -> Void)?
    private var lastNotifiedKey: String?
    private var started = false
    private var chatStaged = false
    private let launched = Date()

    static var stagedRelease: URL { Config.home.appendingPathComponent("Pending/Friday.app") }

    init(build: BuildInfo = .current) {
        self.build = build
        self.claDocument = Self.loadCLADocument(sourceRepo: build.sourceRepo)
    }

    var isBusy: Bool {
        switch phase {
        case .idle, .error: return false
        case .checking, .downloading, .verifying, .merging, .building: return true
        }
    }

    var releaseUpdateAvailable: Bool {
        guard build.channel == .release, let manifest else { return false }
        return manifest.isNewer(than: build)
    }

    var stagedSwap: (staged: String, destination: String)? {
        guard readyBuild != nil, let destination = installDestination() else { return nil }
        return (Self.stagedRelease.path, destination.path)
    }

    var localUpdateAvailable: Bool {
        guard build.channel == .local, let localStatus else { return false }
        return localStatus.needsMerge
    }

    var hasActionableUpdate: Bool {
        releaseUpdateAvailable || localUpdateAvailable
    }

    var menuTitle: String {
        switch phase {
        case .downloading(let progress):
            return "Downloading Update (\(Int(progress * 100))%)…"
        case .verifying: return "Verifying Update…"
        case .merging: return "Merging main…"
        case .building: return "Rebuilding Friday…"
        default:
            if releaseUpdateAvailable, let manifest {
                return "Update Available (\(manifest.version) · #\(manifest.build))…"
            }
            if localUpdateAvailable, let localStatus {
                return "main Updated (+\(localStatus.behindCount))…"
            }
            return "Check for Updates…"
        }
    }

    func start(deliverNudge: @escaping (String) -> Void, inUse: @escaping () async -> Bool, restart: @escaping (Bool) -> Void) {
        self.deliverNudge = deliverNudge
        self.inUse = inUse
        self.restart = restart
        guard !started else { return }
        started = true
        announceUpdate()
        NotificationCenter.default.addObserver(forName: SealedCloud.untrusted, object: nil, queue: .main) { _ in
            Task { @MainActor in await Updater.shared.updateForCloud() }
        }
        if build.channel == .release {
            let staged = (NSDictionary(contentsOf: Self.stagedRelease.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String).flatMap(Int.init)
            if let staged, staged > build.build { readyBuild = staged } else { try? FileManager.default.removeItem(at: Self.stagedRelease) }
        }
        IdleMonitor.shared.start()
        awayTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.installWhenAway() }
        }
        Task {
            try? await Task.sleep(for: .seconds(8))
            await checkNow(userInitiated: false)
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.checkNow(userInitiated: false)
            }
        }
    }

    func checkNow(userInitiated: Bool) async {
        guard !isBusy else { return }
        phase = .checking
        statusMessage = ""
        defer { lastChecked = Date() }

        if build.channel == .local, let repoPath = build.sourceRepo {
            let status = await Self.inspectLocalRepo(at: repoPath, builtCommit: build.commit, fetch: true)
            localStatus = status
            if let url = Config.updateURL, let fetched = try? await Self.fetchManifest(from: url) {
                manifest = fetched
            }
            if let status {
                phase = .idle
                if status.needsMerge {
                    if !userInitiated {
                        notifyLocalUpdate(status)
                    }
                } else if userInitiated {
                    statusMessage = status.hasLocalChanges
                        ? "Up to date with main. You have local changes ready to PR."
                        : "Your local checkout is up to date with main."
                }
            } else {
                phase = .error("Could not inspect git repository at \(repoPath).")
            }
        } else {
            guard let url = Config.updateURL else {
                phase = .error("Update URL is not configured.")
                return
            }
            do {
                let fetched = try await Self.fetchManifest(from: url)
                manifest = fetched
                phase = .idle
                if fetched.isNewer(than: build) {
                    if Config.autoUpdate {
                        if readyBuild != fetched.build {
                            do { try await stageRelease(fetched) } catch {
                                Log.write("updater: download failed: \(error.localizedDescription)")
                                phase = userInitiated ? .error(error.localizedDescription) : .idle
                            }
                        }
                    } else if !userInitiated {
                        notifyReleaseUpdate(fetched)
                    }
                } else if userInitiated {
                    statusMessage = "Friday \(build.displayVersion) is up to date."
                }
                if Config.autoUpdate, await Plugins.shared.stageUpdates() { chatStaged = true }
            } catch {
                Log.write("updater: check failed: \(error.localizedDescription)")
                if userInitiated {
                    phase = .error("Could not check for updates: \(error.localizedDescription)")
                } else {
                    phase = .idle
                }
            }
        }

        if userInitiated || claStatus == .unknown {
            await checkCLAStatus()
        }
    }

    func installReleaseUpdate() async {
        guard !isBusy, let manifest else { return }
        if readyBuild != manifest.build {
            do { try await stageRelease(manifest) } catch {
                Log.write("updater: install failed: \(error.localizedDescription)")
                phase = .error(error.localizedDescription)
                return
            }
        }
        restart?(false)
    }

    private func updateForCloud() async {
        guard build.channel == .release else {
            deliverNudge?("Friday Cloud runs a newer server than this build trusts. Rebuild Friday from main.")
            return
        }
        deliverNudge?(Self.outdatedForCloud)
        if !releaseUpdateAvailable { await checkNow(userInitiated: false) }
        if releaseUpdateAvailable { await installReleaseUpdate() }
    }

    private func installWhenAway() async {
        guard Config.autoUpdate, !isBusy, IdleMonitor.shared.isUserAway, await inUse?() == false else { return }
        await Plugins.shared.applyStagedUpdates()
        if chatStaged {
            chatStaged = false
            await OmoInstaller.shared.install()
            guard IdleMonitor.shared.isUserAway, await inUse?() == false else { return }
        }
        let chatWaiting = FridayAgents.runningApp != nil && FileManager.default.fileExists(atPath: FridayAgents.stagedApp)
        let newBuild = build.channel == .local
            ? BuildInfo.installed(after: launched) != nil || Plugins.shared.changedOnDisk
            : readyBuild != nil
        if newBuild || chatWaiting {
            Log.write("updater: installing while away")
            restart?(true)
        } else {
            FridayAgents.applyStagedUpdateIfNeeded()
        }
    }

    private func announceUpdate() {
        let last = UserDefaults.standard.integer(forKey: "lastLaunchedBuild")
        UserDefaults.standard.set(build.build, forKey: "lastLaunchedBuild")
        if last > 0, build.build > last {
            deliverNudge?("Friday updated to \(build.displayVersion).")
        }
    }

    private func stageRelease(_ manifest: ReleaseManifest) async throws {
        guard let downloadURL = Config.validServiceURL(manifest.url) else {
            throw FridayError("Release download URL is invalid.")
        }
        guard installDestination() != nil else {
            throw FridayError("Cannot write to \(Bundle.main.bundlePath). Move Friday.app to /Applications and try again.")
        }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("friday-update-\(UUID().uuidString)", isDirectory: true)
        let dmgURL = tempDir.appendingPathComponent("Friday.dmg")
        var mountedVolume: URL?
        defer {
            if let mountedVolume {
                let path = mountedVolume.path
                Task.detached { _ = Self.runSync("/usr/bin/hdiutil", ["detach", path, "-quiet"]) }
            }
            try? FileManager.default.removeItem(at: tempDir)
        }

        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        phase = .downloading(0)
        let actualSHA = try await downloadAndHash(from: downloadURL, to: dmgURL, expectedSize: manifest.size)

        phase = .verifying
        guard actualSHA.lowercased() == manifest.sha256.lowercased() else {
            throw FridayError("Downloaded DMG failed SHA-256 verification.")
        }

        let mounted = try await Self.mountDMG(at: dmgURL)
        mountedVolume = mounted.mountPoint

        let sig = await Self.verifyAppSignature(at: mounted.appURL, expectedTeamID: Config.expectedTeamID)
        if case .failure(let err) = sig { throw err }

        let staged = Self.stagedRelease
        try? FileManager.default.removeItem(at: staged)
        readyBuild = nil
        try FileManager.default.createDirectory(at: staged.deletingLastPathComponent(), withIntermediateDirectories: true)
        let copyResult = await Self.runProcess("/usr/bin/ditto", [mounted.appURL.path, staged.path])
        guard copyResult.succeeded else {
            try? FileManager.default.removeItem(at: staged)
            throw FridayError("Could not stage updated app: \(copyResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        readyBuild = manifest.build
        phase = .idle
        Log.write("updater: build \(manifest.build) ready")
    }

    func mergeUpstreamAndRebuild() async {
        guard !isBusy, let status = localStatus else { return }
        if case .conflicts(let files) = status.mergePreview {
            phase = .error("Merge conflicts in \(files.count) file(s). Resolve in Terminal or copy the agent prompt.")
            return
        }
        phase = .merging
        statusMessage = "Merging \(status.upstreamLabel) into \(status.branch)…"
        let outcome = await Self.mergeUpstream(at: status.repoPath, upstreamRef: status.upstreamRef)
        switch outcome {
        case .failure(let err):
            localStatus = await Self.inspectLocalRepo(at: status.repoPath, builtCommit: build.commit, fetch: false)
            phase = .error(err.localizedDescription)
        case .success(let merged):
            localStatus = await Self.inspectLocalRepo(at: status.repoPath, builtCommit: build.commit, fetch: false)
            if merged.stashConflict {
                phase = .error("Merged \(status.upstreamLabel) into \(merged.branch), but restoring your uncommitted edits hit conflicts. Open Terminal to finish.")
                return
            }
            statusMessage = merged.createdBranch
                ? "Created branch \(merged.branch) and merged main. Rebuilding Friday…"
                : "Merged main cleanly. Rebuilding Friday…"
            await rebuildLocal(at: status.repoPath)
        }
    }

    func rebuildLocal(at repoPath: String? = nil) async {
        guard let path = repoPath ?? localStatus?.repoPath ?? build.sourceRepo else { return }
        let bundleScript = URL(fileURLWithPath: path).appendingPathComponent("scripts/bundle.sh").path
        guard FileManager.default.isExecutableFile(atPath: bundleScript) else {
            phase = .error("scripts/bundle.sh not found in \(path).")
            return
        }
        phase = .building
        #if DEBUG
        let configFlag = "--debug"
        #else
        let configFlag = "--release"
        #endif
        statusMessage = "Building and reinstalling Friday…"
        let script = """
        set -e
        cd "$1"
        scripts/bundle.sh "$2" --relaunch
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc.arguments = ["-c", script, "_", path, configFlag]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            statusMessage = "Build running in background — Friday will relaunch when ready."
            phase = .idle
        } catch {
            phase = .error("Failed to start build: \(error.localizedDescription)")
        }
    }

    func openPullRequest() async {
        guard let status = localStatus else {
            if let url = URL(string: "\(Config.repoURL)/compare") { NSWorkspace.shared.open(url) }
            return
        }
        if let existing = status.openPRURL, let url = URL(string: existing) {
            NSWorkspace.shared.open(url)
            return
        }
        guard status.aheadCount > 0 else {
            statusMessage = status.dirtyFiles.isEmpty
                ? "No local commits ahead of main yet."
                : "Commit your uncommitted edits first, then open a PR."
            return
        }

        let repoPath = status.repoPath
        var branch = status.branch
        if branch == "main" || branch.isEmpty {
            let newBranch = "contrib/\(Self.branchStamp())"
            let checkout = await Self.runProcess("/usr/bin/git", ["-C", repoPath, "checkout", "-b", newBranch])
            guard checkout.succeeded else {
                phase = .error("Could not create PR branch: \(checkout.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
                return
            }
            branch = newBranch
            localStatus = await Self.inspectLocalRepo(at: repoPath, builtCommit: build.commit, fetch: false)
        }

        let push = await Self.runProcess("/usr/bin/git", ["-C", repoPath, "push", "-u", "origin", branch])
        if push.succeeded, let gh = Self.findGH(),
           (await Self.runProcess(gh, ["auth", "status"])).succeeded,
           (await Self.runProcess(gh, ["pr", "create", "--repo", Self.repoSlug, "--web"], cwd: repoPath)).succeeded {
            statusMessage = "Opened PR page for branch \(branch)."
            return
        }

        let originURL = (await Self.runProcess("/usr/bin/git", ["-C", repoPath, "remote", "get-url", "origin"])).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let compareURL = Self.prCompareURL(repoURL: Config.repoURL, originURL: originURL, branch: branch)
        if let compareURL {
            NSWorkspace.shared.open(compareURL)
        }
        if push.succeeded, compareURL != nil {
            statusMessage = "Pushed \(branch) and opened GitHub compare page."
            return
        }
        let cmd = "cd \"\(repoPath)\" && git push -u origin \(branch)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        statusMessage = "Push needed first (copied command to clipboard), then open your PR on GitHub."
    }

    func openInTerminal() {
        guard let repoPath = localStatus?.repoPath ?? build.sourceRepo else { return }
        if let status = localStatus {
            let cmd = "cd \"\(repoPath)\" && git fetch \(status.upstreamLabel) && git merge \(status.upstreamRef)"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cmd, forType: .string)
            statusMessage = "Opened Terminal and copied merge command to clipboard."
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", "Terminal", repoPath]
        try? proc.run()
    }

    func copyAgentMergePrompt() {
        guard let status = localStatus else { return }
        var lines = [
            "Help me update my local Friday checkout with upstream main and prepare a clean PR.",
            "Repo: \(status.repoPath)",
            "Current branch: \(status.branch) (\(status.aheadCount) ahead, \(status.behindCount) behind \(status.upstreamLabel))",
        ]
        if case .conflicts(let files) = status.mergePreview, !files.isEmpty {
            lines.append("Conflicting files: \(files.joined(separator: ", "))")
        }
        if !status.dirtyFiles.isEmpty {
            lines.append("Uncommitted files: \(status.dirtyFiles.joined(separator: ", "))")
        }
        if !status.upstreamCommits.isEmpty {
            lines.append("Recent upstream main commits:")
            for c in status.upstreamCommits.prefix(5) {
                lines.append("- \(c.sha) \(c.subject)")
            }
        }
        lines.append("Please merge \(status.upstreamRef) safely, resolve any conflicts keeping my changes intact, verify with `swift build --product Friday`, and help me open a PR to \(Self.repoSlug).")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        statusMessage = "Copied merge prompt for your coding agent."
    }

    func checkCLAStatus() async {
        claBusy = true
        claActionMessage = ""
        defer { claBusy = false }

        if claDocument.isEmpty {
            claDocument = Self.loadCLADocument(sourceRepo: build.sourceRepo)
        }

        var username = githubUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        if username.isEmpty, let detected = await Self.detectGitHubUsername() {
            username = detected
            githubUsername = detected
        }
        guard !username.isEmpty else {
            claStatus = .unknown
            return
        }

        if Self.claAllowlist.contains(username.lowercased()) {
            claStatus = .exempt(username)
            return
        }

        claStatus = .checking
        let url = URL(string: "https://raw.githubusercontent.com/\(Self.repoSlug)/cla-signatures/signatures/version1/cla.json")!
        do {
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 {
                let parsed = Self.parseCLASignatures(data: data, username: username)
                if parsed.signed {
                    claStatus = .signed(username: username, prNumber: parsed.prNumber, signedAt: parsed.signedAt)
                    return
                }
            } else if code != 404 {
                claStatus = .error("GitHub returned HTTP \(code) while checking CLA status.")
                return
            }
            let pr = await Self.findOpenPR(by: "--author", value: username)
            claStatus = .notSigned(username: username, openPRNumber: pr?.number, openPRURL: pr?.url)
        } catch {
            claStatus = .error("Could not reach GitHub to check CLA: \(error.localizedDescription)")
        }
    }

    func signCLAOnOpenPR(prNumber: Int) async {
        guard let gh = Self.findGH() else {
            copyCLAPhrase()
            claActionMessage = "GitHub CLI (gh) not found — copied the CLA phrase so you can paste it on PR #\(prNumber)."
            return
        }
        claBusy = true
        defer { claBusy = false }
        let res = await Self.runProcess(gh, ["pr", "comment", String(prNumber), "--repo", Self.repoSlug, "--body", Self.claPhrase])
        if res.succeeded {
            claActionMessage = "Posted CLA signature on PR #\(prNumber). The CLA check will update in a moment."
            try? await Task.sleep(for: .seconds(2))
            await checkCLAStatus()
        } else {
            copyCLAPhrase()
            claActionMessage = "Could not post via gh (\(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))). Copied CLA phrase to clipboard."
        }
    }

    func copyCLAPhrase() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.claPhrase, forType: .string)
        claActionMessage = "Copied CLA signature phrase to clipboard."
    }

    private func notifyReleaseUpdate(_ manifest: ReleaseManifest) {
        let key = "release:\(manifest.build):\(manifest.commit)"
        guard key != lastNotifiedKey else { return }
        lastNotifiedKey = key
        deliverNudge?("Friday \(manifest.version) (build \(manifest.build)) is available. [View update](friday://updates)")
    }

    private func notifyLocalUpdate(_ status: LocalRepoStatus) {
        let key = "local:\(status.upstreamCommit):\(status.behindCount)"
        guard key != lastNotifiedKey else { return }
        lastNotifiedKey = key
        let plural = status.behindCount == 1 ? "commit" : "commits"
        let msg: String
        switch status.mergePreview {
        case .conflicts(let files):
            let fileWord = files.count == 1 ? "file" : "files"
            msg = "main has \(status.behindCount) new \(plural) and clashes with \(files.count) local \(fileWord). [Review & merge](friday://updates)"
        case .clean where status.hasLocalChanges:
            msg = "main has \(status.behindCount) new \(plural) — your local changes merge cleanly. [Merge & PR](friday://updates)"
        default:
            msg = "main has \(status.behindCount) new \(plural) for your local Friday build. [Update](friday://updates)"
        }
        deliverNudge?(msg)
    }

    private func installDestination() -> URL? {
        let currentPath = Bundle.main.bundleURL.standardizedFileURL
        if currentPath.pathExtension == "app" {
            let parent = currentPath.deletingLastPathComponent().path
            if FileManager.default.isWritableFile(atPath: parent) {
                return currentPath
            }
        }
        let apps = URL(fileURLWithPath: "/Applications/Friday.app")
        if FileManager.default.isWritableFile(atPath: "/Applications") {
            return apps
        }
        return nil
    }

    private func downloadAndHash(from url: URL, to destination: URL, expectedSize: Int64) async throws -> String {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw FridayError("Download failed (HTTP \(code)).")
        }
        let total = expectedSize > 0 ? expectedSize : response.expectedContentLength
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        var hasher = SHA256()
        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var received: Int64 = 0
        var lastReported: Double = -1

        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 65_536 {
                try handle.write(contentsOf: buffer)
                hasher.update(data: buffer)
                received += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if total > 0 {
                    let fraction = min(1, Double(received) / Double(total))
                    if fraction - lastReported >= 0.02 {
                        lastReported = fraction
                        phase = .downloading(fraction)
                    }
                }
            }
        }
        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
            hasher.update(data: buffer)
        }
        phase = .downloading(1)
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func fetchManifest(from url: URL) async throws -> ReleaseManifest {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw FridayError("Manifest server returned HTTP \(code).")
        }
        let manifest = try JSONDecoder().decode(ReleaseManifest.self, from: data)
        try Self.verifyManifestSignature(manifest)
        return manifest
    }

    /// AUDIT F1: the manifest's own sha256 only anchors integrity to the manifest, so a forged
    /// manifest with its own hash and URL passes. Verify an Ed25519 signature over the exact
    /// signed message against Config.releasePublicKey. No key configured -> skip (logged).
    static func verifyManifestSignature(_ manifest: ReleaseManifest) throws {
        guard let keyHex = Config.releasePublicKey?.trimmingCharacters(in: .whitespacesAndNewlines), !keyHex.isEmpty else {
            Log.write("updater: no release public key configured, manifest signature unverified")
            return
        }
        guard let keyData = Self.hexData(keyHex), keyData.count == 32,
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else {
            throw FridayError("FridayReleasePublicKey is not a valid 32-byte Ed25519 public key.")
        }
        guard let signature = Data(base64Encoded: manifest.signature) else {
            throw FridayError("Release manifest has no valid Ed25519 signature.")
        }
        let message = Data("\(manifest.url)\n\(manifest.sha256)\n\(manifest.build)".utf8)
        guard publicKey.isValidSignature(signature, for: message) else {
            throw FridayError("Release manifest signature does not verify.")
        }
    }

    private static func hexData(_ hex: String) -> Data? {
        guard hex.count % 2 == 0 else { return nil }
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }

    static func sha256File(at url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func mountDMG(at dmgURL: URL) async throws -> (mountPoint: URL, appURL: URL) {
        let res = await runProcess("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-plist", dmgURL.path])
        guard res.succeeded else {
            throw FridayError("Could not mount update DMG: \(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        guard let data = res.stdout.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mountPath = entities.compactMap({ $0["mount-point"] as? String }).first
        else {
            throw FridayError("Could not determine mounted DMG path.")
        }
        let mountPoint = URL(fileURLWithPath: mountPath, isDirectory: true)
        let direct = mountPoint.appendingPathComponent("Friday.app")
        if FileManager.default.fileExists(atPath: direct.path) {
            return (mountPoint, direct)
        }
        if let items = try? FileManager.default.contentsOfDirectory(at: mountPoint, includingPropertiesForKeys: nil),
           let app = items.first(where: { $0.pathExtension == "app" }) {
            return (mountPoint, app)
        }
        _ = await runProcess("/usr/bin/hdiutil", ["detach", mountPoint.path, "-quiet"])
        throw FridayError("No Friday.app found inside downloaded DMG.")
    }

    static func verifyAppSignature(at appURL: URL, expectedTeamID: String?) async -> Result<String, FridayError> {
        let verify = await runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", appURL.path])
        guard verify.succeeded else {
            return .failure(FridayError("Update signature check failed: \(verify.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"))
        }
        let info = await runProcess("/usr/bin/codesign", ["-dvv", appURL.path])
        let combined = info.stdout + "\n" + info.stderr
        let team = combined.split(separator: "\n")
            .first(where: { $0.hasPrefix("TeamIdentifier=") })
            .map { String($0.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        if let expectedTeamID, !expectedTeamID.isEmpty, team != expectedTeamID {
            return .failure(FridayError("Update signing team '\(team.isEmpty ? "none" : team)' does not match expected '\(expectedTeamID)'."))
        }
        return .success(team)
    }

    static func inspectLocalRepo(
        at repoPath: String,
        builtCommit: String,
        fetch: Bool = true,
        upstreamURL: String = "\(Config.defaultRepoURL).git"
    ) async -> LocalRepoStatus? {
        let check = await runProcess("/usr/bin/git", ["-C", repoPath, "rev-parse", "--is-inside-work-tree"])
        guard check.succeeded else { return nil }

        let branch = (await runProcess("/usr/bin/git", ["-C", repoPath, "branch", "--show-current"])).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let head = (await runProcess("/usr/bin/git", ["-C", repoPath, "rev-parse", "HEAD"])).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !head.isEmpty else { return nil }

        let remotes = Set((await runProcess("/usr/bin/git", ["-C", repoPath, "remote"])).stdout
            .split(whereSeparator: \.isNewline).map(String.init))

        let upstreamRef: String
        let upstreamLabel: String
        if remotes.contains("upstream") {
            if fetch { _ = await runProcess("/usr/bin/git", ["-C", repoPath, "fetch", "upstream", "main"]) }
            upstreamRef = "upstream/main"
            upstreamLabel = "upstream/main"
        } else if remotes.contains("origin") {
            let originURL = (await runProcess("/usr/bin/git", ["-C", repoPath, "remote", "get-url", "origin"])).stdout
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let isFork = originURL.contains("github.com") && !originURL.lowercased().contains(repoSlug.lowercased())
            if isFork {
                if fetch {
                    let fetched = await runProcess("/usr/bin/git", ["-C", repoPath, "fetch", upstreamURL, "refs/heads/main"])
                    if fetched.succeeded {
                        upstreamRef = "FETCH_HEAD"
                        upstreamLabel = "\(repoSlug):main"
                    } else {
                        _ = await runProcess("/usr/bin/git", ["-C", repoPath, "fetch", "origin", "main"])
                        upstreamRef = "origin/main"
                        upstreamLabel = "origin/main"
                    }
                } else {
                    let hasFetch = await runProcess("/usr/bin/git", ["-C", repoPath, "rev-parse", "--verify", "FETCH_HEAD"])
                    upstreamRef = hasFetch.succeeded ? "FETCH_HEAD" : "origin/main"
                    upstreamLabel = hasFetch.succeeded ? "\(repoSlug):main" : "origin/main"
                }
            } else {
                if fetch { _ = await runProcess("/usr/bin/git", ["-C", repoPath, "fetch", "origin", "main"]) }
                upstreamRef = "origin/main"
                upstreamLabel = "origin/main"
            }
        } else {
            return nil
        }

        let upstreamCommit = (await runProcess("/usr/bin/git", ["-C", repoPath, "rev-parse", "--verify", upstreamRef])).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !upstreamCommit.isEmpty else { return nil }

        let countsRaw = (await runProcess("/usr/bin/git", ["-C", repoPath, "rev-list", "--left-right", "--count", "HEAD...\(upstreamRef)"])).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
        let aheadCount = countsRaw.count >= 1 ? (Int(countsRaw[0]) ?? 0) : 0
        let behindCount = countsRaw.count >= 2 ? (Int(countsRaw[1]) ?? 0) : 0

        let statusOut = (await runProcess("/usr/bin/git", ["-C", repoPath, "status", "--porcelain"])).stdout
        let dirtyFiles = statusOut.split(whereSeparator: \.isNewline).map { line -> String in
            let s = String(line)
            return s.count > 3 ? String(s.dropFirst(3)).trimmingCharacters(in: .whitespaces) : s
        }

        let upstreamCommits = behindCount > 0 ? await gitLog(repoPath: repoPath, range: "HEAD..\(upstreamRef)", limit: 8) : []
        let localCommits = aheadCount > 0 ? await gitLog(repoPath: repoPath, range: "\(upstreamRef)..HEAD", limit: 8) : []

        let mergePreview: MergePreview
        if behindCount == 0 {
            mergePreview = .upToDate
        } else {
            let tree = await runProcess("/usr/bin/git", ["-C", repoPath, "merge-tree", "--write-tree", "--name-only", "HEAD", upstreamRef])
            if tree.succeeded {
                mergePreview = .clean
            } else if tree.status == 1 {
                let files = parseMergeTreeConflicts(tree.stdout)
                mergePreview = files.isEmpty ? .unknown(tree.stderr.trimmingCharacters(in: .whitespacesAndNewlines)) : .conflicts(files)
            } else {
                mergePreview = .unknown(tree.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        let openPR = (aheadCount > 0 && !branch.isEmpty && branch != "main")
            ? await findOpenPR(by: "--head", value: branch)
            : nil

        return LocalRepoStatus(
            repoPath: repoPath,
            branch: branch.isEmpty ? "HEAD" : branch,
            upstreamLabel: upstreamLabel,
            upstreamRef: upstreamRef,
            headCommit: head,
            upstreamCommit: upstreamCommit,
            behindCount: behindCount,
            aheadCount: aheadCount,
            dirtyFiles: dirtyFiles,
            upstreamCommits: upstreamCommits,
            localCommits: localCommits,
            mergePreview: mergePreview,
            openPRNumber: openPR?.number,
            openPRURL: openPR?.url,
            builtCommitDiffers: !builtCommit.isEmpty && head != builtCommit
        )
    }

    static func parseMergeTreeConflicts(_ stdout: String) -> [String] {
        let lines = stdout.components(separatedBy: .newlines)
        guard lines.count > 1 else { return [] }
        var files: [String] = []
        for line in lines.dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { break }
            if trimmed.hasPrefix("CONFLICT") || trimmed.hasPrefix("Auto-merging") { break }
            files.append(trimmed)
        }
        return files
    }

    static func mergeUpstream(at repoPath: String, upstreamRef: String, branchPrefix: String = "friday-local") async -> Result<MergeOutcome, FridayError> {
        let preview = await runProcess("/usr/bin/git", ["-C", repoPath, "merge-tree", "--write-tree", "--name-only", "HEAD", upstreamRef])
        if !preview.succeeded {
            let conflicts = parseMergeTreeConflicts(preview.stdout)
            if !conflicts.isEmpty {
                return .failure(FridayError("Conflicts in \(conflicts.joined(separator: ", "))."))
            }
            return .failure(FridayError("Cannot preview merge cleanly: \(preview.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"))
        }

        var branch = (await runProcess("/usr/bin/git", ["-C", repoPath, "branch", "--show-current"])).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let dirty = !(await runProcess("/usr/bin/git", ["-C", repoPath, "status", "--porcelain"])).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let aheadRaw = (await runProcess("/usr/bin/git", ["-C", repoPath, "rev-list", "--count", "\(upstreamRef)..HEAD"])).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ahead = Int(aheadRaw) ?? 0

        var createdBranch = false
        if branch == "main", ahead > 0 || dirty {
            let target = "\(branchPrefix)-\(branchStamp())"
            let sw = await runProcess("/usr/bin/git", ["-C", repoPath, "checkout", "-b", target])
            guard sw.succeeded else {
                return .failure(FridayError("Could not create local branch: \(sw.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"))
            }
            branch = target
            createdBranch = true
        }

        var stashed = false
        if dirty {
            let st = await runProcess("/usr/bin/git", ["-C", repoPath, "stash", "push", "-u", "-m", "friday-auto-update"])
            guard st.succeeded else {
                return .failure(FridayError("Could not stash local edits: \(st.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"))
            }
            stashed = true
        }

        let merge = await runProcess("/usr/bin/git", ["-C", repoPath, "merge", "--no-edit", upstreamRef])
        guard merge.succeeded else {
            _ = await runProcess("/usr/bin/git", ["-C", repoPath, "merge", "--abort"])
            var note = ""
            if stashed {
                let pop = await runProcess("/usr/bin/git", ["-C", repoPath, "stash", "pop"])
                if !pop.succeeded { note = " Local edits remain saved in git stash." }
            }
            return .failure(FridayError("Merge failed: \(merge.stderr.trimmingCharacters(in: .whitespacesAndNewlines))\(note)"))
        }

        var stashConflict = false
        if stashed {
            let pop = await runProcess("/usr/bin/git", ["-C", repoPath, "stash", "pop"])
            if !pop.succeeded { stashConflict = true }
        }

        let newHead = (await runProcess("/usr/bin/git", ["-C", repoPath, "rev-parse", "HEAD"])).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return .success(MergeOutcome(
            branch: branch,
            createdBranch: createdBranch,
            stashedAndRestored: stashed && !stashConflict,
            stashConflict: stashConflict,
            mergedCommit: newHead
        ))
    }

    static func prCompareURL(repoURL: String, originURL: String, branch: String) -> URL? {
        let base = repoURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedBranch = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch
        if let owner = githubOwner(from: originURL), owner.lowercased() != "kristianvast" {
            let encodedOwner = owner.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? owner
            return URL(string: "\(base)/compare/main...\(encodedOwner):\(encodedBranch)?expand=1")
        }
        return URL(string: "\(base)/compare/main...\(encodedBranch)?expand=1")
    }

    static func githubOwner(from remoteURL: String) -> String? {
        let trimmed = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = trimmed.range(of: "github.com:") ?? trimmed.range(of: "github.com/") else {
            return nil
        }
        return trimmed[range.upperBound...].split(separator: "/").first.map(String.init)
    }

    static func parseCLASignatures(data: Data, username: String) -> (signed: Bool, prNumber: Int?, signedAt: String?) {
        guard let root = decodeJSON(data),
              let list = root["signedContributors"] as? [JSON]
        else { return (false, nil, nil) }
        let target = username.lowercased()
        for entry in list {
            if let name = entry["name"] as? String, name.lowercased() == target {
                let pr = entry["pullRequestNo"] as? Int
                let date = entry["created_at"] as? String
                return (true, pr, date)
            }
        }
        return (false, nil, nil)
    }

    static func loadCLADocument(sourceRepo: String?) -> String {
        if let bundled = Bundle.main.url(forResource: "CLA", withExtension: "md"),
           let text = try? String(contentsOf: bundled, encoding: .utf8), !text.isEmpty {
            return text
        }
        if let repo = sourceRepo {
            let file = URL(fileURLWithPath: repo).appendingPathComponent("CLA.md")
            if let text = try? String(contentsOf: file, encoding: .utf8), !text.isEmpty {
                return text
            }
        }
        return ""
    }

    private static func gitLog(repoPath: String, range: String, limit: Int) async -> [CommitSummary] {
        let res = await runProcess("/usr/bin/git", ["-C", repoPath, "log", "--format=%h\t%s", "-n", String(limit), range])
        guard res.succeeded else { return [] }
        return res.stdout.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            return CommitSummary(sha: String(parts[0]), subject: String(parts[1]))
        }
    }

    private static func findGH() -> String? {
        for path in ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"] {
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    private static func detectGitHubUsername() async -> String? {
        if let gh = findGH() {
            let res = await runProcess(gh, ["api", "user", "--jq", ".login"])
            let login = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if res.succeeded, !login.isEmpty { return login }
        }
        return nil
    }

    private static func findOpenPR(by flag: String, value: String) async -> (number: Int, url: String)? {
        guard let gh = findGH() else { return nil }
        let res = await runProcess(gh, ["pr", "list", "--repo", repoSlug, flag, value, "--state", "open", "--json", "number,url", "--limit", "1"])
        guard res.succeeded, let data = res.stdout.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [JSON],
              let first = list.first,
              let number = first["number"] as? Int,
              let url = first["url"] as? String
        else { return nil }
        return (number, url)
    }

    private static func branchStamp() -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmm"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        return fmt.string(from: Date())
    }

    static func runProcess(_ executable: String, _ args: [String], cwd: String? = nil, env: [String: String]? = nil, timeout: Double = 45,
                           input: Data? = nil) async -> ProcessResult {
        await Task.detached(priority: .utility) {
            runSync(executable, args, cwd: cwd, env: env, timeout: timeout, input: input)
        }.value
    }

    nonisolated private static func runSync(_ executable: String, _ args: [String], cwd: String? = nil, env: [String: String]? = nil,
                                            timeout: Double = 45, input: Data? = nil) -> ProcessResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        if let cwd { proc.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        if let env { proc.environment = env }
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        let stdin: FileHandle
        if let input {
            let fm = FileManager.default
            let url = fm.temporaryDirectory.appendingPathComponent("friday-stdin-\(UUID())")
            defer { try? fm.removeItem(at: url) }
            guard fm.createFile(atPath: url.path, contents: input, attributes: [.posixPermissions: 0o600]),
                  let handle = try? FileHandle(forReadingFrom: url) else {
                return ProcessResult(status: 1, stdout: "", stderr: "Could not prepare command input.")
            }
            stdin = handle
        } else {
            stdin = FileHandle.nullDevice
        }
        defer { if input != nil { try? stdin.close() } }
        proc.standardInput = stdin
        do {
            try proc.run()
        } catch {
            return ProcessResult(status: 127, stdout: "", stderr: error.localizedDescription)
        }
        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let flagLock = NSLock()
        var didTimeout = false
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + timeout)
        timer.setEventHandler {
            flagLock.lock()
            didTimeout = true
            flagLock.unlock()
            if proc.isRunning { proc.terminate() }
        }
        timer.resume()
        proc.waitUntilExit()
        timer.cancel()
        group.wait()
        flagLock.lock()
        let timedOut = didTimeout
        flagLock.unlock()
        let stdout = String(data: outData, encoding: .utf8) ?? ""
        var stderr = String(data: errData, encoding: .utf8) ?? ""
        if timedOut {
            let note = "Command timed out after \(Int(timeout))s."
            stderr = stderr.isEmpty ? note : "\(stderr)\n\(note)"
        }
        return ProcessResult(
            status: timedOut ? 124 : proc.terminationStatus,
            stdout: stdout,
            stderr: stderr
        )
    }

    static func selftest() async -> Bool {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("friday-updater-selftest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            print("updater selftest: temp dir failed: \(error)")
            return false
        }

        let current = BuildInfo(version: "0.2.0", build: 100, channel: .release, commit: "aaaa111", branch: "main", dirtyAtBuild: false, sourceRepo: nil)
        let newer = ReleaseManifest(version: "0.2.0", build: 101, commit: "bbbb222", shortCommit: "bbbb222", publishedAt: "2026-11-30T00:00:00Z", url: "https://friday.vastveit.dev/download/Friday.dmg", sha256: "abc", size: 10, minMacOS: "14.0", notes: ["Fix thing"], signature: "")
        let same = ReleaseManifest(version: "0.2.0", build: 100, commit: "aaaa111", shortCommit: "aaaa111", publishedAt: "2026-11-30T00:00:00Z", url: "https://friday.vastveit.dev/download/Friday.dmg", sha256: "abc", size: 10, minMacOS: "14.0", notes: [], signature: "")
        guard newer.isNewer(than: current), !same.isNewer(than: current) else {
            print("updater selftest: version comparison failed")
            return false
        }

        let payloadURL = root.appendingPathComponent("sample.bin")
        try? Data("friday-update-payload".utf8).write(to: payloadURL)
        let expectedHash = "9c3a500265e7c907b3a948a4f1b4c2d1"
        guard let actualHash = try? sha256File(at: payloadURL), actualHash.count == 64, actualHash != expectedHash else {
            print("updater selftest: sha256 failed")
            return false
        }
        let tamperedURL = root.appendingPathComponent("tampered.bin")
        try? Data("friday-update-payload!".utf8).write(to: tamperedURL)
        guard let tamperedHash = try? sha256File(at: tamperedURL), tamperedHash != actualHash else {
            print("updater selftest: tampered sha256 check failed")
            return false
        }

        let claFixture = Data("""
        {"signedContributors":[{"name":"AliceDev","id":42,"pullRequestNo":17,"created_at":"2026-11-29T10:00:00Z"}]}
        """.utf8)
        let signed = parseCLASignatures(data: claFixture, username: "alicedev")
        let unsigned = parseCLASignatures(data: claFixture, username: "bobdev")
        guard signed.signed, signed.prNumber == 17, !unsigned.signed else {
            print("updater selftest: CLA parser failed")
            return false
        }

        let directURL = prCompareURL(repoURL: "https://github.com/kristianvast/friday", originURL: "https://github.com/kristianvast/friday.git", branch: "feat/updater")
        let forkURL = prCompareURL(repoURL: "https://github.com/kristianvast/friday", originURL: "git@github.com:alicedev/friday.git", branch: "feat/updater")
        guard directURL?.absoluteString == "https://github.com/kristianvast/friday/compare/main...feat/updater?expand=1",
              forkURL?.absoluteString == "https://github.com/kristianvast/friday/compare/main...alicedev:feat/updater?expand=1"
        else {
            print("updater selftest: PR compare URL failed: \(directURL?.absoluteString ?? "nil") / \(forkURL?.absoluteString ?? "nil")")
            return false
        }

        let gitEnv = ProcessInfo.processInfo.environment.merging([
            "GIT_AUTHOR_NAME": "Friday Test",
            "GIT_AUTHOR_EMAIL": "test@friday.local",
            "GIT_COMMITTER_NAME": "Friday Test",
            "GIT_COMMITTER_EMAIL": "test@friday.local",
        ]) { _, new in new }

        let bare = root.appendingPathComponent("upstream.git")
        let seed = root.appendingPathComponent("seed")
        let local = root.appendingPathComponent("local")

        func git(_ dir: URL, _ args: String...) async -> Bool {
            let res = await runProcess("/usr/bin/git", ["-C", dir.path] + args, env: gitEnv)
            if !res.succeeded { print("git failed (\(args.joined(separator: " "))): \(res.stderr)") }
            return res.succeeded
        }

        try? FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: seed, withIntermediateDirectories: true)
        guard await git(bare, "init", "--bare", "-b", "main"),
              await git(seed, "init", "-b", "main"),
              await git(seed, "remote", "add", "origin", bare.path)
        else { return false }

        try? Data("base\n".utf8).write(to: seed.appendingPathComponent("shared.txt"))
        guard await git(seed, "add", "shared.txt"),
              await git(seed, "commit", "-m", "initial"),
              await git(seed, "push", "-u", "origin", "main")
        else { return false }

        let cloneRes = await runProcess("/usr/bin/git", ["clone", bare.path, local.path], env: gitEnv)
        guard cloneRes.succeeded else { return false }

        try? Data("local change\n".utf8).write(to: local.appendingPathComponent("local.txt"))
        guard await git(local, "add", "local.txt"),
              await git(local, "commit", "-m", "local feature")
        else { return false }
        try? Data("uncommitted note\n".utf8).write(to: local.appendingPathComponent("wip.txt"))

        try? Data("upstream change\n".utf8).write(to: seed.appendingPathComponent("upstream.txt"))
        guard await git(seed, "add", "upstream.txt"),
              await git(seed, "commit", "-m", "upstream feature"),
              await git(seed, "push", "origin", "main")
        else { return false }

        guard let cleanStatus = await inspectLocalRepo(at: local.path, builtCommit: "", fetch: true),
              cleanStatus.aheadCount == 1,
              cleanStatus.behindCount == 1,
              cleanStatus.dirtyFiles.contains("wip.txt"),
              cleanStatus.mergePreview == .clean
        else {
            print("updater selftest: clean inspect failed")
            return false
        }

        let mergeRes = await mergeUpstream(at: local.path, upstreamRef: cleanStatus.upstreamRef)
        guard case .success(let merged) = mergeRes,
              merged.createdBranch,
              merged.stashedAndRestored,
              !merged.stashConflict,
              FileManager.default.fileExists(atPath: local.appendingPathComponent("upstream.txt").path),
              FileManager.default.fileExists(atPath: local.appendingPathComponent("local.txt").path),
              FileManager.default.fileExists(atPath: local.appendingPathComponent("wip.txt").path)
        else {
            print("updater selftest: clean merge + stash restore failed: \(mergeRes)")
            return false
        }

        try? Data("local version\n".utf8).write(to: local.appendingPathComponent("shared.txt"))
        guard await git(local, "add", "shared.txt"),
              await git(local, "commit", "-m", "local shared edit")
        else { return false }

        try? Data("upstream version\n".utf8).write(to: seed.appendingPathComponent("shared.txt"))
        guard await git(seed, "add", "shared.txt"),
              await git(seed, "commit", "-m", "upstream shared edit"),
              await git(seed, "push", "origin", "main")
        else { return false }

        guard let conflictStatus = await inspectLocalRepo(at: local.path, builtCommit: "", fetch: true),
              case .conflicts(let files) = conflictStatus.mergePreview,
              files == ["shared.txt"]
        else {
            print("updater selftest: conflict detection failed")
            return false
        }
        let sharedAfter = (try? String(contentsOf: local.appendingPathComponent("shared.txt"), encoding: .utf8)) ?? ""
        guard sharedAfter == "local version\n" else {
            print("updater selftest: conflict preview mutated working tree")
            return false
        }

        if let testURLString = Env.testUpdateURL,
           let testURL = Config.validServiceURL(testURLString) {
            do {
                let fetched = try await fetchManifest(from: testURL)
                guard fetched.build > 0, !fetched.sha256.isEmpty else {
                    print("updater selftest: live manifest empty")
                    return false
                }
                if let dmgURL = Config.validServiceURL(fetched.url) {
                    let dmgDest = root.appendingPathComponent("fetched.dmg")
                    let (data, resp) = try await URLSession.shared.data(from: dmgURL)
                    guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                        print("updater selftest: live DMG download failed")
                        return false
                    }
                    try data.write(to: dmgDest)
                    let hash = try sha256File(at: dmgDest)
                    guard hash.lowercased() == fetched.sha256.lowercased() else {
                        print("updater selftest: live DMG hash mismatch \(hash) != \(fetched.sha256)")
                        return false
                    }
                    let mounted = try await mountDMG(at: dmgDest)
                    defer { _ = runSync("/usr/bin/hdiutil", ["detach", mounted.mountPoint.path, "-quiet"]) }
                    let expectedTeam = Env.testTeamID
                    let sig = await verifyAppSignature(at: mounted.appURL, expectedTeamID: expectedTeam)
                    if case .failure(let err) = sig {
                        print("updater selftest: live DMG signature check failed: \(err.localizedDescription)")
                        return false
                    }
                }
            } catch {
                print("updater selftest: live URL check failed: \(error.localizedDescription)")
                return false
            }
        }

        return true
    }
}
