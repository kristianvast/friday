import AppKit
import FridayChat
import SwiftUI

@MainActor
public enum FridayWindows {
    private static let windows = NSHashTable<NSWindow>.weakObjects()

    public static func include(_ window: NSWindow) {
        windows.add(window)
    }

    public static var visibleIDs: Set<CGWindowID> {
        Set(windows.allObjects.compactMap { window in
            window.isVisible && window.windowNumber > 0 ? CGWindowID(window.windowNumber) : nil
        })
    }
}

public enum AgentPhase: String, CaseIterable, Sendable {
    case idle        // no conversation open
    case connecting
    case listening   // session open, waiting for or hearing the user
    case thinking    // user finished, model has not started speaking
    case speaking
    case acting      // a tool or background task is running
    case error
}

public enum DropAction: String, CaseIterable, Sendable {
    case chat, dashboard
}

public enum DropChatKind: String, CaseIterable, Sendable {
    case casual
    case complex

    public var title: String {
        switch self {
        case .casual: return "Casual"
        case .complex: return "Complex"
        }
    }
}

public struct DropProject: Identifiable, Equatable, Sendable {
    public let title: String
    public let path: String
    public let iconPath: String?
    public let emoji: String?
    public let letters: String?
    public let color: String?

    public var id: String { path }

    public init(title: String, path: String, iconPath: String? = nil, emoji: String? = nil, letters: String? = nil, color: String? = nil) {
        self.title = title
        self.path = path
        self.iconPath = iconPath
        self.emoji = emoji
        self.letters = letters
        self.color = color
    }
}

public struct ChatLine: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var message: ChatMessage
    public var fromUser: Bool { message.role == .user }
    public var text: String { message.text }

    public init(id: UUID = UUID(), message: ChatMessage) {
        self.id = id
        self.message = message
    }

    public init(id: UUID = UUID(), fromUser: Bool, text: String, images: [String] = [], files: [ChatFile] = []) {
        self.init(id: id, message: ChatMessage(role: fromUser ? .user : .friday, text: text, images: images, files: files))
    }
}

public enum PromptKind: String, Codable, Equatable, Sendable {
    case agentQuestion
    case agentFinished
    case fridayQuestion
}

public enum PromptReplyMode: String, Codable, Equatable, Sendable {
    case direct
    case askFriday
}

public struct PromptOption: Identifiable, Codable, Equatable, Sendable {
    public var id: String { label }
    public let label: String
    public let description: String

    public init(label: String, description: String = "") {
        self.label = label
        self.description = description
    }
}

public struct PromptQuestion: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let header: String
    public let question: String
    public let options: [PromptOption]
    public let multiSelect: Bool

    public init(id: String, header: String, question: String, options: [PromptOption], multiSelect: Bool = false) {
        self.id = id
        self.header = header
        self.question = question
        self.options = options
        self.multiSelect = multiSelect
    }
}

public struct PromptAnswer: Codable, Equatable, Sendable {
    public var selected: [String]
    public var text: String

    public init(selected: [String] = [], text: String = "") {
        self.selected = selected
        self.text = text
    }
}

public struct IslandPromptItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let kind: PromptKind
    public let agent: String
    public let sessionID: String
    public let sessionTitle: String
    public let cwd: String
    public let surface: String
    public let preview: String
    public let summary: String
    public let questions: [PromptQuestion]
    public let createdAt: Date

    public init(
        id: String,
        kind: PromptKind,
        agent: String,
        sessionID: String = "",
        sessionTitle: String = "",
        cwd: String = "",
        surface: String = "",
        preview: String,
        summary: String,
        questions: [PromptQuestion] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.agent = agent
        self.sessionID = sessionID
        self.sessionTitle = sessionTitle
        self.cwd = cwd
        self.surface = surface
        self.preview = preview
        self.summary = summary
        self.questions = questions
        self.createdAt = createdAt
    }

    public var isQuestion: Bool {
        kind == .agentQuestion || kind == .fridayQuestion
    }

    public var isAgentPrompt: Bool {
        kind == .agentQuestion || kind == .agentFinished
    }

    public var agentKey: String {
        let trimmed = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? id : trimmed
    }

    public var allowsAskFridayToggle: Bool {
        isAgentPrompt
    }

    public var sourceLabel: String {
        if kind == .fridayQuestion { return "Friday" }
        let title = sessionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = cwd.isEmpty ? "" : URL(fileURLWithPath: cwd).lastPathComponent
        return ([agent, title, project].filter { !$0.isEmpty && $0 != "/" }).joined(separator: " · ")
    }
}

public struct PromptSubmission: Equatable, Sendable {
    public let itemID: String
    public let mode: PromptReplyMode
    public let answers: [String: PromptAnswer]
    public let text: String

    public init(itemID: String, mode: PromptReplyMode, answers: [String: PromptAnswer] = [:], text: String = "") {
        self.itemID = itemID
        self.mode = mode
        self.answers = answers
        self.text = text
    }
}

public struct RunningAgentJob: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var agent: String
    public var step: String
    public var latestOutput: String
    public var canSteer: Bool
    public var stepIndex: Int
    public var totalSteps: Int
    public var progress: Double?
    public var startedAt: Date

    public init(
        id: String,
        name: String,
        agent: String = "",
        step: String = "Working…",
        latestOutput: String = "",
        canSteer: Bool = false,
        stepIndex: Int = 0,
        totalSteps: Int = 0,
        progress: Double? = nil,
        startedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.agent = agent
        self.step = step
        self.latestOutput = latestOutput
        self.canSteer = canSteer
        self.stepIndex = stepIndex
        self.totalSteps = totalSteps
        self.progress = progress
        self.startedAt = startedAt
    }

    public var agentKey: String {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? name : trimmed
    }

    public var clampedProgress: Double? {
        guard let progress else { return nil }
        return min(1, max(0, progress))
    }
}

public struct FullScreenTransition: Equatable, Sendable {
    public let screenIDs: Set<String>
    public let nonce: Int

    public init(screenIDs: Set<String>, nonce: Int) {
        self.screenIDs = screenIDs
        self.nonce = nonce
    }
}

/// Single source of truth shared by the agent core (writer) and the UI (reader).
@MainActor
public final class AppState: ObservableObject {
    public static let shared = AppState()

    @Published public var phase: AgentPhase = .idle
    /// Microphone level, 0...1, updated about 20 times per second while a session is open.
    @Published public var micLevel: Float = 0
    /// Level of the audio FRIDAY is playing, 0...1.
    @Published public var outLevel: Float = 0
    /// Latest line of transcript (what the user said or what FRIDAY is saying).
    @Published public var caption: String = ""
    @Published public var actionText: String = ""
    @Published public var errorText: String = ""
    /// True in hold-to-talk mode while the talk key is up: the conversation is open but Friday is not hearing the user.
    @Published public var micClosed: Bool = false
    public var wakePhrase = "Hey Friday"
    /// A message Friday sent on her own; the drop shows a dot until it is opened.
    @Published public var nudge: String = "" {
        didSet { if nudge != oldValue { quietNudge = false } }
    }
    /// The nudge shows no dot or hover text, only in the chat a tap opens; set it after `nudge`.
    @Published public var quietNudge = false
    /// Interactive agent notifications/questions and Friday ask_question cards shown by the eyes.
    @Published public var prompts: [IslandPromptItem] = []
    @Published public var localAgentPrompts: [IslandPromptItem] = []
    @Published public var runningAgents: [RunningAgentJob] = []

    public var allPrompts: [IslandPromptItem] {
        (prompts + localAgentPrompts).sorted { $0.createdAt > $1.createdAt }
    }

    public var dockedAgentPrompts: [IslandPromptItem] {
        allPrompts.filter(\.isAgentPrompt)
    }

    public var waitingAgentPrompts: [IslandPromptItem] {
        dockedAgentPrompts.filter(\.isQuestion)
    }

    public var finishedAgentPrompts: [IslandPromptItem] {
        dockedAgentPrompts.filter { $0.kind == .agentFinished }
    }

    public var activeRunningAgents: [RunningAgentJob] {
        let dockedKeys = Set(dockedAgentPrompts.map(\.agentKey))
        return runningAgents
            .filter { !dockedKeys.contains($0.agentKey) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    public var hasAnyAgents: Bool {
        !runningAgents.isEmpty
            || prompts.contains(where: \.isAgentPrompt)
            || localAgentPrompts.contains(where: \.isAgentPrompt)
    }

    public var fridayPrompts: [IslandPromptItem] {
        allPrompts.filter { $0.kind == .fridayQuestion }
    }
    /// A full-screen video is playing and the user chose to hide idle heads then.
    @Published public var fullScreenVideo = false
    /// Screen IDs currently playing full-screen video (per-display so multi-monitor setups stay accurate).
    @Published public var fullScreenScreenIDs: Set<String> = []
    /// Fires when any display enters or leaves a full-screen space so visible heads play a liquid switch pulse.
    @Published public var fullScreenTransition = FullScreenTransition(screenIDs: [], nonce: 0)

    public func isFullScreen(on screenID: String) -> Bool {
        fullScreenVideo || (!screenID.isEmpty && fullScreenScreenIDs.contains(screenID))
    }

    /// The text chat, mirrored from the app so the drop can show it.
    @Published public var chat: [ChatLine] = []
    public var chatEngine: ChatEngine?
    /// The agent the drop chat sends to; nil means Friday herself answers.
    @Published public var dropChatKind: DropChatKind?
    @Published public var projects: [DropProject] = []
    @Published public var dropProjectPath: String? = UserDefaults.standard.string(forKey: AppState.dropProjectKey) {
        didSet { UserDefaults.standard.set(dropProjectPath, forKey: AppState.dropProjectKey) }
    }
    @Published public var projectPickerOpen = false
    public var pendingProjectMessage: String?
    public var pendingProjectImages: [Data] = []
    public var pendingProjectFiles: [ChatFile] = []
    private static let dropProjectKey = "friday.drop.project"

    public var dropProject: DropProject? {
        guard let path = dropProjectPath else { return nil }
        return projects.first { $0.path == path } ?? DropProject(title: (path as NSString).lastPathComponent, path: path)
    }

    public func projectMatches(_ query: String) -> [DropProject] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return projects }
        return projects.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.path.localizedCaseInsensitiveContains(query) }
    }

    public func sendFromDrop(_ text: String, images: [Data] = [], files: [ChatFile] = []) {
        if dropChatKind != nil, dropProjectPath == nil {
            pendingProjectMessage = text
            pendingProjectImages = images
            pendingProjectFiles = files
            projectPickerOpen = true
            refreshProjects()
            return
        }
        deliverDropChat(text, images: images, files: files)
    }

    public func pickProject(_ path: String) {
        dropProjectPath = path
        projectPickerOpen = false
        let pendingImages = pendingProjectImages
        let pendingFiles = pendingProjectFiles
        guard let pending = pendingProjectMessage else { return }
        pendingProjectMessage = nil
        pendingProjectImages = []
        pendingProjectFiles = []
        deliverDropChat(pending, images: pendingImages, files: pendingFiles)
    }

    public func clearPendingProjectMessage() {
        pendingProjectMessage = nil
        pendingProjectImages = []
        pendingProjectFiles = []
    }

    private func deliverDropChat(_ text: String, images: [Data], files: [ChatFile]) {
        if let sendChatMessage {
            sendChatMessage(text, images, files)
        } else {
            sendChat(text)
        }
    }
    @Published public var chatReplying: Bool = false
    @Published public var chatAction: String = ""
    @Published public var notchWidget: NotchWidgetState? = nil
    public var perform: (DropAction) -> Void = { _ in }
    public var performNotchWidgetAction: (String, [String: Any]) -> Void = { _, _ in }
    public var sendChat: (String) -> Void = { _ in }
    public var sendChatMessage: ((String, [Data], [ChatFile]) -> Void)?
    public var captureScreenshot: @MainActor () async -> Data? = { nil }
    public var saveDropped: (URL) -> Void = { _ in }
    public var refreshProjects: () -> Void = {}
    public var createProject: (String) -> Void = { _ in }
    public var newChat: () -> Void = {}
    public var openChatWindow: () -> Void = {}
    public var submitPrompt: (PromptSubmission) -> Void = { _ in }
    public var dismissPrompt: (String) -> Void = { _ in }
    public var markPromptInteracted: (String) -> Void = { _ in }
    public var canLeavePromptUnread = false

    public func upsertLocalAgentPrompt(_ item: IslandPromptItem) {
        removeRunningAgent(id: item.agentKey)
        if let idx = localAgentPrompts.firstIndex(where: { $0.id == item.id }) {
            localAgentPrompts[idx] = item
        } else {
            localAgentPrompts.append(item)
        }
    }

    public func upsertRunningAgent(_ job: RunningAgentJob) {
        if let idx = runningAgents.firstIndex(where: { $0.id == job.id }) {
            runningAgents[idx] = job
        } else {
            runningAgents.append(job)
        }
    }

    public func removeRunningAgent(id: String) {
        runningAgents.removeAll { $0.id == id || $0.agentKey == id }
    }

    public func handlePromptSubmission(_ submission: PromptSubmission) {
        if let idx = localAgentPrompts.firstIndex(where: { $0.id == submission.itemID }) {
            let item = localAgentPrompts.remove(at: idx)
            let trimmed = submission.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if submission.mode == .askFriday {
                let promptText = trimmed.isEmpty
                    ? "About \(item.sourceLabel): \(item.summary)"
                    : "About \(item.sourceLabel): \(item.summary)\n\n\(trimmed)"
                sendChat(promptText)
            } else if !trimmed.isEmpty {
                sendChat(trimmed)
            }
            return
        }
        submitPrompt(submission)
    }

    public func handlePromptDismissal(_ id: String) {
        if localAgentPrompts.contains(where: { $0.id == id }) {
            localAgentPrompts.removeAll { $0.id == id }
            return
        }
        dismissPrompt(id)
    }

    public func handleDismissAllPrompts() {
        let remoteIDs = prompts.map(\.id)
        localAgentPrompts.removeAll()
        for id in remoteIDs {
            dismissPrompt(id)
        }
    }

    public init() {}
}
