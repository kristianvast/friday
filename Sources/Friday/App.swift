import AppKit
import Carbon
import Combine
import FridayChat
import FridayUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let agent = Agent(headless: false)
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var watches: Set<AnyCancellable> = []
    private var fullScreenWatch: [NSObjectProtocol] = []
    private var fullScreenScreenWatch: NSObjectProtocol?
    private var fullScreenRetry: Timer?
    private var hidesDuringVideo = true
    private var lastFullScreenApps: Set<String>?
    private var fullScreenTransitionNonce = 0
    private var launchedAtLogin = false
    private var registered: Set<Permissions.Kind> = []
    private var quitConfirmed = false
    private var menuPublisher: Timer?
    private var publishedMenu = Data()

    func applicationWillFinishLaunching(_ notification: Notification) {
        let launch = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = launch?.eventID == AEEventID(kAEOpenApplication)
            && launch?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !Onboarding.shared.isNeeded { FridayAgents.openApp() }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme == "friday", url.host == "restart" { restart() }
            else if url.scheme == "friday", url.host == "updates" || url.host == "update" { openUpdates() }
            else if url.scheme == "friday", url.host == "menu",
                    let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "item" })?.value {
                performMenuItem(id)
            }
            else if Account.shared.handle(url: url) { agent.stopEverything() }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !quitConfirmed, FridayAgents.runningApp != nil else { return .terminateNow }
        Task { @MainActor in
            let running = await Subagents.shared.runningAgentThreads()
            NSApp.reply(toApplicationShouldTerminate: running == 0 || confirmStopping(running, action: "Quit"))
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.write("app: quitting")
        FridayAgents.runningApp?.terminate()
        try? FileManager.default.removeItem(at: FridayAgents.menuFile)
        Chat.shared.consolidateCurrent()
        Memory.shared.flushGit()
        AgentBridge.shared.stop()
        IdleMonitor.shared.stop()
        Connections.shared.shutdown()
        Plugins.shared.shutdown()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.installMainMenu(quitTarget: self)
        IslandController.shared.install(state: agent.state)
        AgentZooController.shared.install(state: agent.state)
        DispatchQueue.main.async { InkOverlay.shared.prewarm() }
        Provider.shared.$endpoint.map { $0?.owner }.removeDuplicates().dropFirst().sink { [weak self] _ in
            if self?.agent.isActive == true { self?.agent.stopEverything() }
        }.store(in: &watches)

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        for (name, open) in [(NSWorkspace.didLaunchApplicationNotification, true), (NSWorkspace.didTerminateApplicationNotification, false)] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == FridayAgents.bundleID else { return }
                MainActor.assumeIsolated { self?.chatChanged(open: open) }
            }
        }
        FridayAgents.applyStagedUpdateIfNeeded()
        chatChanged(open: FridayAgents.runningApp != nil)
        agent.state.$phase.sink { [weak self] phase in
            self?.statusItem.button?.image = Self.eyes(awake: phase != .idle)
            Plugins.shared.notifyEvent("voice_state", payload: ["active": phase != .idle || Meeting.shared.isRecording, "phase": "\(phase)"])
        }.store(in: &watches)

        TalkKey.install(ready: {
                            if !Computer.isTrusted { Task { await Permissions.shared.failed(.accessibility) } }
                            return Computer.isTrusted
                        },
                        active: { [weak self] in self?.agent.isActive ?? false },
                        stop: { [weak self] in self?.agent.stopEverything() },
                        pressed: { [weak self] in self?.agent.talkKeyDown() },
                        released: { [weak self] held in self?.agent.talkKeyUp(held: held) },
                        cancelled: { [weak self] in self?.agent.talkKeyCancelled() },
                        toggled: { [weak self] in self?.agent.toggle() },
                        doubleTapControl: { [weak self] in
                            guard let self else { return }
                            if Onboarding.shared.isNeeded {
                                if FridayOnboardingCoordinator.shared.state.stage == .tutorial(.textMode) {
                                    FridayOnboardingCoordinator.shared.state.triggerTextModeDoubleTap()
                                }
                                return
                            }
                            self.perform(.chat)
                        })

        if Account.shared.isSignedIn { CloudCoding.start() }
        do { try MCPRegistration.registerAll() } catch { Log.write("mcp registration: \(error.localizedDescription)") }
        Skills.shared.$enabledIDs
            .map { $0.contains("claude-code") }
            .removeDuplicates()
            .sink { MCPRegistration.syncClaudeConnector(enabled: $0) }
            .store(in: &watches)
        Connections.shared.start()
        AgentBridge.shared.mirror = { Subagents.shared.mirror($0) }
        AgentBridge.shared.start(state: agent.state)
        onDefault({ Config.agentBridgeEnabled }) { AgentBridge.shared.listen($0) }
        AgentBridge.shared.$sessions
            .receive(on: RunLoop.main)
            .sink { Subagents.shared.syncWorkingSessions($0) }
            .store(in: &watches)
        Subagents.shared.onProblem = { [agent] in agent.notify($0) }
        FridayAgents.moveOldHome()
        Subagents.shared.start()
        Task { await Subagents.shared.watchReads() }
        Capture.shared.start()
        FieldFace.shared.start(state: agent.state)
        CloudContext.shared.start()
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in
            Task {
                await Chronicle.tick()
                _ = await Memory.shared.dream()
            }
        }.fire()
        let state = agent.state
        Proactive.shared.start(deliver: { state.nudge = $0 })
        Meeting.shared.start(state: state)
        Plugins.shared.start(deliver: { state.nudge = $0 })
        KeysBridge.shared.refreshIfLoaded()
        PokeyBridge.shared.refreshIfLoaded()
        NotchWidgetBridge.shared.refreshIfLoaded()
        state.performNotchWidgetAction = { action, payload in
            var full = payload
            full["action"] = action
            Plugins.shared.notifyEvent("notch_action", payload: full)
        }
        Updater.shared.start { [weak self] message in
            guard let self, !Onboarding.shared.isNeeded, !self.agent.isActive else { return }
            if state.nudge.isEmpty { state.nudge = message }
        }
        onDefault({ FaceSettings.hidesDuringVideo }) { [weak self] in self?.watchFullScreen($0) }
        state.perform = { [weak self] action in self?.perform(action) }
        state.saveDropped = { [weak state] url in
            state?.nudge = "Saving \(url.isFileURL ? url.lastPathComponent : url.host() ?? "link")…"
            Task { @MainActor in
                let result = await Saved.save(url.isFileURL ? url.path : url.absoluteString)
                state?.nudge = (result["saved"] as? String).map { "Saved: \($0)" } ?? (result["error"] as? String ?? "Could not save that")
            }
        }
        state.sendChat = { [weak state] text in
            if let kind = state?.dropChatKind {
                Subagents.shared.direct(text, casual: kind == .casual, folder: state?.dropProjectPath)
            } else {
                Chat.shared.send(text, fromIsland: true)
            }
        }
        state.sendChatMessage = { [weak state] text, images, files in
            if let kind = state?.dropChatKind {
                Subagents.shared.direct(text, casual: kind == .casual, folder: state?.dropProjectPath, images: images, files: files)
            } else {
                Chat.shared.send(text, images: images, files: files, fromIsland: true)
            }
        }
        state.captureScreenshot = { [weak state] in
            do {
                return try await Screen.capture(maxWidth: 1920, quality: 0.8)
            } catch {
                state?.nudge = "Could not take a screenshot: \(error.localizedDescription)"
                return nil
            }
        }
        state.refreshProjects = { [weak state] in
            Task { @MainActor in state?.projects = (try? await Subagents.shared.projects().get()) ?? [] }
        }
        state.refreshProjects()
        state.createProject = { [weak state] name in
            Task { @MainActor in
                switch await Subagents.shared.createProject(named: name) {
                case .success(let folder):
                    state?.projects = (try? await Subagents.shared.projects().get()) ?? []
                    state?.pickProject(folder)
                case .failure(let error):
                    state?.nudge = error.message
                }
            }
        }
        state.newChat = { Chat.shared.newChat() }
        state.openChatWindow = { FridayAgents.openApp() }
        let engine = Chat.shared.engine
        engine.onQuestionPresented = { pending in
            AgentBridge.shared.mirrorChatQuestion(pending)
        }
        engine.$pendingQuestion
            .receive(on: RunLoop.main)
            .sink { pending in
                if pending == nil {
                    for item in state.prompts where item.kind == .fridayQuestion {
                        AgentBridge.shared.clearChatQuestion(id: item.id)
                    }
                }
            }
            .store(in: &watches)
        engine.objectWillChange.receive(on: RunLoop.main).sink {
            let lines: [ChatLine] = engine.chat.messages.compactMap { message in
                guard !message.text.isEmpty || !message.images.isEmpty || !message.files.isEmpty,
                      let id = UUID(uuidString: message.id) else { return nil }
                return ChatLine(id: id, fromUser: message.role == .user, text: message.text, images: message.images, files: message.files)
            }
            if state.chat != lines { state.chat = lines }
            let writing = engine.chat.messages.last { $0.id == engine.replyID }?.text.isEmpty == false
            state.chatReplying = engine.replying
            state.chatStreaming = engine.replying && writing && engine.action.isEmpty
            state.chatAction = engine.action
        }.store(in: &watches)
        Onboarding.shared.start(
            state: agent.state,
            signIn: { Account.shared.signIn() },
            isSignedIn: { Account.shared.isSignedIn },
            endConversation: { [weak self] in self?.agent.end(because: "the onboarding step finished") },
            startVoice: { [weak self] prompt in self?.agent.startOnboardingVoice(prompt: prompt) },
            speakPrompt: { [weak self] prompt in self?.agent.speakOnboardingPrompt(prompt) }
        )
        #if DEBUG
        if Env.onboardingVoiceQA {
            agent.startOnboardingVoice(prompt: "[App] Greet the user in one short sentence for the Friday onboarding live voice check.")
        }
        #endif
        LaunchAtLogin.syncOnLaunch()
        Log.write("app: launched\(launchedAtLogin ? " at login" : "")\(Config.ready ? "" : ", not configured")")
        Permissions.shared.changed = { [weak self] in self?.permission($0, $1) }
        Task { await Permissions.shared.refresh() }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                await Permissions.shared.refresh()
            }
        }
    }

    private func onDefault<Value: Equatable>(_ read: @escaping () -> Value, _ apply: @escaping @MainActor (Value) -> Void) {
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in read() }
            .prepend(read())
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { value in MainActor.assumeIsolated { apply(value) } }
            .store(in: &watches)
    }

    private func watchFullScreen(_ on: Bool) {
        hidesDuringVideo = on
        if fullScreenWatch.isEmpty {
            let workspaceCenter = NSWorkspace.shared.notificationCenter
            let scheduleCheck: @MainActor () -> Void = { [weak self] in
                self?.checkFullScreen(initial: false)
                self?.fullScreenRetry?.invalidate()
                self?.fullScreenRetry = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { _ in
                    MainActor.assumeIsolated { self?.checkFullScreen(initial: false) }
                }
            }
            fullScreenWatch = [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification].map {
                workspaceCenter.addObserver(forName: $0, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { scheduleCheck() }
                }
            }
            fullScreenScreenWatch = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated { scheduleCheck() }
            }
            checkFullScreen(initial: true)
        } else {
            checkFullScreen(initial: false)
        }
    }

    private func checkFullScreen(initial: Bool) {
        let current = Screen.fullScreenState()
        let videoHidden: Set<String> = hidesDuringVideo ? current.video : []
        applyFullScreenVideoScreens(videoHidden)

        defer { lastFullScreenApps = current.apps }
        guard !initial, let previous = lastFullScreenApps else { return }
        let changed = current.apps.symmetricDifference(previous).subtracting(videoHidden)
        guard !changed.isEmpty else { return }
        fullScreenTransitionNonce += 1
        let transition = FullScreenTransition(screenIDs: changed, nonce: fullScreenTransitionNonce)
        agent.state.fullScreenTransition = transition
        Subagents.shared.fullScreenTransition = transition
    }

    private func applyFullScreenVideoScreens(_ ids: Set<String>) {
        if agent.state.fullScreenScreenIDs != ids { agent.state.fullScreenScreenIDs = ids }
        Subagents.shared.fullScreenScreenIDs = ids
    }

    private static func eyes(awake: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: true) { _ in
            let frame = NSBezierPath(roundedRect: NSRect(x: 1, y: 1.7, width: 18, height: 12.6), xRadius: 4.25, yRadius: 4.25)
            let eyes = NSBezierPath()
            for eye in [NSRect(x: 6.1, y: 5.1, width: 2.8, height: 5.8), NSRect(x: 11.2, y: 4.5, width: 2.8, height: 5.6)] {
                eyes.appendRoundedRect(eye, xRadius: 1.4, yRadius: 1.4)
            }
            if awake {
                frame.append(eyes)
                frame.windingRule = .evenOdd
                frame.fill()
            } else {
                frame.lineWidth = 1.2
                frame.stroke()
                eyes.fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Friday"
        return image
    }

    private static func warning(_ kind: Permissions.Kind) -> String {
        let lead: String
        switch kind {
        case .microphone: lead = "I can't hear you: Microphone is off for Friday."
        case .screen: lead = "I can't see your screen: Screen Recording is off for Friday."
        case .accessibility: lead = "I need Accessibility to tell the Right Option (⌥) key from shortcuts and to use your apps, so the key is off."
        }
        return "\(lead) If Friday is already switched on there, remove her with − and add her again. [Open \(kind.title) settings](\(kind.settings.absoluteString))"
    }

    private static let restartNote = "Screen Recording is on. Restart Friday so she can see your screen. [Restart Friday](friday://restart)"
    private static let autoRestartKey = "friday.lastAutoRestartAt"
    private static let autoRestartCooldown: TimeInterval = 60

    static func shouldAutoRestart(now: Date = Date(), lastRestart: Date?) -> Bool {
        guard let lastRestart else { return true }
        return now.timeIntervalSince(lastRestart) >= autoRestartCooldown
    }

    private func permission(_ kind: Permissions.Kind, _ state: Permissions.State) {
        Log.write("permissions: \(kind.rawValue) \(state.rawValue)")
        switch state {
        case .granted:
            if [Self.warning(kind), Self.restartNote].contains(agent.state.nudge) { agent.state.nudge = "" }
        case .restart:
            guard !Onboarding.shared.isNeeded else { return }
            let last = UserDefaults.standard.object(forKey: Self.autoRestartKey) as? Date
            if !agent.isActive, Self.shouldAutoRestart(lastRestart: last) {
                UserDefaults.standard.set(Date(), forKey: Self.autoRestartKey)
                restart(unattended: true)
            } else {
                agent.state.nudge = Self.restartNote
            }
        case .missing:
            guard !Onboarding.shared.isNeeded else { return }
            if registered.insert(kind).inserted { Permissions.shared.register(kind) }
            agent.state.nudge = Self.warning(kind)
        }
    }

    private func restart(unattended: Bool = false) {
        Task { @MainActor in
            let running = await Subagents.shared.runningAgentThreads()
            if running > 0 {
                if unattended { agent.state.nudge = Self.restartNote; return }
                guard confirmStopping(running, action: "Restart") else { return }
            }
            Log.write("app: restarting")
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.environment = FridayAgents.environment
            let wait = "n=0; while kill -0 \(getpid()) 2>/dev/null; do n=$((n+1)); [ $n -gt 25 ] && kill -9 \(getpid()); sleep 0.2; done; sleep 0.3"
            let swap = "if [ -d \"$3/Contents\" ]; then rm -rf \"$1.old\"; [ -e \"$1\" ] && mv \"$1\" \"$1.old\"; if mv \"$3\" \"$1\"; then rm -rf \"$1.old\" \"$4\"; else [ -e \"$1.old\" ] && mv \"$1.old\" \"$1\"; fi; fi"
            var script = wait
            // Friday's launch reads the project list, which takes the chat's data lock while no chat server runs, so the chat comes back first.
            if let chat = FridayAgents.runningApp {
                script += "; n=0; while { kill -0 \(chat.processIdentifier) 2>/dev/null || pgrep -f \"^($1|$4)/Contents/\" >/dev/null 2>&1; } && [ $n -lt 50 ]; do n=$((n+1)); sleep 0.2; done; \(swap); open -g -a \"$1\"; n=0; until [ -f \"$2\" ] || [ $n -ge 100 ]; do n=$((n+1)); sleep 0.2; done"
            } else {
                script += "; \(swap)"
            }
            script += "; open -n \"$0\" || { sleep 1; open -n \"$0\"; }"
            let serverRecord = (Config.agentsHome as NSString).expandingTildeInPath + "/userdata/server-runtime.json"
            relaunch.arguments = ["-c", script, Bundle.main.bundlePath, FridayAgents.primaryApp, serverRecord, FridayAgents.stagedApp, FridayAgents.legacyApp]
            do { try relaunch.run() } catch { Log.write("app: restart failed: \(error.localizedDescription)"); return }
            quitConfirmed = true
            NSApp.terminate(nil)
        }
    }

    private func confirmStopping(_ running: Int, action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = running == 1 ? "An agent is still working" : "\(running) agents are still working"
        alert.informativeText = "Friday Chat quits with Friday, which stops them. Their threads are kept."
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func chatChanged(open: Bool) {
        NSApp.setActivationPolicy(FridayAgents.dockPolicy(chatOpen: open))
        menuPublisher?.invalidate()
        menuPublisher = nil
        publishedMenu = Data()
        guard open else {
            try? FileManager.default.removeItem(at: FridayAgents.menuFile)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                FridayAgents.applyStagedUpdateIfNeeded()
            }
            return
        }
        menuPublisher = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishMenu() }
        }
        menuPublisher?.fire()
    }

    private func publishMenu() {
        let menu = NSMenu()
        fill(menu, dock: true)
        let items: [JSON] = menu.items.map { item in
            item.isSeparatorItem ? ["separator": true] : [
                "id": item.identifier?.rawValue ?? "",
                "title": item.title,
                "checked": item.state == .on,
                "enabled": item.isEnabled && item.action != nil,
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: items, options: .sortedKeys), data != publishedMenu else { return }
        do {
            try data.write(to: FridayAgents.menuFile, options: .atomic)
            publishedMenu = data
        } catch {
            Log.write("dock menu: writing \(FridayAgents.menuFile.path) failed: \(error.localizedDescription)")
        }
    }

    private func performMenuItem(_ id: String) {
        let menu = NSMenu()
        fill(menu, dock: true)
        guard let item = menu.items.first(where: { $0.identifier?.rawValue == id }), item.isEnabled, let action = item.action else { return }
        NSApp.sendAction(action, to: item.target, from: item)
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        Task { await Permissions.shared.refresh() }
        let menu = NSMenu()
        fill(menu, dock: true)
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        Task { await Permissions.shared.refresh() }
        fill(menu, dock: false)
    }

    private func fill(_ menu: NSMenu, dock: Bool) {
        menu.removeAllItems()
        if agent.state.phase == .error {
            let error = item(agent.state.errorText, symbol: "exclamationmark.triangle", nil)
            error.isEnabled = false
            menu.addItem(error)
            menu.addItem(.separator())
        }
        menu.addItem(item(agent.isActive ? "End Conversation" : "Talk to Friday", symbol: "waveform", #selector(toggleConversation)))
        menu.addItem(item("Chat", symbol: "bubble.left", #selector(openChat)))
        menu.addItem(item("Dashboard", symbol: "square.grid.2x2", #selector(openDashboard), key: ",", modifiers: [.command]))
        menu.addItem(item("Run Onboarding", symbol: "play.circle", #selector(runOnboarding)))
        menu.addItem(.separator())
        let wakeWord = item("Listen for “\(Config.wakePhrase)”", symbol: "ear", #selector(toggleWakeWord))
        wakeWord.state = Config.wakeWord ? .on : .off
        menu.addItem(wakeWord)
        menu.addItem(item(Meeting.shared.isRecording ? "Stop Meeting Notes" : "Take Meeting Notes", symbol: "record.circle", #selector(toggleMeetingNotes)))
        let video = item("Hide Eyes During Full-Screen Video", symbol: "eye.slash", #selector(toggleHideDuringVideo))
        video.state = FaceSettings.hidesDuringVideo ? .on : .off
        menu.addItem(video)
        if Plugins.shared.isLoaded("friday-keys") {
            KeysBridge.shared.refreshIfLoaded()
            menu.addItem(keysMenuItem())
        }
        if Plugins.shared.isLoaded("pokey") {
            PokeyBridge.shared.refreshIfLoaded()
            menu.addItem(pokeyMenuItem())
        }
        if Plugins.shared.isLoaded("notch") {
            NotchWidgetBridge.shared.refreshIfLoaded()
            menu.addItem(notchWidgetMenuItem())
        }
        menu.addItem(item("Stop Everything", symbol: "stop.circle", #selector(stopEverything), key: "\u{1b}", modifiers: [.control, .option]))

        let missing = Permissions.shared.missing
        if !missing.isEmpty { menu.addItem(.separator()) }
        for kind in missing {
            let allow = item("Allow \(kind.title)…", symbol: "exclamationmark.circle", #selector(allowPermission(_:)))
            allow.representedObject = kind.rawValue
            allow.identifier = NSUserInterfaceItemIdentifier("allowPermission:\(kind.rawValue)")
            menu.addItem(allow)
        }
        menu.addItem(.separator())
        let updater = Updater.shared
        let updateSymbol = updater.hasActionableUpdate ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath"
        let updateItem = item(updater.menuTitle, symbol: updateSymbol, #selector(openUpdates))
        updateItem.isEnabled = !updater.isBusy
        menu.addItem(updateItem)
        menu.addItem(item("Restart Friday", symbol: "arrow.clockwise", #selector(restartFromMenu)))
        if !dock { menu.addItem(item("Quit", symbol: "power", #selector(quit), key: "q", modifiers: [.command])) }
    }

    static func installMainMenu(quitTarget: AppDelegate? = nil) {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Friday")
        let quitItem = NSMenuItem(
            title: "Quit Friday",
            action: quitTarget != nil ? #selector(quit) : #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = quitTarget
        appMenu.addItem(quitItem)
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }

    private func item(_ title: String, symbol: String, _ action: Selector?, key: String = "", modifiers: NSEvent.ModifierFlags = []) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        if let action { item.identifier = NSUserInterfaceItemIdentifier(NSStringFromSelector(action)) }
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
        return item
    }

    @objc private func toggleConversation() { agent.toggle() }
    @objc private func toggleWakeWord() { Config.wakeWord.toggle() }
    @objc private func toggleMeetingNotes() {
        Meeting.shared.toggle()
        Plugins.shared.notifyEvent("voice_state", payload: ["active": agent.state.phase != .idle || Meeting.shared.isRecording, "phase": "\(agent.state.phase)"])
    }
    @objc private func toggleHideDuringVideo() {
        FaceSettings.hidesDuringVideo.toggle()
    }
    @objc private func toggleKeysEnabled() { KeysBridge.shared.configure(["enabled": !KeysBridge.shared.enabled]) }
    @objc private func toggleKeysMouse() { KeysBridge.shared.configure(["mouse_clicks": !KeysBridge.shared.mouseClicks]) }
    @objc private func toggleKeysHaptics() { KeysBridge.shared.configure(["scroll_haptics": !KeysBridge.shared.scrollHaptics]) }
    @objc private func previewKeysSwitch() { KeysBridge.shared.preview(KeysBridge.shared.activeSwitch) }
    @objc private func selectKeysSwitch(_ sender: NSMenuItem) {
        guard let slug = sender.representedObject as? String else { return }
        KeysBridge.shared.activeSwitch = slug
        KeysBridge.shared.configure(["switch": slug])
        KeysBridge.shared.preview(slug)
    }
    @objc private func selectKeysVolume(_ sender: NSMenuItem) {
        guard let volume = sender.representedObject as? Double else { return }
        KeysBridge.shared.volume = volume
        KeysBridge.shared.configure(["volume": volume])
    }

    private func keysMenuItem() -> NSMenuItem {
        let friday-keys = KeysBridge.shared
        let root = item(friday-keys.sleeping ? "Friday Keys (Sleeping)" : "Friday Keys", symbol: "keyboard", nil)
        let sub = NSMenu(title: "Friday Keys")
        let toggle = item(friday-keys.enabled ? "Sound On" : "Sound Off", symbol: friday-keys.enabled ? "speaker.wave.2" : "speaker.slash", #selector(toggleKeysEnabled))
        toggle.state = friday-keys.enabled ? .on : .off
        sub.addItem(toggle)
        if friday-keys.sleeping && !friday-keys.sleepReason.isEmpty {
            let note = item("Sleeping: \(friday-keys.sleepReason)", symbol: "moon.zzz", nil)
            note.isEnabled = false
            sub.addItem(note)
        }
        sub.addItem(.separator())
        let switchRoot = item("Switch", symbol: "square.grid.2x2", nil)
        let switchMenu = NSMenu(title: "Switch")
        for option in friday-keys.switches {
            let entry = item(option.displayName, symbol: "button.horizontal", #selector(selectKeysSwitch(_:)))
            entry.representedObject = option.slug
            entry.state = option.slug == friday-keys.activeSwitch ? .on : .off
            switchMenu.addItem(entry)
        }
        switchRoot.submenu = switchMenu
        sub.addItem(switchRoot)
        let volRoot = item("Volume (\(Int((friday-keys.volume * 100).rounded()))%)", symbol: "speaker.wave.1", nil)
        let volMenu = NSMenu(title: "Volume")
        for pct in [25, 50, 75, 100] {
            let entry = item("\(pct)%", symbol: "speaker.wave.2", #selector(selectKeysVolume(_:)))
            entry.representedObject = Double(pct) / 100.0
            entry.state = abs(friday-keys.volume - Double(pct) / 100.0) < 0.08 ? .on : .off
            volMenu.addItem(entry)
        }
        volRoot.submenu = volMenu
        sub.addItem(volRoot)
        sub.addItem(.separator())
        let mouse = item("Mouse Clicks", symbol: "computermouse", #selector(toggleKeysMouse))
        mouse.state = friday-keys.mouseClicks ? .on : .off
        sub.addItem(mouse)
        let haptics = item("Scroll Haptics", symbol: "hand.tap", #selector(toggleKeysHaptics))
        haptics.state = friday-keys.scrollHaptics ? .on : .off
        sub.addItem(haptics)
        sub.addItem(.separator())
        sub.addItem(item("Preview Switch", symbol: "play.fill", #selector(previewKeysSwitch)))
        root.submenu = sub
        return root
    }

    @objc private func togglePokeyEnabled() { PokeyBridge.shared.toggle(enabled: !PokeyBridge.shared.enabled) }
    @objc private func togglePokeyPresentation() { PokeyBridge.shared.toggle(presentationMode: !PokeyBridge.shared.presentationMode) }
    @objc private func togglePokeyFlashes() { PokeyBridge.shared.configure(["flashes": !PokeyBridge.shared.flashes]) }
    @objc private func togglePokeyMuted() { PokeyBridge.shared.configure(["muted": !PokeyBridge.shared.muted]) }
    @objc private func testPokeyPoke() { PokeyBridge.shared.testPoke() }
    @objc private func selectPokeyStyle(_ sender: NSMenuItem) {
        guard let style = sender.representedObject as? String else { return }
        PokeyBridge.shared.style = style
        PokeyBridge.shared.configure(["style": style])
    }
    @objc private func selectPokeySound(_ sender: NSMenuItem) {
        guard let sound = sender.representedObject as? String else { return }
        PokeyBridge.shared.sound = sound
        PokeyBridge.shared.muted = (sound == "none")
        PokeyBridge.shared.configure(["sound": sound, "muted": sound == "none"])
    }
    @objc private func selectPokeyMood(_ sender: NSMenuItem) {
        guard let mood = sender.representedObject as? Double else { return }
        PokeyBridge.shared.mood = mood
        PokeyBridge.shared.configure(["mood": mood])
    }

    private func pokeyMenuItem() -> NSMenuItem {
        let pokey = PokeyBridge.shared
        let root = item(pokey.enabled ? "Pokey (On)" : "Pokey", symbol: "hand.point.up.left", nil)
        let sub = NSMenu(title: "Pokey")
        let toggle = item(pokey.enabled ? "Turn Pokey Off (\(pokey.toggleHotkey))" : "Turn Pokey On (\(pokey.toggleHotkey))", symbol: "hand.tap", #selector(togglePokeyEnabled))
        toggle.state = pokey.enabled ? .on : .off
        sub.addItem(toggle)
        let pres = item("Presentation Mode (\(pokey.presentationHotkey))", symbol: "play.rectangle", #selector(togglePokeyPresentation))
        pres.state = pokey.presentationMode ? .on : .off
        sub.addItem(pres)
        sub.addItem(.separator())

        let styleRoot = item("Style", symbol: "sparkles", nil)
        let styleMenu = NSMenu(title: "Style")
        for opt in PokeyStyleOption.all {
            let entry = item(opt.label, symbol: opt.symbol, #selector(selectPokeyStyle(_:)))
            entry.representedObject = opt.id
            entry.state = opt.id == pokey.style ? .on : .off
            styleMenu.addItem(entry)
        }
        styleRoot.submenu = styleMenu
        sub.addItem(styleRoot)

        let moodRoot = item("Mood", symbol: "flame", nil)
        let moodMenu = NSMenu(title: "Mood")
        for (title, val) in [("Shy Finger", 0.1), ("Polite", 0.3), ("Playful", 0.55), ("Chaotic", 0.8), ("In Your Face", 1.0)] {
            let entry = item(title, symbol: "dial.medium", #selector(selectPokeyMood(_:)))
            entry.representedObject = val
            entry.state = abs(pokey.mood - val) < 0.12 ? .on : .off
            moodMenu.addItem(entry)
        }
        moodRoot.submenu = moodMenu
        sub.addItem(moodRoot)

        let soundRoot = item("Sound", symbol: "speaker.wave.2", nil)
        let soundMenu = NSMenu(title: "Sound")
        for s in PokeyBridge.sounds {
            let entry = item(s.label, symbol: s.id == "none" ? "speaker.slash" : "speaker.wave.1", #selector(selectPokeySound(_:)))
            entry.representedObject = s.id
            entry.state = (!pokey.muted && pokey.sound == s.id) || (pokey.muted && s.id == "none") ? .on : .off
            soundMenu.addItem(entry)
        }
        soundRoot.submenu = soundMenu
        sub.addItem(soundRoot)

        sub.addItem(.separator())
        let flashes = item("Tap Flashes", symbol: "burst", #selector(togglePokeyFlashes))
        flashes.state = pokey.flashes ? .on : .off
        sub.addItem(flashes)
        let mute = item("Mute Sound", symbol: "speaker.slash", #selector(togglePokeyMuted))
        mute.state = pokey.muted ? .on : .off
        sub.addItem(mute)
        sub.addItem(.separator())
        sub.addItem(item("Test Poke", symbol: "hand.tap.fill", #selector(testPokeyPoke)))
        root.submenu = sub
        return root
    }

    @objc private func toggleNotchWidgetEnabled() { NotchWidgetBridge.shared.configure(["enabled": !NotchWidgetBridge.shared.enabled]) }
    @objc private func toggleNotchWidgetExpand() { NotchWidgetBridge.shared.toggleExpand() }
    @objc private func toggleNotchWidgetHUDs() { NotchWidgetBridge.shared.configure(["hud_enabled": !NotchWidgetBridge.shared.hudEnabled]) }
    @objc private func toggleNotchWidgetWaveform() { NotchWidgetBridge.shared.configure(["live_waveform": !NotchWidgetBridge.shared.liveWaveform]) }
    @objc private func toggleNotchWidgetHoverExpand() { NotchWidgetBridge.shared.configure(["expand_on_hover": !NotchWidgetBridge.shared.expandOnHover]) }
    @objc private func selectNotchWidgetMode(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String else { return }
        NotchWidgetBridge.shared.expandedMode = mode
        NotchWidgetBridge.shared.configure(["expanded_mode": mode])
    }
    @objc private func previewNotchWidgetVolume() { NotchWidgetBridge.shared.previewHUD("volume", value: 0.75) }
    @objc private func previewNotchWidgetBrightness() { NotchWidgetBridge.shared.previewHUD("brightness", value: 0.68) }
    @objc private func previewNotchWidgetAirPods() { NotchWidgetBridge.shared.previewPeek("airpods") }
    @objc private func previewNotchWidgetEvent() { NotchWidgetBridge.shared.previewPeek("event") }

    private func notchWidgetMenuItem() -> NSMenuItem {
        let notchWidget = NotchWidgetBridge.shared
        let root = item(notchWidget.enabled ? "Friday Notch" : "Friday Notch (Paused)", symbol: "waveform", nil)
        let sub = NSMenu(title: "Friday Notch")
        let toggle = item(notchWidget.enabled ? "Active in Notch" : "Paused", symbol: notchWidget.enabled ? "sparkles" : "pause.circle", #selector(toggleNotchWidgetEnabled))
        toggle.state = notchWidget.enabled ? .on : .off
        sub.addItem(toggle)
        sub.addItem(item(notchWidget.expanded ? "Collapse Notch" : "Expand Notch", symbol: notchWidget.expanded ? "chevron.up" : "chevron.down", #selector(toggleNotchWidgetExpand)))
        sub.addItem(.separator())

        let modeRoot = item("Expanded Layout", symbol: "rectangle.split.2x1", nil)
        let modeMenu = NSMenu(title: "Expanded Layout")
        for (value, label, sym) in [("duo", "Duo (Music + Calendar)", "rectangle.split.2x1"), ("nowPlaying", "Now Playing", "music.note"), ("calendar", "Calendar", "calendar")] {
            let entry = item(label, symbol: sym, #selector(selectNotchWidgetMode(_:)))
            entry.representedObject = value
            entry.state = notchWidget.expandedMode == value ? .on : .off
            modeMenu.addItem(entry)
        }
        modeRoot.submenu = modeMenu
        sub.addItem(modeRoot)

        let huds = item("Volume & Brightness HUDs", symbol: "speaker.wave.2", #selector(toggleNotchWidgetHUDs))
        huds.state = notchWidget.hudEnabled ? .on : .off
        sub.addItem(huds)
        let wave = item("Live Waveform", symbol: "waveform", #selector(toggleNotchWidgetWaveform))
        wave.state = notchWidget.liveWaveform ? .on : .off
        sub.addItem(wave)
        let hoverOpen = item("Expand on Hover", symbol: "cursorarrow.motionlines", #selector(toggleNotchWidgetHoverExpand))
        hoverOpen.state = notchWidget.expandOnHover ? .on : .off
        sub.addItem(hoverOpen)

        sub.addItem(.separator())
        let previewRoot = item("Preview", symbol: "play.fill", nil)
        let previewMenu = NSMenu(title: "Preview")
        previewMenu.addItem(item("Volume HUD", symbol: "speaker.wave.3", #selector(previewNotchWidgetVolume)))
        previewMenu.addItem(item("Brightness HUD", symbol: "sun.max", #selector(previewNotchWidgetBrightness)))
        previewMenu.addItem(item("AirPods Alert", symbol: "airpodspro", #selector(previewNotchWidgetAirPods)))
        previewMenu.addItem(item("Upcoming Meeting", symbol: "calendar", #selector(previewNotchWidgetEvent)))
        previewRoot.submenu = previewMenu
        sub.addItem(previewRoot)

        root.submenu = sub
        return root
    }
    @objc private func stopEverything() { agent.stopEverything() }
    @objc private func restartFromMenu() { restart() }
    @objc private func quit() {
        agent.stopEverything()
        Meeting.shared.stop()
        NSApp.terminate(nil)
    }

    @objc private func openChat() { perform(.chat) }
    @objc private func openDashboard() { perform(.dashboard) }
    @objc private func runOnboarding() { Onboarding.shared.replay() }
    @objc private func openUpdates() {
        agent.state.nudge = ""
        DashboardWindow.shared.show(page: .updates)
        Task { await Updater.shared.checkNow(userInitiated: true) }
    }

    private func perform(_ action: DropAction) {
        let state = agent.state
        switch action {
        case .chat:
            state.nudge = ""
            IslandController.shared.openCompose()
        case .dashboard: DashboardWindow.shared.show(page: .home)
        }
    }

    @objc private func allowPermission(_ sender: NSMenuItem) {
        guard let kind = (sender.representedObject as? String).flatMap(Permissions.Kind.init) else { return }
        Permissions.shared.request(kind)
    }
}
