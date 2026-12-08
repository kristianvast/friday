import AppKit
import FridayUI
import SwiftUI

enum DashboardPage: String, CaseIterable, Identifiable {
    case home
    case voice
    case appearance
    case memory
    case timeline
    case reminders
    case connections
    case store
    case agents
    case privacy
    case account
    case updates
    case help

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .voice: return "Voice & Keys"
        case .appearance: return "Appearance"
        case .memory: return "Memory"
        case .timeline: return "Timeline"
        case .reminders: return "Reminders"
        case .connections: return "Connections"
        case .store: return "Extensions"
        case .agents: return "Agent Sessions"
        case .privacy: return "Privacy & Permissions"
        case .account: return "Account"
        case .updates: return "Updates"
        case .help: return "Help"
        }
    }

    var subtitle: String {
        switch self {
        case .home: return "Status, permissions, and cloud context."
        case .voice: return "Pick how Friday sounds and review the global talk shortcuts."
        case .appearance: return "Friday's face, eye color and Liquid Glass style."
        case .memory: return "Git-backed Markdown memory: standing notes in core.md, notes, and people."
        case .timeline: return "Daily summaries and recent window activity."
        case .reminders: return "Upcoming reminders, daily briefs, nudges, and recent messages."
        case .connections: return "Connect Google Calendar and external MCP servers to Friday, and expose Friday to other apps."
        case .store: return "Add built-in features, apps and reviewed community extensions to Friday."
        case .agents: return "Your open coding agents, hand-off settings and when their questions go to your iPhone."
        case .privacy: return "macOS permissions, memory capture, and login startup."
        case .account: return "Sign in to Friday Cloud, connect a custom gateway, or bring your own API key."
        case .updates: return "App updates, local checkout sync, pull requests, and contributor CLA."
        case .help: return "The basics. Ask Friday for anything else."
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house"
        case .voice: return "waveform"
        case .appearance: return "paintbrush"
        case .memory: return "brain.head.profile"
        case .timeline: return "clock.arrow.circlepath"
        case .reminders: return "bell.badge"
        case .connections: return "point.3.connected.trianglepath.dotted"
        case .store: return "puzzlepiece.extension"
        case .agents: return "terminal"
        case .privacy: return "hand.raised"
        case .account: return "person.crop.circle"
        case .updates: return "arrow.triangle.2.circlepath"
        case .help: return "questionmark.circle"
        }
    }
}

@MainActor
final class DashboardModel: ObservableObject {
    @Published var page: DashboardPage = .home
    @Published var extensionPanel: String?
    @Published var previewConnections: (servers: [Connections.Server], statuses: [String: Connections.Status])?
}

@MainActor
final class DashboardWindow: NSObject, NSWindowDelegate {
    static let shared = DashboardWindow()

    let model = DashboardModel()
    private(set) var window: NSWindow?
    private var defaultsObserver: NSObjectProtocol?
    private var outsideClick: Any?

    func show(page: DashboardPage = .home, focus: Bool = true) {
        model.page = page
        let target = ensureWindow()
        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }), target.screen != screen || !target.isVisible {
            let area = screen.visibleFrame
            let size = NSSize(width: min(target.frame.width, area.width), height: min(target.frame.height, area.height))
            target.setFrame(NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height), display: false)
        }
        guard focus else { target.orderFrontRegardless(); return }
        target.makeKeyAndOrderFront(nil)
        if outsideClick == nil {
            outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
                Task { @MainActor [weak self] in self?.close() }
            }
        }
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        outsideClick = nil
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let frame = NSRect(x: 0, y: 0, width: 920, height: 700)
        let created = NSPanel(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.hidesOnDeactivate = false
        created.title = "Friday Dashboard"
        created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        if #available(macOS 26, *) {
            created.titlebarAppearsTransparent = true
            created.titleVisibility = .hidden
            created.isOpaque = false
            created.backgroundColor = .clear
            let host = GlassWindowHostView(rootView: DashboardRootView(model: model), cornerRadius: 16)
            host.frame = frame
            created.contentView = host
        } else {
            let hosting = NSHostingController(rootView: DashboardRootView(model: model))
            hosting.sizingOptions = []
            created.contentViewController = hosting
        }
        created.minSize = NSSize(width: 760, height: 520)
        created.isReleasedWhenClosed = false
        created.delegate = self
        created.center()
        FridayWindows.include(created)
        window = created
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.window?.invalidateShadow()
            }
        }
        return created
    }
}

struct DashboardRootView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject private var updater = Updater.shared
    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var effectiveStyle: GlassStyle {
        GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency)
    }

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(effectiveStyle, reduceTransparency: reduceTransparency)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarPane
                .frame(width: 234)

            if !isGlassActive {
                Divider()
            }

            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.page.title)
                            .font(.title2.weight(.semibold))
                        Text(model.page.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, FridayStyle.Space.xl)
                .padding(.top, FridayStyle.Space.md)
                .padding(.bottom, FridayStyle.Space.md)

                DashboardDivider()

                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(isGlassActive ? Color.clear : Color(nsColor: .windowBackgroundColor))
        .tint(FridayStyle.accent)
    }

    @AppStorage(Addon.agents.key) private var agentsAdded = Addon.agents.defaultAdded

    private var sidebarPane: some View {
        let sidebarShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let listContent = ScrollView {
            VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                sidebarButton(.home)

                sidebarTitle("Memory")
                sidebarButton(.memory)
                sidebarButton(.timeline)
                sidebarButton(.reminders)

                sidebarTitle("Friday")
                sidebarButton(.voice)
                sidebarButton(.appearance)

                sidebarTitle("Extensions")
                sidebarButton(.store)
                sidebarButton(.connections)
                if agentsAdded { sidebarButton(.agents) }

                sidebarTitle("System")
                sidebarButton(.privacy)
                sidebarButton(.account)
                sidebarButton(.updates)
                sidebarButton(.help)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, FridayStyle.Space.md)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        return Group {
            if #available(macOS 26, *), isGlassActive {
                let isDark = colorScheme == .dark
                let c = min(1, max(0, glassClarity))
                let tintAlpha: Double = {
                    switch effectiveStyle {
                    case .tinted:
                        return isDark ? (0.50 - c * 0.22) : (0.64 - c * 0.24)
                    case .clear:
                        return isDark ? (0.28 - c * 0.14) : (0.44 - c * 0.18)
                    case .solid:
                        return 1.0
                    }
                }()
                let baseTint = isDark
                    ? Color(red: 0.08, green: 0.08, blue: 0.10)
                    : Color(red: 0.98, green: 0.98, blue: 1.0)
                listContent
                    .background {
                        ZStack {
                            Color.clear
                                .glassEffect(.clear.tint(baseTint.opacity(tintAlpha)), in: sidebarShape)
                            sidebarShape.fill(baseTint.opacity(tintAlpha * 0.55))
                            sidebarShape.strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isDark ? 0.26 : 0.72),
                                        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.10)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.8
                            )
                        }
                    }
                    .padding(.leading, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
            } else {
                listContent
                    .background(Color(nsColor: .underPageBackgroundColor))
            }
        }
    }

    private func sidebarTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, FridayStyle.Space.md)
            .padding(.bottom, 2)
    }

    private func sidebarButton(_ page: DashboardPage) -> some View {
        let selected = model.page == page
        let pillShape = RoundedRectangle(cornerRadius: FridayStyle.Radius.md, style: .continuous)
        return Button {
            model.page = page
        } label: {
            HStack(spacing: FridayStyle.Space.sm) {
                Image(systemName: page.symbol)
                    .frame(width: 18)
                    .foregroundStyle(FridayStyle.accent)
                Text(page.title)
                    .font(.body.weight(selected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                if page == .updates, updater.hasActionableUpdate {
                    StatusDot(color: FridayStyle.statusWarn)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                if selected {
                    if isGlassActive {
                        pillShape
                            .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10))
                            .overlay(pillShape.strokeBorder(colorScheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.08), lineWidth: 0.75))
                    } else {
                        pillShape.fill(Color.primary.opacity(0.10))
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var detail: some View {
        switch model.page {
        case .home:
            HomePage(navigate: { model.page = $0 })
        case .voice:
            VoicePage()
        case .appearance:
            AppearancePage()
        case .memory:
            MemoryPage()
        case .timeline:
            TimelinePage()
        case .reminders:
            RemindersPage()
        case .connections:
            ConnectionsPage(preview: model.previewConnections)
        case .store:
            StorePage(model: model)
        case .agents:
            AgentSessionsPage()
        case .privacy:
            PrivacyPage()
        case .account:
            AccountPage()
        case .updates:
            UpdatesPage()
        case .help:
            HelpPage()
        }
    }
}
