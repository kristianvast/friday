import AppKit
import Combine
import FridayChat
import SwiftUI

enum DropCanvasMode: Equatable {
    case compact
    case hover
    case compose
    case agentHome
    case nudge
    case dragging
    case notchWidgetHUD
    case notchWidgetPeek
    case notchWidgetExpanded
}

enum NoticeGlanceStage: Equatable {
    case none
    case dotFirst
    case cursor
    case dotSecond
}

@MainActor
final class IslandModel: ObservableObject {
    @Published var placement: DropPlacement
    @Published var screen: ScreenMetrics
    @Published var canvasMode: DropCanvasMode = .compact
    @Published var isPointerOver: Bool = false
    @Published var isHovered: Bool = false
    @Published var hoverIconsShown: Bool = false
    @Published var hoveredAction: DropAction? = nil
    @Published var visibleTooltipAction: DropAction? = nil
    @Published var isComposing: Bool = false
    @Published var composeShowsPrompt: Bool = false
    @Published var composeContentShown: Bool = false
    @Published var isAgentHome: Bool = false
    @Published var agentHomeContentShown: Bool = false
    @Published var agentHomeFilter: AgentHomeFilter = .all
    @Published var measuredAgentHomeHeight: CGFloat = 220
    @Published var bubblesVisible: Bool = false
    @Published var bubblesExiting: Bool = false
    @Published var composeDraft: String = ""
    @Published var composeImages: [Data] = []
    @Published var composeFiles: [ChatFile] = []
    @Published var shouldFocusComposeInput: Bool = true
    @Published var composeFocusTick: Int = 0
    @Published var selectedPromptIndex: Int = 0
    @Published var activePromptID: String? = nil
    @Published var promptStepIndex: Int = 0
    @Published var promptAnswers: [String: PromptAnswer] = [:]
    @Published var promptNoteDraft: String = ""
    @Published var promptReplyMode: PromptReplyMode = .direct
    @Published var promptHighlightedOption: Int = 0
    @Published var promptKeyboardNavigating: Bool = false
    var promptLastHapticKey: String? = nil
    var activePromptDraftID: String? = nil
    @Published var noticeGlanceStage: NoticeGlanceStage = .none
    @Published var isDragging: Bool = false
    @Published var isFlying: Bool = false
    @Published var flightVelocity: CGVector = .zero
    @Published var bounceSquash: CGFloat = 0
    @Published var bounceNormal: CGVector = .zero
    @Published var throwCheer: Bool = false
    @Published var travel: CGPoint? = nil
    @Published var tuckAmount: CGFloat = 0
    @Published var isTuckAnimating: Bool = false
    @Published var tuckHiding: Bool = false
    @Published var tuckGaze: CGPoint? = nil
    @Published var notchWidgetEyeAnimation: NotchWidgetEyeAnimationPhase = .idle
    @Published var notchWidgetContentShown: Bool = false
    @Published var notchWidgetClosing: Bool = false
    @Published var notchWidgetEyeBounceTick: Int = 0
    @Published var notchWidgetArtworkHoverPeek: Bool = false
    @Published var notchWidgetExpandedContentHeight: CGFloat = 0

    var isOrb: Bool { isDragging || isFlying }
    @Published var showsBriefError: Bool = false
    @Published var measuredComposerHeight: CGFloat = IslandTheme.Size.composerMinHeight
    @Published var composeNotchCardsHeight: CGFloat = 0
    @Published var measuredBubbleStackHeight: CGFloat = 0
    @Published var lastTransitionWasClose: Bool = false

    init(placement: DropPlacement, screen: ScreenMetrics) {
        self.placement = placement
        self.screen = screen
    }

    func activePromptIndex(in state: AppState) -> Int {
        let items = state.allPrompts
        guard !items.isEmpty else { return 0 }
        if let activePromptID, let idx = items.firstIndex(where: { $0.id == activePromptID }) {
            return idx
        }
        return min(max(0, selectedPromptIndex), items.count - 1)
    }

    func activePrompt(in state: AppState) -> IslandPromptItem? {
        let items = state.allPrompts
        guard !items.isEmpty else { return nil }
        if let activePromptID {
            return items.first(where: { $0.id == activePromptID })
        }
        let idx = min(max(0, selectedPromptIndex), items.count - 1)
        return items[idx]
    }

    func resetPromptDrafts(for promptID: String?) {
        activePromptDraftID = promptID
        promptStepIndex = 0
        promptAnswers = [:]
        promptNoteDraft = ""
        composeDraft = ""
        composeImages = []
        composeFiles = []
        promptReplyMode = .direct
        promptHighlightedOption = 0
        promptKeyboardNavigating = false
        promptLastHapticKey = nil
        measuredBubbleStackHeight = 0
    }

    func selectPromptStep(_ index: Int) {
        promptStepIndex = max(0, index)
        promptHighlightedOption = 0
        promptKeyboardNavigating = false
        promptLastHapticKey = nil
        measuredBubbleStackHeight = 0
    }

    func isOptionSelected(_ label: String, in questionID: String) -> Bool {
        promptAnswers[questionID]?.selected.contains(label) == true
    }

    func isQuestionAnswered(_ questionID: String) -> Bool {
        guard let answer = promptAnswers[questionID] else { return false }
        return !answer.selected.isEmpty || !answer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func toggleOption(_ label: String, in question: PromptQuestion) {
        var current = promptAnswers[question.id] ?? PromptAnswer()
        if question.multiSelect {
            if let idx = current.selected.firstIndex(of: label) {
                current.selected.remove(at: idx)
            } else {
                current.selected.append(label)
            }
        } else {
            current.selected = current.selected == [label] ? [] : [label]
        }
        promptAnswers[question.id] = current
    }

    func formattedAnswerSummary(for question: PromptQuestion) -> String {
        guard let answer = promptAnswers[question.id] else { return "Skipped" }
        var parts: [String] = []
        if !answer.selected.isEmpty { parts.append(answer.selected.joined(separator: ", ")) }
        let trimmed = answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { parts.append(trimmed) }
        return parts.isEmpty ? "Skipped" : parts.joined(separator: " — ")
    }

    func canSubmitPrompt(_ item: IslandPromptItem) -> Bool {
        if promptReplyMode == .askFriday && item.allowsAskFridayToggle {
            return true
        }
        if item.isQuestion && !item.questions.isEmpty {
            let hasAnswer = item.questions.contains { isQuestionAnswered($0.id) }
            let hasNote = !promptNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return hasAnswer || hasNote
        }
        return !composeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func buildPromptSubmission(for item: IslandPromptItem) -> PromptSubmission {
        let mode: PromptReplyMode = item.allowsAskFridayToggle ? promptReplyMode : .direct
        if item.isQuestion && !item.questions.isEmpty {
            let cleanedAnswers: [String: PromptAnswer] = item.questions.reduce(into: [:]) { acc, q in
                if let ans = promptAnswers[q.id] {
                    let trimmed = ans.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !ans.selected.isEmpty || !trimmed.isEmpty {
                        acc[q.id] = PromptAnswer(selected: ans.selected, text: trimmed)
                    }
                }
            }
            return PromptSubmission(
                itemID: item.id,
                mode: mode,
                answers: cleanedAnswers,
                text: promptNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return PromptSubmission(
            itemID: item.id,
            mode: mode,
            answers: [:],
            text: composeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

struct IslandSurfaceLayout: Equatable {
    let dropWidth: CGFloat
    let dropHeight: CGFloat
    let earRadius: CGFloat
    let outerCornerRadius: CGFloat
    let panelSize: CGSize
    let dropOriginInPanel: CGPoint
    let isHardwareNotch: Bool
    let isFakeNotch: Bool
    let isVerticalEdge: Bool
    let stackUp: Bool
    let bubbleColumnWidth: CGFloat
    let bubbleMaxHeight: CGFloat
    let agentHomeMaxBodyHeight: CGFloat
    let showsExtraHoverInfo: Bool
    let hoverGrowsUp: Bool
    let composeNotchWidget: NotchWidgetState?

    @MainActor
    static func resolve(state: AppState, model: IslandModel) -> IslandSurfaceLayout {
        let screen = model.screen
        let edge = model.placement.edge
        let isNotchEdge = edge == .notch
        let isHardwareNotch = isNotchEdge && screen.hasNotch
        let isFakeNotch = isNotchEdge && !screen.hasNotch
        let isVerticalEdge = (edge == .left || edge == .right) && !model.isOrb
        let hasNudge = !state.nudge.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasErrorText = state.phase == .error && !state.errorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasActionText = state.phase == .acting && !state.actionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let showsExtra = hasErrorText || hasNudge || hasActionText
        let hoverGrowsUp = isVerticalEdge && model.placement.fraction >= 0.22

        let stackUp: Bool
        switch edge {
        case .notch, .top:
            stackUp = false
        case .bottom:
            stackUp = true
        case .left, .right:
            stackUp = model.placement.fraction >= 0.25
        }

        let notchH = max(screen.notchHeight, 32)
        let composerH = max(IslandTheme.Size.composerMinHeight, min(184, model.measuredComposerHeight))
        let homeMaxBodyH = min(
            IslandTheme.Size.agentHomeMaxBodyHeight,
            max(180, floor(screen.visibleFrame.height * 0.56))
        )
        let homeBodyW: CGFloat = {
            let cap = max(IslandTheme.Size.agentHomeMinWidth, screen.visibleFrame.width - 48)
            let floorW = isHardwareNotch
                ? max(screen.notchWidth + IslandTheme.Size.hoverWingWidth * 2, IslandTheme.Size.agentHomePreferredWidth)
                : IslandTheme.Size.agentHomePreferredWidth
            return min(cap, floorW)
        }()
        let homeBodyH = max(IslandTheme.Size.agentHomeMinBodyHeight, min(homeMaxBodyH, ceil(model.measuredAgentHomeHeight)))
        let activeComposePrompt: IslandPromptItem? = {
            guard model.composeShowsPrompt else { return nil }
            return model.activePrompt(in: state)
        }()
        let bubbleColW = MiniChatSizing.columnWidth(
            chat: state.chat,
            nudge: state.nudge,
            prompt: activeComposePrompt,
            isHardwareNotch: isHardwareNotch,
            notchWidth: screen.notchWidth,
            screenVisibleWidth: screen.visibleFrame.width
        )

        if model.isOrb {
            let d: CGFloat = 44
            let panelD: CGFloat = 68
            let inset = (panelD - d) * 0.5
            return IslandSurfaceLayout(
                dropWidth: d,
                dropHeight: d,
                earRadius: 0,
                outerCornerRadius: d * 0.5,
                panelSize: CGSize(width: panelD, height: panelD),
                dropOriginInPanel: CGPoint(x: inset, y: inset),
                isHardwareNotch: false,
                isFakeNotch: false,
                isVerticalEdge: false,
                stackUp: stackUp,
                bubbleColumnWidth: bubbleColW,
                bubbleMaxHeight: 0,
                agentHomeMaxBodyHeight: homeMaxBodyH,
                showsExtraHoverInfo: false,
                hoverGrowsUp: false,
                composeNotchWidget: nil
            )
        }

        let dropW: CGFloat
        let dropH: CGFloat
        let ear: CGFloat
        let outR: CGFloat

        let compactNotchWidget: NotchWidgetState? = {
            guard isNotchEdge, state.phase != .error, let a = state.notchWidget, a.enabled, !a.isSuppressedByContext else { return nil }
            return a
        }()
        let unifiedNotchWidget = state.phase == .idle ? compactNotchWidget : nil
        let tunedNotchW = screen.notchWidth + CGFloat(compactNotchWidget?.notchAdjustedWidth ?? 0)
        let tunedNotchH = max(screen.notchHeight, 32) + CGFloat(compactNotchWidget?.notchAdjustedHeight ?? 0)
        let notchCardsW = { (notchWidget: NotchWidgetState) -> CGFloat in
            let notchBase = isHardwareNotch ? tunedNotchW : 160
            switch notchWidget.expandedMode {
            case .nowPlaying: return max(330, notchBase + 160)
            case .calendar: return max(436, notchBase + 228)
            case .duo: return max(520, notchBase + 310)
            }
        }
        let composeNotchWidget = model.isComposing && isHardwareNotch && state.chat.isEmpty && !state.chatReplying
            && activeComposePrompt == nil && !state.projectPickerOpen ? unifiedNotchWidget : nil
        let composeCardsH: CGFloat = composeNotchWidget.map {
            model.composeNotchCardsHeight > 0 ? model.composeNotchCardsHeight : ($0.expandedMode == .nowPlaying ? 130 : 160)
        } ?? 0

        if model.isAgentHome || model.isComposing {
            let bodyW = model.isAgentHome ? homeBodyW : max(bubbleColW, composeNotchWidget.map(notchCardsW) ?? 0)
            let bodyH = model.isAgentHome ? homeBodyH : composerH + composeCardsH
            ear = 11
            outR = IslandTheme.Radius.composer
            dropW = isVerticalEdge ? bodyW : bodyW + ear * 2
            dropH = isHardwareNotch ? notchH + bodyH : (isVerticalEdge ? bodyH + ear * 2 : bodyH)
        } else if let notchWidget = unifiedNotchWidget, model.canvasMode == .notchWidgetExpanded || notchWidget.showsExpanded {
            ear = 12
            outR = 24
            dropW = min(screen.visibleFrame.width - 32, notchCardsW(notchWidget) + ear * 2)
            let measured = model.notchWidgetExpandedContentHeight
            dropH = measured > 0 ? max(tunedNotchH, measured) : tunedNotchH + (notchWidget.expandedMode == .nowPlaying ? 142 : 178)
        } else if let notchWidget = unifiedNotchWidget, model.canvasMode == .notchWidgetHUD || notchWidget.showsHUD {
            ear = 10
            outR = 14
            let baseW = isHardwareNotch ? tunedNotchW : 140
            dropW = baseW + 200 + ear * 2
            dropH = tunedNotchH
        } else if let notchWidget = unifiedNotchWidget, model.canvasMode == .notchWidgetPeek || notchWidget.showsPeek {
            ear = 11
            outR = 19
            let baseW = isHardwareNotch ? max(tunedNotchW + 164, 368) : 368
            dropW = baseW + ear * 2
            dropH = tunedNotchH + 54
        } else if model.isHovered {
            ear = 10
            if isHardwareNotch {
                let wingW = IslandTheme.Size.hoverWingWidth + (unifiedNotchWidget != nil ? 18 : 0)
                dropW = screen.notchWidth + wingW * 2 + ear * 2
                dropH = notchH + (showsExtra ? 22 : 0)
                outR = 14
            } else if isVerticalEdge {
                dropW = 36
                dropH = 106 + ear * 2
                outR = 18
            } else {
                dropW = 108 + ear * 2
                dropH = 36 + (showsExtra ? 20 : 0)
                outR = 18
            }
        } else {
            let showingBriefError = state.phase == .error && model.showsBriefError && hasErrorText
            ear = 10
            if isHardwareNotch {
                if showingBriefError {
                    dropW = max(screen.notchWidth + 68, 252) + ear * 2
                    dropH = notchH + 26
                    outR = 16
                } else if let notchWidget = compactNotchWidget, notchWidget.hasCompactLiveActivity {
                    let artworkPeek = model.notchWidgetArtworkHoverPeek && notchWidget.showsMediaCompact
                    dropW = tunedNotchW + (artworkPeek ? 148 : 128) + ear * 2
                    dropH = tunedNotchH + (artworkPeek ? 30 : 0)
                    outR = artworkPeek ? 19 : 14
                } else {
                    let extraW: CGFloat = state.phase == .acting ? 72 : 68
                    dropW = screen.notchWidth + extraW + ear * 2
                    dropH = notchH
                    outR = 14
                }
            } else if isVerticalEdge {
                outR = 18
                dropW = showingBriefError ? 220 : 36
                dropH = (showingBriefError ? 40 : 46) + ear * 2
            } else {
                dropH = 36
                outR = 18
                dropW = (showingBriefError ? 224 : 46) + ear * 2
            }
        }

        let panelW: CGFloat
        let panelH: CGFloat
        let originX: CGFloat
        let originY: CGFloat
        var bubbleMaxH: CGFloat = 0

        switch model.canvasMode {
        case .compose:
            let hasBubbles = state.projectPickerOpen || activeComposePrompt != nil || !state.chat.isEmpty || state.chatReplying || hasNudge
            let baseComposerH = isHardwareNotch ? (notchH + composerH + composeCardsH) : (isVerticalEdge ? (composerH + 22) : composerH)
            bubbleMaxH = hasBubbles
                ? MiniChatSizing.maxStackHeight(
                    isVerticalEdge: isVerticalEdge,
                    dropHeight: baseComposerH,
                    screenVisibleHeight: screen.visibleFrame.height
                )
                : 0
            let reservedH = MiniChatSizing.reservedStackHeight(
                measuredHeight: model.measuredBubbleStackHeight,
                maxStackHeight: bubbleMaxH,
                hasContent: hasBubbles
            )
            let stackReserve: CGFloat = hasBubbles ? (reservedH + IslandTheme.Spacing.bubbleStackOffset + 12) : 14

            if isVerticalEdge {
                panelW = bubbleColW + 38
                panelH = baseComposerH + stackReserve + 28
                originX = edge == .right ? (panelW - dropW) : 0
                originY = stackUp ? (panelH - dropH - 6) : 6
            } else {
                panelW = max(bubbleColW + 44, dropW + 24)
                panelH = baseComposerH + stackReserve + 18
                originX = (panelW - dropW) * 0.5
                originY = edge == .bottom ? panelH - dropH : 0
            }

        case .agentHome:
            let homeDropW = isVerticalEdge ? homeBodyW : (homeBodyW + 22)
            let homeDropH = isHardwareNotch ? (notchH + homeBodyH) : (isVerticalEdge ? (homeBodyH + 22) : homeBodyH)
            panelW = homeDropW + 24
            panelH = homeDropH + (isHardwareNotch ? 20 : 24)
            originX = isVerticalEdge ? (edge == .right ? panelW - dropW : 0) : (panelW - dropW) * 0.5
            originY = isVerticalEdge ? 12 : (edge == .bottom ? panelH - dropH : 0)

        case .hover:
            if isHardwareNotch {
                let extraWing: CGFloat = unifiedNotchWidget != nil ? 18 : 0
                let hoverW = screen.notchWidth + (IslandTheme.Size.hoverWingWidth + extraWing) * 2 + 20
                let hoverH = notchH + (showsExtra ? 22 : 0)
                panelW = hoverW + 32
                panelH = hoverH + 38
                originX = (panelW - dropW) * 0.5
                originY = 0
            } else if isVerticalEdge {
                let hoverH: CGFloat = 126
                panelW = 36 + 118
                panelH = hoverH + 24
                originX = edge == .right ? (panelW - dropW) : 0
                originY = hoverGrowsUp ? (panelH - dropH - 12) : 12
            } else {
                panelW = 128 + 32
                panelH = (showsExtra ? 56 : 36) + 38
                originX = (panelW - dropW) * 0.5
                originY = edge == .bottom ? panelH - dropH : 0
            }

        case .notchWidgetExpanded, .notchWidgetPeek, .notchWidgetHUD:
            panelW = dropW + 24
            panelH = dropH + 16
            originX = (panelW - dropW) * 0.5
            originY = 0

        case .nudge:
            bubbleMaxH = 120
            let stackReserve: CGFloat = bubbleMaxH + IslandTheme.Spacing.bubbleStackOffset + 8
            if isVerticalEdge {
                panelW = bubbleColW + 18
                panelH = max(dropH, 66) + stackReserve + 8
                originX = edge == .right ? (panelW - dropW) : 0
                originY = stackUp ? (panelH - dropH - 4) : 4
            } else {
                panelW = max(dropW, bubbleColW + 20)
                panelH = dropH + stackReserve
                originX = (panelW - dropW) * 0.5
                originY = edge == .bottom ? panelH - dropH : 0
            }

        case .compact, .dragging:
            panelW = dropW
            panelH = dropH
            originX = 0
            originY = 0
        }

        return IslandSurfaceLayout(
            dropWidth: dropW,
            dropHeight: dropH,
            earRadius: ear,
            outerCornerRadius: outR,
            panelSize: CGSize(width: ceil(panelW), height: ceil(panelH)),
            dropOriginInPanel: CGPoint(x: originX, y: originY),
            isHardwareNotch: isHardwareNotch,
            isFakeNotch: isFakeNotch,
            isVerticalEdge: isVerticalEdge,
            stackUp: stackUp,
            bubbleColumnWidth: bubbleColW,
            bubbleMaxHeight: bubbleMaxH,
            agentHomeMaxBodyHeight: homeMaxBodyH,
            showsExtraHoverInfo: showsExtra,
            hoverGrowsUp: hoverGrowsUp,
            composeNotchWidget: composeNotchWidget
        )
    }
}

final class DropPanel: NSPanel {
    var onDragStart: ((CGPoint) -> Void)?
    var onDragMove: ((CGPoint) -> Void)?
    var onDragEnd: ((CGPoint) -> Void)?
    var onCatch: ((CGPoint) -> Void)?
    var isFlying: (() -> Bool)?
    var canHandleCompactClick: (() -> Bool)?
    var onCompactClick: (() -> Void)?
    var onEscape: (() -> Void)?
    var onPaste: (() -> Bool)?
    var canStartDrag: (() -> Bool)?
    var onScrollWheel: ((NSEvent) -> Void)?
    var allowsKeyFocus: Bool = false

    private var mouseDownScreen: CGPoint?
    private var dragActive = false

    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53, allowsKeyFocus {
            onEscape?()
            return true
        }
        if allowsKeyFocus,
           let command = DropEditCommand.match(
               key: event.charactersIgnoringModifiers ?? "",
               modifiers: event.modifierFlags
           ) {
            if command == .paste, onPaste?() == true {
                return true
            }
            if dispatchEditAction(command.selector) {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    private func dispatchEditAction(_ action: Selector) -> Bool {
        if let responder = firstResponder, responder.tryToPerform(action, with: self) {
            return true
        }
        return NSApp.sendAction(action, to: nil, from: self)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let current = NSEvent.mouseLocation
            mouseDownScreen = current
            if isFlying?() == true {
                dragActive = true
                onCatch?(current)
            } else {
                dragActive = false
                super.sendEvent(event)
            }

        case .leftMouseDragged:
            guard let start = mouseDownScreen else {
                super.sendEvent(event)
                return
            }
            let current = NSEvent.mouseLocation
            if !dragActive {
                let distance = hypot(current.x - start.x, current.y - start.y)
                if distance >= 5, canStartDrag?() ?? true {
                    dragActive = true
                    onDragStart?(current)
                }
            }
            if dragActive {
                onDragMove?(current)
            } else {
                super.sendEvent(event)
            }

        case .leftMouseUp:
            let wasDragging = dragActive
            mouseDownScreen = nil
            dragActive = false
            if wasDragging {
                onDragEnd?(NSEvent.mouseLocation)
            } else {
                let allowCompactClick = canHandleCompactClick?() ?? true
                super.sendEvent(event)
                if allowCompactClick {
                    onCompactClick?()
                }
            }

        case .scrollWheel:
            onScrollWheel?(event)
            super.sendEvent(event)

        default:
            super.sendEvent(event)
        }
    }
}

private final class DisplayTick: NSObject {
    let onTick: (CADisplayLink) -> Void

    init(_ onTick: @escaping (CADisplayLink) -> Void) {
        self.onTick = onTick
    }

    @objc func tick(_ link: CADisplayLink) {
        onTick(link)
    }
}

@MainActor
public final class IslandController {
    public static let shared = IslandController()

    private static let placementKey = "friday.drop.placement.v1"

    private var panel: DropPanel?
    private var tucked = false
    private let tuckDriver = IslandTuckDriver()
    var panelFrame: CGRect { panel?.frame ?? .zero }
    private var state: AppState?
    private var model: IslandModel?
    private var screenObserver: NSObjectProtocol?
    private var globalMouseMonitor: Any?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var cancellables: Set<AnyCancellable> = []

    private var hoverOpenTimer: Timer?
    private var hoverCloseTimer: Timer?
    private var promptHoverExpandTimer: Timer?
    private var suppressPromptHoverUntilExit = false
    private var composeOpenedByHover = false
    private var hoverGuard = PointerHoverGuard()
    private var restingHead: CGRect = .zero
    private var seenPromptIDs: Set<String> = []
    private var noticeGlanceTask: Task<Void, Never>?
    private var tooltipTimer: Timer?
    private var errorPeekTimer: Timer?
    private var canvasShrinkTimer: Timer?
    private var composeRevealTimer: Timer?
    private var composeClosedAt: Date?
    private(set) var composeOpenedAt: Date?
    private static let freshChatAfter: TimeInterval = 60
    private var agentHomeRevealTimer: Timer?
    private var springTimer: Timer?
    private var springLink: CADisplayLink?
    private var springTicker: DisplayTick?
    private var flightTimer: Timer?
    private var cheerTimer: Timer?
    private var dockTimer: Timer?
    private var dockActiveUntil: TimeInterval = 0
    private var dragTracker = DragTracker()
    private let hoop = HoopOverlay()
    private var lastBounceHaptic: TimeInterval = 0
    private var travelHome: (placement: DropPlacement, screen: ScreenMetrics)?
    private var forcedHover = false
    private var forcedCompose = false
    private var forcedAgentHome = false
    private var persistPlacement = true
    private var headHeight: CGFloat = 0
    private var notchWidgetEyeTask: Task<Void, Never>?
    private var notchWidgetRevealTimer: Timer?
    private var lastNotchWidgetExpanded = false
    private var lastNotchWidgetHUDSeq = 0
    private var lastNotchWidgetPeekSeq = 0
    private var lastNotchWidgetMode: NotchWidgetExpandedMode = .duo
    private var lastNotchWidgetTrackFlip = 0
    private var notchWidgetCloseTask: Task<Void, Never>?
    private var notchWidgetTrackPeekTimer: Timer?
    private var lastSwipeAt: TimeInterval = 0

    public init() {}

    var surfaceHeight: CGFloat {
        guard let state, let model else { return 0 }
        return IslandSurfaceLayout.resolve(state: state, model: model).dropHeight
    }

    var showsCard: Bool {
        model?.isComposing == true
    }

    var cardPinned: Bool {
        guard let model else { return false }
        return !model.composeDraft.isEmpty
            || !model.composeImages.isEmpty
            || !model.composeFiles.isEmpty
            || !model.promptNoteDraft.isEmpty
            || !model.promptAnswers.isEmpty
    }

    public var isAgentHomeOpen: Bool {
        model?.isAgentHome == true
    }

    public var placement: DropPlacement {
        model?.placement ?? Self.loadPlacement()
    }

    public var isFlying: Bool {
        model?.isFlying == true
    }

    public var hoopStreak: Int {
        hoop.streak
    }

    public var screenFrame: CGRect {
        model?.screen.screenFrame ?? ScreenMetrics.fallback.screenFrame
    }

    public var visibleFrame: CGRect {
        model?.screen.visibleFrame ?? ScreenMetrics.fallback.visibleFrame
    }

    public var currentFrame: CGRect {
        guard let panel, let state, let model else { return panel?.frame ?? .zero }
        let layout = IslandSurfaceLayout.resolve(state: state, model: model)
        let baseFrame = model.isTuckAnimating
            ? computeFrame(layout: layout, placement: model.placement, screen: model.screen)
            : panel.frame
        return dropScreenRect(panelFrame: baseFrame, layout: layout)
    }

    public func install(state: AppState) {
        guard panel == nil else { return }
        self.state = state

        let saved = Self.loadPlacement()
        let resolvedScreen = ScreenMetrics.resolve(screenID: saved.screenID)
        var initialPlacement = saved
        initialPlacement.screenID = resolvedScreen.screenID
        initialPlacement = BallPhysics.normalizePlacement(initialPlacement, on: resolvedScreen)
        if initialPlacement != saved {
            Self.savePlacement(initialPlacement)
        }

        let model = IslandModel(placement: initialPlacement, screen: resolvedScreen)
        self.model = model

        let layout = IslandSurfaceLayout.resolve(state: state, model: model)
        let frame = computeFrame(layout: layout, placement: initialPlacement, screen: resolvedScreen)

        let panel = DropPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        panel.canStartDrag = { [weak self] in
            guard let self, let model = self.model else { return true }
            return !model.isComposing && !model.isAgentHome && model.canvasMode != .notchWidgetExpanded
        }
        panel.canHandleCompactClick = { [weak self] in
            guard let self, let model = self.model else { return false }
            return !model.isHovered && !model.isComposing && !model.isAgentHome && !model.isOrb
                && model.canvasMode != .notchWidgetExpanded && model.canvasMode != .notchWidgetPeek && model.canvasMode != .notchWidgetHUD
        }
        panel.onScrollWheel = { [weak self] event in
            self?.handleNotchWidgetScrollWheel(event)
        }
        panel.isFlying = { [weak self] in
            self?.model?.isFlying == true
        }
        panel.onCatch = { [weak self] pt in
            self?.catchBall(at: pt)
        }
        panel.onDragStart = { [weak self] pt in
            self?.beginDrag(at: pt)
        }
        panel.onDragMove = { [weak self] pt in
            self?.updateDrag(to: pt)
        }
        panel.onDragEnd = { [weak self] pt in
            self?.endDrag(at: pt)
        }
        panel.onCompactClick = { [weak self] in
            self?.handleCompactClick()
        }
        panel.onEscape = { [weak self] in
            self?.handleEscape()
        }
        panel.onPaste = { [weak self] in
            self?.handleComposePaste() ?? false
        }

        let rootView = IslandRootView(
            state: state,
            model: model,
            onLayoutNeeded: { [weak self] in
                self?.relayout(animated: false)
            },
            onFaceClick: { [weak self] in
                self?.handleFaceClick()
            },
            onNudgeClick: { [weak self] in
                self?.openCompose(animated: true, focus: true)
            },
            onHoverActionChanged: { [weak self] action in
                if action != nil { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
                self?.handleHoveredActionChanged(action)
            },
            onCloseCompose: { [weak self] in
                self?.closeCompose(dismissViewedFinished: true)
            },
            onCloseAgentHome: { [weak self] in
                self?.closeAgentHome()
            },
            onAgentHomeQuickAction: { [weak self] action in
                self?.handleAgentHomeQuickAction(action)
            },
            onOpenAgentPrompt: { [weak self] id in
                self?.openAgentPrompt(itemID: id, animated: true, focus: true)
            },
            onOpenFridayPrompt: { [weak self] id in
                self?.openAgentPrompt(itemID: id, animated: true, focus: true)
            },
            onPromptFocus: { [weak self] in
                self?.focusComposePanel()
            },
            onPromptSelectIndex: { [weak self] index in
                self?.selectPromptIndex(index)
            },
            onPromptStepBack: { [weak self] in
                self?.stepPromptBack()
            },
            onPromptStepNext: { [weak self] in
                self?.stepPromptNext()
            },
            onPromptSubmit: { [weak self] in
                self?.submitActivePrompt()
            },
            onPromptDismiss: { [weak self] id in
                self?.dismissPrompt(id: id)
            },
            onPromptDismissAll: { [weak self] in
                self?.dismissAllPrompts()
            },
            onPromptLeaveUnread: state.canLeavePromptUnread ? { [weak self] in
                self?.closeCompose(dismissViewedFinished: false)
            } : nil,
            onToggleNotchWidget: { [weak self] in
                self?.toggleNotchWidgetFromUI()
            },
            onCloseNotchWidget: { [weak self] in
                self?.collapseNotchWidget()
            },
            onNotchWidgetAction: { [weak self] action, payload in
                self?.handleNotchWidgetAction(action, payload: payload)
            },
            onArtworkHoverPeekChanged: { [weak self] active in
                self?.setArtworkHoverPeek(active)
            },
            onNotchWidgetContentHeight: { [weak self] height in
                self?.setNotchWidgetContentHeight(height)
            },
            onComposeNotchCardsHeight: { [weak self] height in
                guard let model = self?.model, abs(model.composeNotchCardsHeight - height) > 0.5 else { return }
                model.composeNotchCardsHeight = height
            }
        )
        let hostingView = NSHostingView(rootView: rootView.onDrop(of: [.fileURL, .url], isTargeted: nil) { [weak state] providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { state?.saveDropped(url) }
                }
            }
            return !providers.isEmpty
        })
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hostingView

        panel.orderFrontRegardless()
        self.panel = panel

        if self === Self.shared {
            AgentEyesController.shared.install(state: state)
            AgentEyesController.shared.onSelectAgent = { [weak self] id in
                self?.toggleAgentPrompt(id: id)
            }
            syncAgentWallAnchor()
        }

        bindState(state, model: model)
        installMonitors()
        startDockTracking()
        updateVisibility(immediate: true)
    }

    public func remove() {
        cancelTimers()
        stopSpring()
        stopFlight()
        tuckDriver.cancel()
        dockTimer?.invalidate()
        noticeGlanceTask?.cancel()
        hoop.hide(animated: false)
        [globalMouseMonitor, globalClickMonitor, localClickMonitor, localMouseMonitor, localKeyMonitor].compactMap { $0 }.forEach(NSEvent.removeMonitor)
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        cancellables.removeAll()
        panel?.orderOut(nil)
        panel = nil
        model = nil
        state = nil
        leaveHeads()
    }

    public func setPlacement(_ placement: DropPlacement, animated: Bool = false, persist: Bool = true) {
        self.persistPlacement = persist
        guard let model else { return }
        applyPlacement(placement, to: model, persist: persist)
        relayout(animated: animated)
    }

    public var isTraveling: Bool {
        model?.travel != nil
    }

    public func arrive(from start: CGPoint, to placement: DropPlacement, persist: Bool = false) {
        self.persistPlacement = persist
        guard let panel, let model else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            setPlacement(placement, animated: false, persist: persist)
            return
        }
        applyPlacement(placement, to: model, persist: persist)
        let fromScreen = ScreenMetrics.screenContaining(point: start)
        panel.orderFrontRegardless()
        fly(panel, from: start, fromScreen: fromScreen)
    }

    private func applyPlacement(_ placement: DropPlacement, to model: IslandModel, persist: Bool) {
        stopSpring()
        stopFlight()
        model.isDragging = false
        model.isFlying = false
        model.travel = nil
        model.flightVelocity = .zero
        model.bounceSquash = 0
        let targetScreen = ScreenMetrics.resolve(screenID: placement.screenID.isEmpty ? model.screen.screenID : placement.screenID)
        var resolved = placement
        resolved.screenID = targetScreen.screenID
        resolved = BallPhysics.normalizePlacement(resolved, on: targetScreen)
        model.screen = targetScreen
        model.placement = resolved
        if persist {
            Self.savePlacement(resolved)
        }
    }

    public func setEdge(_ edge: DropEdge, fraction: CGFloat = 0.5, persist: Bool = true) {
        let screenID = model?.screen.screenID ?? ScreenMetrics.resolve(screenID: nil).screenID
        setPlacement(DropPlacement(edge: edge, fraction: fraction, screenID: screenID), animated: false, persist: persist)
    }

    public func setForcedHover(_ hovered: Bool, action: DropAction? = nil, showTooltip: Bool = true) {
        forcedHover = hovered
        forcedCompose = false
        forcedAgentHome = false
        cancelTimers()
        guard let model else { return }
        model.isComposing = false
        model.composeShowsPrompt = false
        model.composeContentShown = false
        model.isAgentHome = false
        model.agentHomeContentShown = false
        model.bubblesVisible = false
        model.bubblesExiting = false
        panel?.allowsKeyFocus = false
        model.isPointerOver = hovered
        model.canvasMode = hovered ? .hover : desiredRestCanvasMode()
        model.isHovered = hovered
        model.hoverIconsShown = hovered
        model.hoveredAction = hovered ? action : nil
        model.visibleTooltipAction = (hovered && showTooltip) ? action : nil
        relayout(animated: false)
    }

    public func setForcedCompose(_ open: Bool, draft: String = "", focus: Bool = false, forPrompt: Bool = false, promptID: String? = nil) {
        forcedCompose = open
        forcedHover = false
        forcedAgentHome = false
        cancelTimers()
        guard let model else { return }
        model.isHovered = false
        model.hoverIconsShown = false
        model.hoveredAction = nil
        model.visibleTooltipAction = nil
        model.isAgentHome = false
        model.agentHomeContentShown = false
        model.isPointerOver = open
        let allPrompts = state?.allPrompts ?? []
        model.composeShowsPrompt = open && forPrompt && !allPrompts.isEmpty
        if model.composeShowsPrompt {
            if let promptID, let idx = allPrompts.firstIndex(where: { $0.id == promptID }) {
                model.selectedPromptIndex = idx
                model.activePromptID = promptID
                model.resetPromptDrafts(for: promptID)
            } else if let item = activePromptItem() {
                model.activePromptID = item.id
                model.resetPromptDrafts(for: item.id)
            }
        } else {
            model.activePromptID = nil
        }
        model.composeDraft = draft
        model.shouldFocusComposeInput = focus
        if open {
            model.canvasMode = .compose
            model.isComposing = true
            model.composeContentShown = true
            model.bubblesExiting = false
            model.bubblesVisible = true
            panel?.allowsKeyFocus = focus
        } else {
            model.isComposing = false
            model.composeShowsPrompt = false
            model.activePromptID = nil
            model.composeContentShown = false
            model.bubblesVisible = false
            model.bubblesExiting = false
            model.canvasMode = desiredRestCanvasMode()
            panel?.allowsKeyFocus = false
        }
        relayout(animated: false)
    }

    public func setForcedAgentHome(_ open: Bool) {
        forcedAgentHome = open
        forcedHover = false
        forcedCompose = false
        cancelTimers()
        guard let model else { return }
        model.isHovered = false
        model.hoverIconsShown = false
        model.hoveredAction = nil
        model.visibleTooltipAction = nil
        model.isComposing = false
        model.composeShowsPrompt = false
        model.composeContentShown = false
        model.activePromptID = nil
        model.bubblesVisible = false
        model.bubblesExiting = false
        model.isPointerOver = open
        if open {
            model.agentHomeFilter = .all
            model.measuredAgentHomeHeight = estimatedAgentHomeHeight()
            model.canvasMode = .agentHome
            model.isAgentHome = true
            model.agentHomeContentShown = true
            panel?.allowsKeyFocus = false
        } else {
            model.isAgentHome = false
            model.agentHomeContentShown = false
            model.canvasMode = desiredRestCanvasMode()
            panel?.allowsKeyFocus = false
        }
        relayout(animated: false)
    }

    public func openAgentHome(animated: Bool = true, focus: Bool = true) {
        guard let panel, let model, !model.isOrb else { return }
        hoop.hide(animated: true)
        cancelTimers()
        forcedHover = false
        forcedCompose = false

        model.isComposing = false
        model.composeShowsPrompt = false
        model.composeContentShown = false
        model.activePromptID = nil
        model.bubblesVisible = false
        model.bubblesExiting = false
        model.hoveredAction = nil
        model.visibleTooltipAction = nil
        model.isPointerOver = true
        model.lastTransitionWasClose = false
        model.agentHomeFilter = .all
        model.measuredAgentHomeHeight = estimatedAgentHomeHeight()
        cancelNoticeGlance()

        let needsCanvasGrow = model.canvasMode != .agentHome
        if needsCanvasGrow {
            model.canvasMode = .agentHome
            relayout(animated: false)
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let enterHome: () -> Void = { [weak self] in
            guard let self, let model = self.model else { return }
            model.canvasMode = .agentHome
            model.isHovered = false
            model.hoverIconsShown = false
            withAnimation(reduceMotion ? IslandTheme.Motion.reducedMotion : IslandTheme.Motion.composeOpenSpring) {
                model.isAgentHome = true
            }
            if animated && !reduceMotion {
                model.agentHomeContentShown = false
                self.agentHomeRevealTimer = Timer.scheduledTimer(withTimeInterval: IslandTheme.Motion.contentRevealDelay, repeats: false) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, let model = self.model, model.isAgentHome else { return }
                        model.agentHomeContentShown = true
                    }
                }
            } else {
                model.agentHomeContentShown = true
            }

            if focus {
                panel.allowsKeyFocus = true
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
            } else {
                panel.orderFrontRegardless()
            }
            self.relayout(animated: false)
        }

        if needsCanvasGrow && animated {
            Task { @MainActor in
                enterHome()
            }
        } else {
            enterHome()
        }
    }

    public func closeAgentHome() {
        guard let panel, let model, model.isAgentHome else { return }
        guard !forcedAgentHome else { return }
        agentHomeRevealTimer?.invalidate()
        agentHomeRevealTimer = nil
        canvasShrinkTimer?.invalidate()
        canvasShrinkTimer = nil

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        model.lastTransitionWasClose = true
        model.agentHomeContentShown = false
        panel.allowsKeyFocus = false
        panel.resignKey()

        withAnimation(reduceMotion ? IslandTheme.Motion.reducedMotion : IslandTheme.Motion.composeCloseSpring) {
            model.isAgentHome = false
        }
        syncAgentWallAnchor()

        let settleDelay = reduceMotion ? 0.24 : 0.48
        canvasShrinkTimer = Timer.scheduledTimer(withTimeInterval: settleDelay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let model = self.model, !model.isAgentHome, !model.isComposing, !model.isHovered else { return }
                model.isPointerOver = false
                model.canvasMode = self.desiredRestCanvasMode()
                self.relayout(animated: false)
            }
        }
    }

    private func estimatedAgentHomeHeight() -> CGFloat {
        guard let state, let model else { return 210 }
        let isHardwareNotch = model.placement.edge == .notch && model.screen.hasNotch
        let headerH: CGFloat = isHardwareNotch ? 0 : 39
        guard state.hasAnyAgents else {
            let fridayH: CGFloat = state.fridayPrompts.isEmpty ? 0 : 56
            return headerH + fridayH + 178
        }
        let filterH: CGFloat = 34
        let fridayH: CGFloat = state.fridayPrompts.isEmpty ? 0 : 56
        let waitCount = state.waitingAgentPrompts.count
        let runCount = state.activeRunningAgents.count
        let finCount = state.finishedAgentPrompts.count
        let waitH = waitCount == 0 ? 0 : (22 + CGFloat(waitCount) * 58)
        let runH = runCount == 0 ? 0 : (22 + CGFloat(runCount) * 66)
        let finH = finCount == 0 ? 0 : (22 + CGFloat(finCount) * 58)
        let sections = (waitCount == 0 ? 0 : 1) + (runCount == 0 ? 0 : 1) + (finCount == 0 ? 0 : 1)
        let gaps = CGFloat(max(0, sections - 1)) * 12 + 24
        return min(IslandTheme.Size.agentHomeMaxBodyHeight, max(IslandTheme.Size.agentHomeMinBodyHeight, headerH + filterH + fridayH + waitH + runH + finH + gaps))
    }

    public func setForcedPromptExpanded(_ expanded: Bool) {
        setForcedCompose(expanded, draft: "", focus: expanded, forPrompt: expanded)
    }

    public func setForcedAgentPromptOpen(index: Int) {
        guard let state else { return }
        let docked = state.dockedAgentPrompts
        guard !docked.isEmpty else { return }
        let clamped = min(max(0, index), docked.count - 1)
        setForcedCompose(true, draft: "", focus: false, forPrompt: true, promptID: docked[clamped].id)
    }

    public func openAgentPrompt(itemID: String, animated: Bool = true, focus: Bool = true) {
        guard let state, state.allPrompts.contains(where: { $0.id == itemID }) else { return }
        openCompose(animated: animated, focus: focus, forPrompt: true, promptID: itemID)
    }

    private func toggleAgentPrompt(id: String) {
        guard let model else { return }
        if model.isComposing && model.composeShowsPrompt && model.activePromptID == id && !forcedCompose {
            closeCompose(dismissViewedFinished: false)
        } else {
            openAgentPrompt(itemID: id, animated: true, focus: true)
        }
    }

    public func triggerAnimatedHover(after delay: TimeInterval, action: DropAction? = nil) {
        forcedHover = true
        forcedCompose = false
        forcedAgentHome = false
        cancelTimers()
        guard let model else { return }
        model.isHovered = false
        model.hoverIconsShown = false
        model.isComposing = false
        model.isAgentHome = false
        model.agentHomeContentShown = false
        model.isPointerOver = false
        model.hoveredAction = nil
        model.visibleTooltipAction = nil
        model.canvasMode = .hover
        relayout(animated: false)

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let model = self.model else { return }
                model.isPointerOver = true
                model.lastTransitionWasClose = false
                withAnimation(IslandTheme.Motion.hoverSpring) {
                    model.isHovered = true
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let model = self.model, model.isHovered else { return }
                        model.hoverIconsShown = true
                    }
                }
                if let action {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                        MainActor.assumeIsolated {
                            self?.model?.hoveredAction = action
                            self?.model?.visibleTooltipAction = action
                        }
                    }
                }
            }
        }
    }

    public func triggerAnimatedCompose(after delay: TimeInterval, draft: String = "") {
        forcedCompose = true
        forcedHover = false
        forcedAgentHome = false
        cancelTimers()
        guard let model else { return }
        model.isHovered = false
        model.isComposing = false
        model.isAgentHome = false
        model.agentHomeContentShown = false
        model.composeContentShown = false
        model.bubblesVisible = false
        model.bubblesExiting = false
        model.composeDraft = draft
        model.shouldFocusComposeInput = false
        model.canvasMode = .compose
        relayout(animated: false)

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                self?.openCompose(animated: true, focus: false)
            }
        }
    }

    public func showDemoHoop(edge: DropEdge = .right) {
        guard let model else { return }
        _ = hoop.show(on: model.screen, edge: edge)
        hoop.touchInteraction()
    }

    public func launchDemoThrow(from origin: CGPoint? = nil, velocity: CGVector, autoDismissHoop: Bool = false) {
        guard let model else { return }
        let start = origin ?? CGPoint(
            x: model.screen.visibleFrame.midX,
            y: model.screen.visibleFrame.midY
        )
        startFlight(from: start, velocity: velocity, allowAutoDismiss: autoDismissHoop)
    }

    public func simulateCatch(at point: CGPoint) {
        catchBall(at: point)
    }

    public func openCompose(animated: Bool = true, focus: Bool = true, forPrompt: Bool = false, promptID: String? = nil) {
        openCompose(animated: animated, focus: focus, forPrompt: forPrompt, promptID: promptID, openedByHover: false)
    }

    private func openCompose(animated: Bool = true, focus: Bool = true, forPrompt: Bool = false, promptID: String? = nil, openedByHover: Bool) {
        guard let panel, let model, let state, !model.isOrb, claimHeadCard(explicit: focus) else { return }
        if !model.isComposing {
            restingHead = currentFrame
            composeOpenedAt = Date()
            composeOpenedByHover = openedByHover
        } else if !openedByHover {
            composeOpenedByHover = false
        }
        hoop.hide(animated: true)
        cancelTimers()
        forcedAgentHome = false
        model.isAgentHome = false
        model.agentHomeContentShown = false

        let allPrompts = state.allPrompts
        let showPrompt = forPrompt && !allPrompts.isEmpty
        if showPrompt {
            let idx: Int
            if let promptID, let matched = allPrompts.firstIndex(where: { $0.id == promptID }) {
                idx = matched
            } else {
                idx = min(max(0, model.selectedPromptIndex), allPrompts.count - 1)
            }
            model.selectedPromptIndex = idx
            let item = allPrompts[idx]
            model.activePromptID = item.id
            state.markPromptInteracted(item.id)
            cancelNoticeGlance()
            if model.activePromptDraftID != item.id {
                model.resetPromptDrafts(for: item.id)
            }
        } else {
            if model.composeShowsPrompt {
                model.measuredBubbleStackHeight = 0
            }
            model.activePromptID = nil
            if !model.isComposing, let closed = composeClosedAt, Date().timeIntervalSince(closed) > Self.freshChatAfter,
               !state.chat.isEmpty, !state.chatReplying, state.fridayPrompts.isEmpty {
                state.newChat()
            }
        }

        model.composeShowsPrompt = showPrompt
        model.hoveredAction = nil
        model.visibleTooltipAction = nil
        model.isPointerOver = true
        model.shouldFocusComposeInput = focus
        model.lastTransitionWasClose = false
        model.bubblesExiting = false

        let needsCanvasGrow = model.canvasMode != .compose
        if needsCanvasGrow {
            model.canvasMode = .compose
            relayout(animated: false)
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let enterCompose: () -> Void = { [weak self] in
            guard let self, let model = self.model else { return }
            model.canvasMode = .compose
            model.isHovered = false
            model.hoverIconsShown = false
            withAnimation(reduceMotion ? IslandTheme.Motion.reducedMotion : IslandTheme.Motion.composeOpenSpring) {
                model.isComposing = true
            }
            if animated && !reduceMotion {
                model.composeContentShown = false
                model.bubblesVisible = false
                self.composeRevealTimer = Timer.scheduledTimer(withTimeInterval: IslandTheme.Motion.contentRevealDelay, repeats: false) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, let model = self.model, model.isComposing else { return }
                        model.composeContentShown = true
                        model.bubblesVisible = true
                    }
                }
            } else {
                model.composeContentShown = true
                model.bubblesVisible = true
            }

            if focus {
                panel.allowsKeyFocus = true
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
                model.composeFocusTick += 1
            } else if showPrompt {
                panel.allowsKeyFocus = true
                panel.makeKeyAndOrderFront(nil)
            } else {
                panel.orderFrontRegardless()
            }
            self.relayout(animated: false)
        }

        if needsCanvasGrow && animated {
            Task { @MainActor in
                enterCompose()
            }
        } else {
            enterCompose()
        }
    }

    public func closeCompose(dismissViewedFinished: Bool = false) {
        guard let panel, let model, model.isComposing else { return }
        guard !forcedCompose else { return }
        composeClosedAt = Date()
        composeOpenedByHover = false
        composeRevealTimer?.invalidate()
        composeRevealTimer = nil
        canvasShrinkTimer?.invalidate()
        canvasShrinkTimer = nil

        let wasPrompt = model.composeShowsPrompt
        let viewedFinishedID: String? = {
            guard dismissViewedFinished, wasPrompt, let item = activePromptItem(), item.kind == .agentFinished else { return nil }
            return item.id
        }()
        if wasPrompt {
            suppressPromptHoverUntilExit = true
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        model.lastTransitionWasClose = true
        model.composeContentShown = false
        model.bubblesExiting = true
        model.bubblesVisible = false
        panel.allowsKeyFocus = false
        panel.resignKey()

        withAnimation(reduceMotion ? IslandTheme.Motion.reducedMotion : IslandTheme.Motion.composeCloseSpring) {
            model.isComposing = false
        }

        if let viewedFinishedID {
            AgentEyesController.shared.prepareDeparture(itemID: viewedFinishedID, backToWork: false)
            state?.handlePromptDismissal(viewedFinishedID)
        }
        model.activePromptID = nil
        syncAgentWallAnchor()

        let settleDelay = reduceMotion ? 0.24 : 0.48
        canvasShrinkTimer = Timer.scheduledTimer(withTimeInterval: settleDelay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let model = self.model, !model.isComposing, !model.isAgentHome, !model.isHovered else { return }
                model.bubblesExiting = false
                model.composeShowsPrompt = false
                model.isPointerOver = false
                model.canvasMode = self.desiredRestCanvasMode()
                self.relayout(animated: false)
                self.followPointerScreen(NSEvent.mouseLocation)
            }
        }
    }

    private func desiredRestCanvasMode() -> DropCanvasMode {
        guard let state else { return .compact }
        if model?.placement.edge == .notch, state.phase == .idle, let notchWidget = state.notchWidget {
            if notchWidget.showsExpanded { return .notchWidgetExpanded }
            if notchWidget.showsHUD { return .notchWidgetHUD }
            if notchWidget.showsPeek { return .notchWidgetPeek }
        }
        if !state.fridayPrompts.isEmpty { return .compact }
        if !state.nudge.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .nudge }
        return .compact
    }

    private func cancelTimers() {
        hoverOpenTimer?.invalidate()
        hoverOpenTimer = nil
        hoverCloseTimer?.invalidate()
        hoverCloseTimer = nil
        promptHoverExpandTimer?.invalidate()
        promptHoverExpandTimer = nil
        tooltipTimer?.invalidate()
        tooltipTimer = nil
        canvasShrinkTimer?.invalidate()
        canvasShrinkTimer = nil
        composeRevealTimer?.invalidate()
        composeRevealTimer = nil
        agentHomeRevealTimer?.invalidate()
        agentHomeRevealTimer = nil
    }

    public func setForcedNotchWidget(_ notchWidget: NotchWidgetState?) {
        guard let state, let model else { return }
        state.notchWidget = notchWidget
        handleNotchWidgetStateChanged(notchWidget, model: model, animated: false)
        relayout(animated: false)
    }

    private func toggleNotchWidgetFromUI() {
        guard let state, let model else { return }
        let currentlyOpen = state.notchWidget?.expanded == true
        if !currentlyOpen, model.placement.edge == .notch, model.screen.hasNotch {
            openCompose(animated: true, focus: true)
            return
        }
        closeHover()
        if var notchWidget = state.notchWidget {
            notchWidget.expanded = !currentlyOpen
            state.notchWidget = notchWidget
        }
        state.performNotchWidgetAction("expand", ["open": !currentlyOpen])
    }

    private func collapseNotchWidget() {
        guard let state, state.notchWidget?.expanded == true else { return }
        if var notchWidget = state.notchWidget {
            notchWidget.expanded = false
            state.notchWidget = notchWidget
        }
        state.performNotchWidgetAction("expand", ["open": false])
    }

    private func selectNotchWidgetMode(_ mode: NotchWidgetExpandedMode) {
        guard let state else { return }
        if var notchWidget = state.notchWidget {
            notchWidget.expandedMode = mode
            state.notchWidget = notchWidget
        }
        triggerNotchWidgetEyeAnimation(.tabGlance(mode), duration: 0.45)
        state.performNotchWidgetAction("set_mode", ["mode": mode.rawValue])
    }

    private func handleNotchWidgetAction(_ action: String, payload: [String: Any]) {
        guard let state else { return }
        if action == "dismiss_peek" {
            if var notchWidget = state.notchWidget {
                notchWidget.peek.active = false
                state.notchWidget = notchWidget
            }
        }
        state.performNotchWidgetAction(action, payload)
    }

    private func setNotchWidgetContentHeight(_ height: CGFloat) {
        guard let model, abs(model.notchWidgetExpandedContentHeight - height) > 0.5 else { return }
        model.notchWidgetExpandedContentHeight = height
        if model.canvasMode == .notchWidgetExpanded { relayout(animated: true) }
    }

    private func setArtworkHoverPeek(_ active: Bool) {
        guard let model, model.canvasMode == .compact else { return }
        guard model.notchWidgetArtworkHoverPeek != active else { return }
        model.notchWidgetArtworkHoverPeek = active
        if active {
            triggerNotchWidgetEyeAnimation(.artworkPeekRead, duration: 2.0)
        } else if model.notchWidgetEyeAnimation == .artworkPeekRead {
            model.notchWidgetEyeAnimation = .idle
        }
        relayout(animated: true)
    }

    private func handleNotchWidgetScrollWheel(_ event: NSEvent) {
        guard let state, let model, let notchWidget = state.notchWidget, notchWidget.enabled, !notchWidget.isSuppressedByContext else { return }
        guard model.placement.edge == .notch, state.phase == .idle, !model.isComposing, !model.isAgentHome, !model.isOrb else { return }
        guard event.momentumPhase == [] else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSwipeAt > 0.30 else { return }

        let dirSign: CGFloat = notchWidget.naturalMovement ? 1.0 : -1.0
        let dy = event.scrollingDeltaY * dirSign
        let dx = event.scrollingDeltaX * dirSign

        if abs(dy) > 10 && abs(dy) > abs(dx) * 1.3 {
            lastSwipeAt = now
            if dy < -10 {
                if notchWidget.expanded && notchWidget.swipeToCycleActivity {
                    let order = NotchWidgetExpandedMode.allCases
                    let idx = order.firstIndex(of: notchWidget.expandedMode) ?? 0
                    selectNotchWidgetMode(order[(idx + 1) % order.count])
                } else if !notchWidget.expanded && notchWidget.swipeToToggle {
                    toggleNotchWidgetFromUI()
                }
            } else if dy > 10 {
                if notchWidget.showsPeek && notchWidget.swipeToDismiss {
                    handleNotchWidgetAction("dismiss_peek", payload: [:])
                } else if notchWidget.expanded && notchWidget.swipeToToggle {
                    collapseNotchWidget()
                }
            }
        } else if abs(dx) > 12 && abs(dx) > abs(dy) * 1.4 && notchWidget.swipeToSkip && notchWidget.media.active {
            lastSwipeAt = now
            let goNext = dx < 0
            triggerNotchWidgetEyeAnimation(.swipeDart(goNext ? 1.0 : -1.0), duration: 0.38)
            state.performNotchWidgetAction(goNext ? "media_next" : "media_previous", [:])
        }
    }

    private func handleNotchWidgetStateChanged(_ notchWidget: NotchWidgetState?, model: IslandModel, animated: Bool) {
        guard let state else { return }
        if self === Self.shared {
            panel?.sharingType = (notchWidget?.enabled == true && notchWidget?.hideFromScreenCapture == true) ? .none : .readOnly
            NotchWidgetFallbackController.shared.sync(state: state, fridayEdge: model.placement.edge, screen: model.screen)
            NotchWidgetLockScreenController.shared.sync(state: state)
        }
        guard model.placement.edge == .notch else {
            if model.canvasMode == .notchWidgetExpanded || model.canvasMode == .notchWidgetPeek || model.canvasMode == .notchWidgetHUD {
                model.canvasMode = desiredRestCanvasMode()
                relayout(animated: animated)
            }
            return
        }
        guard state.phase == .idle, !model.isComposing, !model.isAgentHome, !model.isOrb else { return }

        let nowExpanded = notchWidget?.showsExpanded == true
        let nowHUD = notchWidget?.showsHUD == true
        let nowPeek = notchWidget?.showsPeek == true
        let hudSeq = notchWidget?.hud.sequence ?? 0
        let peekSeq = notchWidget?.peek.sequence ?? 0
        let mode = notchWidget?.expandedMode ?? .duo

        if nowExpanded && !lastNotchWidgetExpanded {
            notchWidgetCloseTask?.cancel()
            notchWidgetCloseTask = nil
            model.notchWidgetClosing = false
            model.isHovered = false
            model.hoverIconsShown = false
            model.notchWidgetArtworkHoverPeek = false
            model.notchWidgetContentShown = false
            model.notchWidgetEyeBounceTick += 1
            runNotchWidgetOpenEyeChoreography(mode: mode)
            notchWidgetRevealTimer?.invalidate()
            notchWidgetRevealTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.model?.notchWidgetContentShown = true
                }
            }
        } else if !nowExpanded && lastNotchWidgetExpanded {
            notchWidgetRevealTimer?.invalidate()
            notchWidgetRevealTimer = nil
            model.notchWidgetContentShown = false
            if model.canvasMode == .notchWidgetExpanded { model.notchWidgetClosing = true }
            NotchWidgetBackdrop.shared.hide()
            triggerNotchWidgetEyeAnimation(.closingBlink, duration: 0.22)
        } else if nowExpanded && mode != lastNotchWidgetMode {
            triggerNotchWidgetEyeAnimation(.tabGlance(mode), duration: 0.45)
        } else if nowHUD && (hudSeq != lastNotchWidgetHUDSeq || (notchWidget?.hud.edgeStretch ?? 0) > 0.01) {
            if let hud = notchWidget?.hud, hud.edgeStretch > 0.01, hud.edgeDirection != 0 {
                triggerNotchWidgetEyeAnimation(.hudEdgeLean(CGFloat(hud.edgeDirection)), duration: 0.35)
            } else {
                triggerNotchWidgetEyeAnimation(.hudGlance, duration: 1.1)
            }
        } else if nowPeek && peekSeq != lastNotchWidgetPeekSeq {
            model.notchWidgetEyeBounceTick += 1
            triggerNotchWidgetEyeAnimation(.peekReact, duration: 1.4)
        }

        let trackFlip = notchWidget?.media.artworkFlipCount ?? 0
        if trackFlip != lastNotchWidgetTrackFlip {
            lastNotchWidgetTrackFlip = trackFlip
            if notchWidget?.showsMediaCompact == true && !nowExpanded && !nowHUD && !nowPeek {
                setArtworkHoverPeek(true)
                notchWidgetTrackPeekTimer?.invalidate()
                notchWidgetTrackPeekTimer = Timer.scheduledTimer(withTimeInterval: 2.2, repeats: false) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.setArtworkHoverPeek(false)
                    }
                }
            }
        }

        lastNotchWidgetExpanded = nowExpanded
        lastNotchWidgetHUDSeq = hudSeq
        lastNotchWidgetPeekSeq = peekSeq
        lastNotchWidgetMode = mode

        let nextCanvas: DropCanvasMode
        if nowExpanded {
            nextCanvas = .notchWidgetExpanded
        } else if nowHUD {
            nextCanvas = .notchWidgetHUD
        } else if nowPeek {
            nextCanvas = .notchWidgetPeek
        } else if model.isHovered {
            nextCanvas = .hover
        } else {
            nextCanvas = desiredRestCanvasMode()
        }

        if model.notchWidgetClosing && !nowExpanded {
            if notchWidgetCloseTask == nil {
                notchWidgetCloseTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(170))
                    guard !Task.isCancelled, let self, let model = self.model else { return }
                    self.notchWidgetCloseTask = nil
                    model.notchWidgetClosing = false
                    model.canvasMode = model.isHovered ? .hover : self.desiredRestCanvasMode()
                    self.relayout(animated: false)
                }
            }
            return
        }

        if model.canvasMode != nextCanvas {
            model.canvasMode = nextCanvas
            relayout(animated: nextCanvas == .notchWidgetExpanded ? false : animated)
        } else {
            relayout(animated: false)
        }
        updateVisibility()
    }

    private func runNotchWidgetOpenEyeChoreography(mode: NotchWidgetExpandedMode) {
        notchWidgetEyeTask?.cancel()
        notchWidgetEyeTask = Task { @MainActor [weak self] in
            guard let self, let model = self.model else { return }
            model.notchWidgetEyeAnimation = .openingPop
            try? await Task.sleep(for: .milliseconds(210))
            guard !Task.isCancelled else { return }
            model.notchWidgetEyeAnimation = .openingScanLeft
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            if mode == .duo {
                model.notchWidgetEyeAnimation = .openingScanRight
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
            }
            model.notchWidgetEyeAnimation = .idle
        }
    }

    private func triggerNotchWidgetEyeAnimation(_ phase: NotchWidgetEyeAnimationPhase, duration: Double) {
        notchWidgetEyeTask?.cancel()
        notchWidgetEyeTask = Task { @MainActor [weak self] in
            guard let self, let model = self.model else { return }
            model.notchWidgetEyeAnimation = phase
            try? await Task.sleep(for: .milliseconds(Int(duration * 1000)))
            guard !Task.isCancelled else { return }
            if model.notchWidgetEyeAnimation == phase {
                model.notchWidgetEyeAnimation = .idle
            }
        }
    }

    private func handleEscape() {
        guard let model else { return }
        if state?.notchWidget?.expanded == true {
            collapseNotchWidget()
            return
        }
        if model.isAgentHome && !forcedAgentHome {
            closeAgentHome()
            return
        }
        if let state, state.projectPickerOpen {
            state.projectPickerOpen = false
            state.clearPendingProjectMessage()
            model.composeDraft = ""
            return
        }
        if model.isComposing && !forcedCompose {
            closeCompose(dismissViewedFinished: false)
        }
    }

    private func handleComposePaste() -> Bool {
        guard let model, let state,
              model.isComposing, !model.composeShowsPrompt, !state.projectPickerOpen else {
            return false
        }
        let remaining = DropClipboard.maxAttachments - (model.composeImages.count + model.composeFiles.count)
        guard remaining > 0, let payload = DropClipboard.readAttachments(from: .general, limit: remaining) else {
            return false
        }
        model.composeImages.append(contentsOf: payload.images)
        model.composeFiles.append(contentsOf: payload.files)
        return true
    }

    private func activePromptItem() -> IslandPromptItem? {
        guard let state, let model else { return nil }
        return model.activePrompt(in: state)
    }

    private func focusComposePanel() {
        guard let panel, let model, model.isComposing else { return }
        composeOpenedByHover = false
        if !panel.allowsKeyFocus || !panel.isKeyWindow {
            panel.allowsKeyFocus = true
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func stepPromptBack() {
        guard let model, model.promptStepIndex > 0 else { return }
        stepPrompt(to: model.promptStepIndex - 1)
    }

    private func stepPromptNext() {
        guard let model, let item = activePromptItem(), item.isQuestion, !item.questions.isEmpty else { return }
        let next = min(item.questions.count, model.promptStepIndex + 1)
        guard next != model.promptStepIndex else { return }
        stepPrompt(to: next)
    }

    private func stepPrompt(to index: Int) {
        guard let model else { return }
        IslandHaptics.play(.optionSelected)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
            model.selectPromptStep(index)
        }
        relayout(animated: false)
    }

    private func submitActivePrompt() {
        guard let state, let model, let item = activePromptItem(), model.canSubmitPrompt(item) else { return }
        IslandHaptics.play(.optionSelected)
        let submission = model.buildPromptSubmission(for: item)
        if item.isAgentPrompt {
            let backToWork = item.kind == .agentQuestion || !submission.text.isEmpty
            if self === Self.shared {
                AgentEyesController.shared.prepareDeparture(itemID: item.id, backToWork: backToWork)
            } else if backToWork {
                AgentZooController.shared.arrive(ids: [item.id, item.agentKey], from: CGPoint(x: restingHead.midX, y: restingHead.midY))
            }
        }
        model.resetPromptDrafts(for: nil)
        state.handlePromptSubmission(submission)
        if item.isAgentPrompt && model.isComposing && !forcedCompose {
            closeCompose(dismissViewedFinished: false)
        }
    }

    private func dismissPrompt(id: String) {
        guard let state, let model else { return }
        let wasActive = model.activePromptID == id
        if let item = state.allPrompts.first(where: { $0.id == id }), item.isAgentPrompt {
            AgentEyesController.shared.prepareDeparture(itemID: id, backToWork: false)
        }
        state.handlePromptDismissal(id)
        if wasActive && model.isComposing && !forcedCompose {
            closeCompose(dismissViewedFinished: false)
        }
    }

    private func dismissAllPrompts() {
        guard let state, let model else { return }
        let items = state.allPrompts
        guard !items.isEmpty else { return }
        IslandHaptics.play(.optionSelected)
        for item in items where item.isAgentPrompt {
            AgentEyesController.shared.prepareDeparture(itemID: item.id, backToWork: false)
        }
        model.resetPromptDrafts(for: nil)
        state.handleDismissAllPrompts()
        if model.isComposing && !forcedCompose {
            closeCompose(dismissViewedFinished: false)
        }
    }

    private func triggerNoticeGlance() {
        guard let model, let state,
              !model.isComposing, !model.isAgentHome, !model.isHovered, !model.isOrb,
              state.phase == .idle,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        noticeGlanceTask?.cancel()
        noticeGlanceTask = Task { @MainActor [weak self] in
            guard let self, let model = self.model else { return }
            model.noticeGlanceStage = .dotFirst
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled, self.canContinueNoticeGlance() else {
                model.noticeGlanceStage = .none
                return
            }
            model.noticeGlanceStage = .cursor
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled, self.canContinueNoticeGlance() else {
                model.noticeGlanceStage = .none
                return
            }
            model.noticeGlanceStage = .dotSecond
            try? await Task.sleep(nanoseconds: 550_000_000)
            model.noticeGlanceStage = .none
        }
    }

    private func canContinueNoticeGlance() -> Bool {
        guard let model, let state else { return false }
        return !state.fridayPrompts.isEmpty && !model.isComposing && !model.isAgentHome && !model.isHovered && !model.isOrb && state.phase == .idle
    }

    private func cancelNoticeGlance() {
        noticeGlanceTask?.cancel()
        noticeGlanceTask = nil
        if let model, model.noticeGlanceStage != NoticeGlanceStage.none {
            model.noticeGlanceStage = .none
        }
    }

    private func selectPromptIndex(_ index: Int) {
        guard let model, let state else { return }
        let items = state.allPrompts
        guard !items.isEmpty else { return }
        let clamped = min(max(0, index), items.count - 1)
        let item = items[clamped]
        guard clamped != model.selectedPromptIndex || model.activePromptID != item.id else { return }
        composeOpenedByHover = false
        IslandHaptics.play(.optionSelected)
        model.selectedPromptIndex = clamped
        model.activePromptID = item.id
        model.resetPromptDrafts(for: item.id)
        state.markPromptInteracted(item.id)
        relayout(animated: false)
    }

    private func bindState(_ state: AppState, model: IslandModel) {
        let triggers: [AnyPublisher<Void, Never>] = [
            state.$phase.map { _ in () }.eraseToAnyPublisher(),
            state.$micClosed.map { _ in () }.eraseToAnyPublisher(),
            state.$nudge.map { _ in () }.eraseToAnyPublisher(),
            state.$prompts.map { _ in () }.eraseToAnyPublisher(),
            state.$localAgentPrompts.map { _ in () }.eraseToAnyPublisher(),
            state.$runningAgents.map { _ in () }.eraseToAnyPublisher(),
            state.$fullScreenVideo.map { _ in () }.eraseToAnyPublisher(),
            state.$fullScreenScreenIDs.map { _ in () }.eraseToAnyPublisher(),
            state.$errorText.map { _ in () }.eraseToAnyPublisher(),
            state.$actionText.map { _ in () }.eraseToAnyPublisher(),
            state.$chat.map { _ in () }.eraseToAnyPublisher(),
            state.$chatReplying.map { _ in () }.eraseToAnyPublisher(),
            state.$projectPickerOpen.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            state.$chatAction.map { _ in () }.eraseToAnyPublisher(),
            model.$measuredComposerHeight.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.$composeNotchCardsHeight.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.$measuredBubbleStackHeight.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.$measuredAgentHomeHeight.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            model.$composeShowsPrompt.removeDuplicates().map { _ in () }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(triggers)
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                guard let self, let model = self.model else { return }
                if let state = self.state {
                    let fridayPrompts = state.fridayPrompts
                    let currentFridayIDs = Set(fridayPrompts.map(\.id))
                    let arrivedFriday = currentFridayIDs.subtracting(self.seenPromptIDs)
                    self.seenPromptIDs = currentFridayIDs
                    if fridayPrompts.isEmpty {
                        self.cancelNoticeGlance()
                        self.promptHoverExpandTimer?.invalidate()
                        self.promptHoverExpandTimer = nil
                        self.suppressPromptHoverUntilExit = false
                    } else if !arrivedFriday.isEmpty {
                        IslandHaptics.play(.notificationArrived)
                        self.triggerNoticeGlance()
                    }

                    let allPrompts = state.allPrompts
                    if allPrompts.isEmpty {
                        model.selectedPromptIndex = 0
                        model.activePromptID = nil
                        if model.isComposing && model.composeShowsPrompt && !self.forcedCompose {
                            self.closeCompose(dismissViewedFinished: false)
                        } else if model.composeShowsPrompt {
                            model.composeShowsPrompt = false
                        }
                    } else {
                        if model.selectedPromptIndex >= allPrompts.count {
                            model.selectedPromptIndex = allPrompts.count - 1
                        }
                        if model.composeShowsPrompt {
                            if let activeID = model.activePromptID, !allPrompts.contains(where: { $0.id == activeID }) {
                                model.activePromptID = nil
                                if model.isComposing && !self.forcedCompose {
                                    self.closeCompose(dismissViewedFinished: false)
                                }
                            } else if let active = self.activePromptItem(),
                                      model.activePromptDraftID != active.id {
                                model.resetPromptDrafts(for: active.id)
                            }
                        }
                    }
                }
                if self.state?.phase != .idle || model.isComposing || model.isAgentHome || model.isHovered || model.isOrb {
                    self.cancelNoticeGlance()
                }
                if !model.isHovered && !model.isComposing && !model.isAgentHome && !model.isOrb && !self.forcedHover && !self.forcedCompose && !self.forcedAgentHome && (model.canvasMode == .compact || model.canvasMode == .nudge) {
                    model.canvasMode = self.desiredRestCanvasMode()
                }
                self.relayout(animated: false)
            }
            .store(in: &cancellables)

        state.$notchWidget
            .receive(on: RunLoop.main)
            .sink { [weak self] notchWidget in
                guard let self, let model = self.model else { return }
                self.handleNotchWidgetStateChanged(notchWidget, model: model, animated: true)
            }
            .store(in: &cancellables)

        state.$phase
            .combineLatest(state.$errorText)
            .receive(on: RunLoop.main)
            .sink { [weak self] phase, errorText in
                self?.updateErrorPeek(phase: phase, errorText: errorText)
            }
            .store(in: &cancellables)

        state.$fullScreenTransition
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] transition in
                self?.pulseFullScreenTransition(for: transition.screenIDs)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.panel?.invalidateShadow()
            }
            .store(in: &cancellables)
    }

    private func updateErrorPeek(phase: AgentPhase, errorText: String) {
        guard let model else { return }
        errorPeekTimer?.invalidate()
        errorPeekTimer = nil
        let trimmed = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
        if phase == .error && !trimmed.isEmpty {
            model.showsBriefError = true
            relayout(animated: false)
            errorPeekTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let model = self.model else { return }
                    model.showsBriefError = false
                    self.relayout(animated: false)
                }
            }
        } else if model.showsBriefError {
            model.showsBriefError = false
            relayout(animated: false)
        }
    }

    private func installMonitors() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenChange()
            }
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handlePointerMoved()
            }
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleGlobalClick()
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.handleGlobalClick()
            return event
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            self?.handlePointerMoved()
            return event
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            self?.handleLocalKeyDown(event) ?? event
        }
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        if event.keyCode == 53 {
            if let model, model.isAgentHome, !forcedAgentHome {
                closeAgentHome()
                return nil
            }
            if let model, model.isComposing, !forcedCompose {
                closeCompose(dismissViewedFinished: false)
                return nil
            }
            if hoop.isActive {
                hoop.hide(animated: true)
                return nil
            }
        }
        guard let model, model.isComposing, model.composeShowsPrompt,
              let item = activePromptItem(),
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
            return event
        }
        let editingView = panel?.firstResponder as? NSTextView
        let hasTypedText = !(editingView?.string.isEmpty ?? true)
        let hasQuestions = item.isQuestion && !item.questions.isEmpty
        let activeQuestion: PromptQuestion? = (hasQuestions && model.promptStepIndex >= 0 && model.promptStepIndex < item.questions.count)
            ? item.questions[model.promptStepIndex]
            : nil
        switch event.keyCode {
        case 125, 126:
            if let q = activeQuestion, !q.options.isEmpty {
                let delta = event.keyCode == 126 ? -1 : 1
                let next = (model.promptHighlightedOption + delta + q.options.count) % q.options.count
                model.promptKeyboardNavigating = true
                model.promptHighlightedOption = next
                model.promptLastHapticKey = "\(q.id)::\(q.options[next].id)"
                IslandHaptics.play(.optionStepped)
                return nil
            }
        case 123 where !hasTypedText:
            if hasQuestions && model.promptStepIndex > 0 {
                stepPromptBack()
                return nil
            }
        case 124 where !hasTypedText:
            if hasQuestions && model.promptStepIndex < item.questions.count {
                stepPromptNext()
                return nil
            }
        case 49 where editingView == nil:
            if let q = activeQuestion, !q.options.isEmpty {
                let idx = min(max(0, model.promptHighlightedOption), q.options.count - 1)
                model.toggleOption(q.options[idx].label, in: q)
                IslandHaptics.play(.optionSelected)
                return nil
            }
        case 36 where !hasTypedText, 76 where !hasTypedText:
            if let q = activeQuestion {
                if !q.options.isEmpty && !model.isQuestionAnswered(q.id) {
                    let idx = min(max(0, model.promptHighlightedOption), q.options.count - 1)
                    model.toggleOption(q.options[idx].label, in: q)
                    IslandHaptics.play(.optionSelected)
                    if !q.multiSelect {
                        stepPromptNext()
                    }
                } else {
                    stepPromptNext()
                }
                return nil
            } else if model.canSubmitPrompt(item) {
                submitActivePrompt()
                return nil
            }
        default:
            break
        }
        return event
    }

    private func handleGlobalClick() {
        guard let panel, let model else { return }
        let mouse = NSEvent.mouseLocation
        if panel.frame.contains(mouse) {
            if model.isComposing {
                composeOpenedByHover = false
            }
            return
        }
        guard !AgentEyesController.shared.contains(screenPoint: mouse) else { return }
        if model.isAgentHome && !forcedAgentHome {
            closeAgentHome()
        }
        if model.isComposing && !forcedCompose {
            closeCompose(dismissViewedFinished: true)
        }
        if state?.notchWidget?.expanded == true {
            collapseNotchWidget()
        }
    }

    private func handleScreenChange() {
        guard let model else { return }
        stopSpring()
        if model.isFlying {
            stopFlight()
            model.isFlying = false
            model.travel = nil
            model.flightVelocity = .zero
            model.bounceSquash = 0
            model.canvasMode = desiredRestCanvasMode()
        }
        if hoop.isActive {
            hoop.hide(animated: false)
        }
        if model.travel != nil {
            settleTravel()
        }
        let updated = ScreenMetrics.resolve(screenID: model.placement.screenID)
        model.screen = updated
        var placement = model.placement
        placement.screenID = updated.screenID
        model.placement = BallPhysics.normalizePlacement(placement, on: updated)
        relayout(animated: false)
        if !tucked || model.isTuckAnimating {
            panel?.orderFrontRegardless()
        }
    }

    private func followPointerScreen(_ mouse: CGPoint) {
        guard let panel, let state, let model, persistPlacement || (self !== Self.shared && AgentZooLayout.followsScreen), !model.isOrb, model.travel == nil, !model.isHovered, !model.isComposing, !model.bubblesExiting, !model.isAgentHome, !hoop.isActive,
              !model.screen.screenFrame.contains(mouse),
              let target = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return }
        stopSpring()
        let from = dropScreenRect(panelFrame: panel.frame, layout: IslandSurfaceLayout.resolve(state: state, model: model))
        let fromScreen = model.screen
        let targetScreen = ScreenMetrics.from(screen: target)
        model.screen = targetScreen
        model.placement.screenID = targetScreen.screenID
        model.placement = BallPhysics.normalizePlacement(model.placement, on: targetScreen)
        panel.orderFrontRegardless()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            hoverGuard.noteHeadArrived(at: ProcessInfo.processInfo.systemUptime)
            relayout(animated: false)
        } else {
            fly(panel, from: CGPoint(x: from.midX, y: from.midY), fromScreen: fromScreen)
        }
    }

    private func fly(_ panel: DropPanel, from start: CGPoint, fromScreen: ScreenMetrics) {
        guard let state, let model else { return }
        cancelTuck(visible: true)
        let home = model.placement
        let destination = model.screen
        let restLayout = IslandSurfaceLayout.resolve(state: state, model: model)
        let rest = dropScreenRect(panelFrame: computeFrame(layout: restLayout, placement: home, screen: destination), layout: restLayout)
        let screens = NSScreen.screens.map(ScreenMetrics.from(screen:))
        let path = Self.edgePath(from: start, to: CGPoint(x: rest.midX, y: rest.midY), edge: home.edge,
                                 frames: screens.map(\.screenFrame), fromFrame: fromScreen.screenFrame,
                                 toFrame: destination.screenFrame, inset: 22)
        let lengths = zip(path, path.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let total = lengths.reduce(0, +)
        guard total > 1 else {
            let target = computeFrame(layout: restLayout, placement: home, screen: destination)
            panel.setFrame(target, display: true)
            panel.orderFrontRegardless()
            return
        }
        let heading = { (i: Int) -> CGPoint in
            let a = path[i], b = path[i + 1]
            return CGPoint(x: (b.x - a.x) / max(1, lengths[i]), y: (a.y - b.y) / max(1, lengths[i]))
        }

        var segment = lengths.firstIndex(where: { $0 > 0.5 }) ?? 0
        travelHome = (home, destination)
        model.travel = heading(segment)
        model.canvasMode = .compact

        let startPoint = path[segment]
        let startNext = path[segment + 1]
        let startEdge = Self.nearestEdge(startPoint, in: fromScreen.screenFrame, horizontal: abs(startNext.x - startPoint.x) >= abs(startNext.y - startPoint.y))
        model.screen = fromScreen
        model.placement = DropPlacement(edge: startEdge, fraction: home.fraction, screenID: fromScreen.screenID)
        let startSize = IslandSurfaceLayout.resolve(state: state, model: model).panelSize
        panel.setFrame(Self.dockedFrame(size: startSize, at: startPoint, edge: startEdge, screen: fromScreen), display: true)
        panel.orderFrontRegardless()

        let duration = min(1.2, max(0.6, Double(total) / 2200))
        let began = ProcessInfo.processInfo.systemUptime
        springTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, model.travel != nil else { return }
                let p = min(1, (ProcessInfo.processInfo.systemUptime - began) / duration)
                var left = (1 - cos(.pi * p)) / 2 * total
                var i = 0
                while i < lengths.count - 1 && left > lengths[i] {
                    left -= lengths[i]
                    i += 1
                }
                if i != segment && lengths[i] > 0.5 {
                    segment = i
                    model.travel = heading(i)
                }
                let t = lengths[i] > 0 ? min(1, left / lengths[i]) : 1
                let point = CGPoint(x: path[i].x + (path[i + 1].x - path[i].x) * t,
                                    y: path[i].y + (path[i + 1].y - path[i].y) * t)
                let screen = screens.first { $0.screenFrame.insetBy(dx: -1, dy: -1).contains(point) } ?? model.screen
                let edge = Self.nearestEdge(point, in: screen.screenFrame, horizontal: abs(path[i + 1].x - path[i].x) >= abs(path[i + 1].y - path[i].y))
                if edge != model.placement.edge || screen.screenID != model.screen.screenID {
                    model.screen = screen
                    model.placement = DropPlacement(edge: edge, fraction: home.fraction, screenID: screen.screenID)
                }
                let size = IslandSurfaceLayout.resolve(state: state, model: model).panelSize
                panel.setFrame(Self.dockedFrame(size: size, at: point, edge: edge, screen: screen), display: true)
                guard p >= 1 else { return }
                self.settleTravel()
                let layout = IslandSurfaceLayout.resolve(state: state, model: model)
                let target = self.computeFrame(layout: layout, placement: model.placement, screen: model.screen)
                self.stopSpring()
                panel.orderFrontRegardless()
                if abs(panel.frame.width - target.width) < 1 && abs(panel.frame.height - target.height) < 1
                    && hypot(panel.frame.minX - target.minX, panel.frame.minY - target.minY) < 4 {
                    panel.setFrame(target, display: true)
                    panel.invalidateShadow()
                } else {
                    self.animatePanel(panel, to: target)
                }
                self.hoverGuard.noteHeadArrived(at: ProcessInfo.processInfo.systemUptime)
                if self.dropScreenRect(panelFrame: target, layout: layout).contains(NSEvent.mouseLocation) {
                    self.suppressPromptHoverUntilExit = true
                }
                self.updateVisibility()
            }
        }
    }

    private static func nearestEdge(_ p: CGPoint, in f: CGRect, horizontal: Bool) -> DropEdge {
        let side: (DropEdge, CGFloat) = p.x - f.minX < f.maxX - p.x ? (.left, p.x - f.minX) : (.right, f.maxX - p.x)
        let level: (DropEdge, CGFloat) = p.y - f.minY < f.maxY - p.y ? (.bottom, p.y - f.minY) : (.top, f.maxY - p.y)
        if abs(side.1 - level.1) < 1 { return horizontal ? level.0 : side.0 }
        return side.1 < level.1 ? side.0 : level.0
    }

    static func dockedFrame(size: CGSize, at p: CGPoint, edge: DropEdge, screen: ScreenMetrics) -> CGRect {
        let f = screen.screenFrame
        let x = round(min(max(p.x - size.width / 2, f.minX), f.maxX - size.width))
        let y = round(min(max(p.y - size.height / 2, f.minY), f.maxY - size.height))
        switch edge {
        case .left: return CGRect(origin: CGPoint(x: f.minX, y: y), size: size)
        case .right: return CGRect(origin: CGPoint(x: f.maxX - size.width, y: y), size: size)
        case .bottom: return CGRect(origin: CGPoint(x: x, y: screen.bottomFloorY), size: size)
        case .top, .notch: return CGRect(origin: CGPoint(x: x, y: f.maxY - size.height), size: size)
        }
    }

    static func edgePath(from start: CGPoint, to end: CGPoint, edge: DropEdge,
                                 frames: [CGRect], fromFrame: CGRect, toFrame: CGRect, inset r: CGFloat) -> [CGPoint] {
        guard let first = frames.firstIndex(of: fromFrame), let last = frames.firstIndex(of: toFrame) else { return [start, end] }
        var previous = [first: first]
        var queue = [first]
        while !queue.isEmpty && previous[last] == nil {
            let i = queue.removeFirst()
            for j in frames.indices where previous[j] == nil && crossing(frames[i], frames[j], edge: edge, near: start, inset: r) != nil {
                previous[j] = i
                queue.append(j)
            }
        }
        guard previous[last] != nil else { return [start, end] }
        var chain = [last]
        while chain[0] != first, let i = previous[chain[0]] { chain.insert(i, at: 0) }

        var here = onPerimeter(frames[first].insetBy(dx: r, dy: r), start)
        var points = [start, here]
        for (i, j) in zip(chain, chain.dropFirst()) {
            guard let (exit, entry) = crossing(frames[i], frames[j], edge: edge, near: here, inset: r) else { return [start, end] }
            points += perimeterWalk(frames[i].insetBy(dx: r, dy: r), from: here, to: exit)
            points.append(entry)
            here = entry
        }
        let rest = frames[last].insetBy(dx: r, dy: r)
        points += perimeterWalk(rest, from: here, to: onPerimeter(rest, end))
        points.append(end)
        return points
    }

    private static func crossing(_ a: CGRect, _ b: CGRect, edge: DropEdge, near: CGPoint, inset r: CGFloat) -> (exit: CGPoint, entry: CGPoint)? {
        let ra = a.insetBy(dx: r, dy: r)
        let rb = b.insetBy(dx: r, dy: r)
        let right = abs(a.maxX - b.minX) < 1, left = abs(b.maxX - a.minX) < 1
        let up = abs(a.maxY - b.minY) < 1, down = abs(b.maxY - a.minY) < 1
        let span = { (lo: CGFloat, hi: CGFloat) -> (CGFloat, CGFloat)? in
            guard hi > lo else { return nil }
            return hi - lo >= 2 * r ? (lo + r, hi - r) : ((lo + hi) / 2, (lo + hi) / 2)
        }
        let clamp = { (v: CGFloat, lo: CGFloat, hi: CGFloat) in min(max(v, lo), hi) }
        if right || left, let (lo, hi) = span(max(a.minY, b.minY), min(a.maxY, b.maxY)) {
            let y = edge == .bottom ? lo : hi
            return (CGPoint(x: right ? ra.maxX : ra.minX, y: clamp(y, ra.minY, ra.maxY)),
                    CGPoint(x: right ? rb.minX : rb.maxX, y: clamp(y, rb.minY, rb.maxY)))
        }
        if up || down, let (lo, hi) = span(max(a.minX, b.minX), min(a.maxX, b.maxX)) {
            let x = edge == .right || (edge != .left && near.x > (lo + hi) / 2) ? hi : lo
            return (CGPoint(x: clamp(x, ra.minX, ra.maxX), y: up ? ra.maxY : ra.minY),
                    CGPoint(x: clamp(x, rb.minX, rb.maxX), y: up ? rb.minY : rb.maxY))
        }
        if (right || left) && (up || down) {
            return (CGPoint(x: right ? ra.maxX : ra.minX, y: up ? ra.maxY : ra.minY),
                    CGPoint(x: right ? rb.minX : rb.maxX, y: up ? rb.minY : rb.maxY))
        }
        return nil
    }

    private static func onPerimeter(_ rect: CGRect, _ p: CGPoint) -> CGPoint {
        let x = min(max(p.x, rect.minX), rect.maxX)
        let y = min(max(p.y, rect.minY), rect.maxY)
        let gaps = [x - rect.minX, rect.maxX - x, y - rect.minY, rect.maxY - y]
        switch gaps.firstIndex(of: gaps.min() ?? 0) {
        case 0: return CGPoint(x: rect.minX, y: y)
        case 1: return CGPoint(x: rect.maxX, y: y)
        case 2: return CGPoint(x: x, y: rect.minY)
        default: return CGPoint(x: x, y: rect.maxY)
        }
    }

    private static func perimeterWalk(_ rect: CGRect, from a: CGPoint, to b: CGPoint) -> [CGPoint] {
        let w = rect.width, h = rect.height, total = 2 * (w + h)
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        let marks = [0, w, w + h, 2 * w + h]
        func position(_ p: CGPoint) -> CGFloat {
            if abs(p.y - rect.minY) < 0.5 { return p.x - rect.minX }
            if abs(p.x - rect.maxX) < 0.5 { return w + p.y - rect.minY }
            if abs(p.y - rect.maxY) < 0.5 { return w + h + rect.maxX - p.x }
            return 2 * w + h + rect.maxY - p.y
        }
        let from = position(a)
        let forward = (position(b) - from + total).truncatingRemainder(dividingBy: total)
        let step: CGFloat = forward <= total / 2 ? 1 : -1
        let distance = step > 0 ? forward : total - forward
        let passed = marks.indices.compactMap { k -> (CGFloat, CGPoint)? in
            let along = ((marks[k] - from) * step + total).truncatingRemainder(dividingBy: total)
            return along > 0 && along < distance ? (along, corners[k]) : nil
        }
        return passed.sorted { $0.0 < $1.0 }.map(\.1) + [b]
    }

    private func settleTravel() {
        guard let model else { return }
        if let home = travelHome {
            model.placement = home.placement
            model.screen = home.screen
        }
        travelHome = nil
        model.travel = nil
        model.canvasMode = desiredRestCanvasMode()
    }

    private func dropScreenRect(panelFrame: CGRect, layout: IslandSurfaceLayout) -> CGRect {
        let appKitY = panelFrame.maxY - layout.dropOriginInPanel.y - layout.dropHeight
        return CGRect(
            x: panelFrame.minX + layout.dropOriginInPanel.x,
            y: appKitY,
            width: layout.dropWidth,
            height: layout.dropHeight
        )
    }

    private func handlePointerMoved() {
        let mouse = NSEvent.mouseLocation
        let now = ProcessInfo.processInfo.systemUptime
        let pointerScreenID = NSScreen.screens.first(where: { $0.frame.contains(mouse) }).map(ScreenMetrics.identifier(for:)) ?? ""
        hoverGuard.recordScreen(pointerScreenID, at: now)

        if let model {
            let headScreenID = model.screen.screenID
            if !pointerScreenID.isEmpty && !headScreenID.isEmpty && pointerScreenID != headScreenID {
                promptHoverExpandTimer?.invalidate()
                promptHoverExpandTimer = nil
                hoverOpenTimer?.invalidate()
                hoverOpenTimer = nil
                if model.isHovered && !forcedHover {
                    closeHover()
                }
                if PointerHoverGuard.shouldAutoCloseHoverCard(
                    isComposing: model.isComposing,
                    openedByHover: composeOpenedByHover,
                    cardPinned: cardPinned,
                    forcedCompose: forcedCompose,
                    pointerScreenID: pointerScreenID,
                    headScreenID: headScreenID
                ) {
                    closeCompose(dismissViewedFinished: false)
                }
            }
        }

        followPointerScreen(mouse)
        if let model, model.placement.edge == .bottom,
           mouse.y <= model.screen.screenFrame.minY + 120,
           mouse.x >= model.screen.screenFrame.minX && mouse.x <= model.screen.screenFrame.maxX {
            dockActiveUntil = max(dockActiveUntil, now + 1.2)
            refreshDockFloor()
        }
        guard let panel, let model, let state, !model.isOrb, model.travel == nil, !model.isComposing, !model.isAgentHome, !forcedHover else { return }
        let layout = IslandSurfaceLayout.resolve(state: state, model: model)
        let baseFrame = model.isTuckAnimating
            ? computeFrame(layout: layout, placement: model.placement, screen: model.screen)
            : panel.frame
        let dropRect = dropScreenRect(panelFrame: baseFrame, layout: layout)
        let hitRect = model.isHovered ? dropRect.insetBy(dx: -8, dy: -8) : dropRect
        let onSameScreen = model.screen.screenFrame.contains(mouse)
        let inside = onSameScreen && hitRect.contains(mouse)

        if model.isPointerOver != inside {
            model.isPointerOver = inside
            updateVisibility(immediate: true)
        }

        if inside {
            hoverCloseTimer?.invalidate()
            hoverCloseTimer = nil
            let canOpenHover = hoverGuard.allowsHoverOpen(pointerScreenID: pointerScreenID, headScreenID: model.screen.screenID, at: now)
            let opensPromptOnHover = self === Self.shared ? !state.fridayPrompts.isEmpty : !state.prompts.isEmpty
            if opensPromptOnHover && !model.isHovered {
                if canOpenHover && !suppressPromptHoverUntilExit && promptHoverExpandTimer == nil && !anotherHeadPinned {
                    promptHoverExpandTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: false) { [weak self] _ in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.promptHoverExpandTimer = nil
                            let currentMouse = NSEvent.mouseLocation
                            let fireNow = ProcessInfo.processInfo.systemUptime
                            let currentScreenID = NSScreen.screens.first(where: { $0.frame.contains(currentMouse) }).map(ScreenMetrics.identifier(for:)) ?? ""
                            guard let panel = self.panel, let model = self.model, let state = self.state,
                                  !model.isOrb, model.travel == nil, !model.isComposing, !model.isAgentHome,
                                  self.hoverGuard.allowsHoverOpen(pointerScreenID: currentScreenID, headScreenID: model.screen.screenID, at: fireNow) else { return }
                            let liveLayout = IslandSurfaceLayout.resolve(state: state, model: model)
                            let liveBase = model.isTuckAnimating
                                ? self.computeFrame(layout: liveLayout, placement: model.placement, screen: model.screen)
                                : panel.frame
                            let liveDrop = self.dropScreenRect(panelFrame: liveBase, layout: liveLayout)
                            guard liveDrop.insetBy(dx: -4, dy: -4).contains(currentMouse) else { return }
                            if !state.prompts.isEmpty {
                                self.openCompose(animated: true, focus: false, forPrompt: true, openedByHover: true)
                            } else {
                                self.openHover()
                            }
                        }
                    }
                }
            } else if canOpenHover && !model.isHovered && hoverOpenTimer == nil {
                hoverOpenTimer = Timer.scheduledTimer(withTimeInterval: IslandTheme.Motion.hoverOpenDelay, repeats: false) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.openHover()
                    }
                }
            }
        } else {
            suppressPromptHoverUntilExit = false
            promptHoverExpandTimer?.invalidate()
            promptHoverExpandTimer = nil
            hoverOpenTimer?.invalidate()
            hoverOpenTimer = nil
            if model.isHovered && hoverCloseTimer == nil {
                hoverCloseTimer = Timer.scheduledTimer(withTimeInterval: IslandTheme.Motion.hoverCloseDelay, repeats: false) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.closeHover()
                    }
                }
            }
        }
    }

    private func handleHoveredActionChanged(_ action: DropAction?) {
        guard let model else { return }
        tooltipTimer?.invalidate()
        tooltipTimer = nil
        model.hoveredAction = action

        guard let action else {
            model.visibleTooltipAction = nil
            return
        }

        if model.visibleTooltipAction != nil {
            model.visibleTooltipAction = action
        } else {
            tooltipTimer = Timer.scheduledTimer(withTimeInterval: IslandTheme.Motion.tooltipDelay, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let model = self.model, model.hoveredAction == action else { return }
                    model.visibleTooltipAction = action
                }
            }
        }
    }

    private func openHover() {
        hoverOpenTimer = nil
        guard let panel, let model, let state, !model.isOrb, !model.isComposing, !model.isAgentHome else { return }
        if model.placement.edge == .notch, let notchWidget = state.notchWidget, notchWidget.enabled, notchWidget.expandOnHover, state.phase == .idle {
            if !notchWidget.expanded { toggleNotchWidgetFromUI() }
            return
        }
        if model.canvasMode == .notchWidgetExpanded || model.canvasMode == .notchWidgetHUD { return }
        let mouse = NSEvent.mouseLocation
        let pointerScreenID = NSScreen.screens.first(where: { $0.frame.contains(mouse) }).map(ScreenMetrics.identifier(for:)) ?? ""
        guard hoverGuard.allowsHoverOpen(pointerScreenID: pointerScreenID, headScreenID: model.screen.screenID, at: ProcessInfo.processInfo.systemUptime) else { return }
        let layout = IslandSurfaceLayout.resolve(state: state, model: model)
        let dropRect = dropScreenRect(panelFrame: panel.frame, layout: layout)
        guard dropRect.insetBy(dx: -4, dy: -4).contains(mouse) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        canvasShrinkTimer?.invalidate()
        canvasShrinkTimer = nil

        model.lastTransitionWasClose = false
        let needsCanvas = model.canvasMode != .hover
        if needsCanvas {
            model.canvasMode = .hover
            relayout(animated: false)
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let trigger = { [weak self] in
            guard let self, let model = self.model else { return }
            model.hoverIconsShown = false
            withAnimation(reduceMotion ? IslandTheme.Motion.reducedMotion : IslandTheme.Motion.hoverSpring) {
                model.isHovered = true
            }
            self.syncAgentWallAnchor()
            Task { @MainActor [weak self] in
                guard let model = self?.model, model.isHovered else { return }
                model.hoverIconsShown = true
            }
        }
        if needsCanvas {
            Task { @MainActor in
                trigger()
            }
        } else {
            trigger()
        }
    }

    private func closeHover() {
        hoverCloseTimer = nil
        tooltipTimer?.invalidate()
        tooltipTimer = nil
        guard let model, !forcedHover, !model.isComposing else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        model.lastTransitionWasClose = true
        model.hoveredAction = nil
        model.visibleTooltipAction = nil
        model.hoverIconsShown = false
        withAnimation(reduceMotion ? IslandTheme.Motion.reducedMotion : IslandTheme.Motion.hoverSpring) {
            model.isHovered = false
        }
        syncAgentWallAnchor()
        canvasShrinkTimer?.invalidate()
        canvasShrinkTimer = Timer.scheduledTimer(withTimeInterval: reduceMotion ? 0.24 : 0.52, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let model = self.model, !model.isHovered, !model.isComposing, !model.isAgentHome else { return }
                model.canvasMode = self.desiredRestCanvasMode()
                self.relayout(animated: false)
            }
        }
    }

    private func handleCompactClick() {
        guard let panel, let model, let state else { return }
        guard !model.isHovered && !model.isComposing && !model.isAgentHome else { return }
        let layout = IslandSurfaceLayout.resolve(state: state, model: model)
        let dropRect = dropScreenRect(panelFrame: panel.frame, layout: layout)
        let mouse = NSEvent.mouseLocation
        guard dropRect.contains(mouse) else { return }
        IslandHaptics.play(.optionSelected)
        if model.placement.edge == .notch, state.phase == .idle, let notchWidget = state.notchWidget, notchWidget.enabled, notchWidget.hasCompactLiveActivity {
            let eyesMaxX = dropRect.midX - (model.screen.notchWidth + CGFloat(notchWidget.notchAdjustedWidth)) / 2
            if !(eyesMaxX - 34...eyesMaxX).contains(mouse.x) {
                toggleNotchWidgetFromUI()
                return
            }
        }
        openCompose(animated: true, focus: true)
    }

    private func handleFaceClick() {
        guard let model else { return }
        guard !model.isOrb && !model.isComposing else { return }
        IslandHaptics.play(.optionSelected)
        if self !== Self.shared, let agent = state?.prompts.first(where: \.isAgentPrompt) {
            toggleAgentPrompt(id: agent.id)
        } else {
            openCompose(animated: true, focus: true)
        }
    }

    private func handleAgentHomeQuickAction(_ action: DropAction) {
        guard let state, let model else { return }
        forcedAgentHome = false
        if action == .chat {
            state.perform(.chat)
            if !model.isComposing {
                openCompose(animated: true, focus: true)
            }
            return
        }
        closeAgentHome()
        state.perform(action)
    }

    private func startDockTracking() {
        dockTimer?.invalidate()
        var lastIdleCheck: TimeInterval = 0
        dockTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let model = self.model else { return }
                guard model.placement.edge == .bottom, !model.isOrb, model.travel == nil else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let mouse = NSEvent.mouseLocation
                let nearBottom = mouse.x >= model.screen.screenFrame.minX
                    && mouse.x <= model.screen.screenFrame.maxX
                    && mouse.y <= model.screen.screenFrame.minY + 120
                if nearBottom {
                    self.dockActiveUntil = max(self.dockActiveUntil, now + 1.2)
                }
                let fast = now <= self.dockActiveUntil
                if !fast && now - lastIdleCheck < 0.30 {
                    return
                }
                lastIdleCheck = now
                self.refreshDockFloor()
            }
        }
    }

    private func refreshDockFloor() {
        guard let model, model.placement.edge == .bottom, !model.isOrb, model.travel == nil else { return }
        let dockRect = DockFloor.refreshRectCG()
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? model.screen.screenFrame.maxY
        let newFloor = DockFloor.bottomFloorY(
            screenFrame: model.screen.screenFrame,
            visibleFrame: model.screen.visibleFrame,
            primaryMaxY: primaryMaxY,
            dockRectCG: dockRect
        )
        if abs(newFloor - model.screen.bottomFloorY) >= 0.5 {
            dockActiveUntil = max(dockActiveUntil, ProcessInfo.processInfo.systemUptime + 0.8)
            model.screen = model.screen.withBottomFloorY(newFloor)
            relayout(animated: false)
        }
    }

    private func clearInteractiveOverlays(in model: IslandModel) {
        model.isHovered = false
        model.hoverIconsShown = false
        model.hoveredAction = nil
        model.visibleTooltipAction = nil
        model.isComposing = false
        model.composeShowsPrompt = false
        model.composeContentShown = false
        model.isAgentHome = false
        model.agentHomeContentShown = false
        forcedAgentHome = false
        model.bubblesVisible = false
        model.bubblesExiting = false
    }

    private func beginDrag(at point: CGPoint) {
        guard let panel, let model else { return }
        stopSpring()
        stopFlight()
        cancelTimers()
        hoop.touchInteraction()
        _ = DockFloor.refreshRectCG()
        clearInteractiveOverlays(in: model)
        model.isPointerOver = true
        if model.travel != nil {
            settleTravel()
        }
        model.isFlying = false
        model.flightVelocity = .zero
        model.bounceSquash = 0
        model.isDragging = true
        model.canvasMode = .dragging
        panel.allowsKeyFocus = false

        dragTracker.reset(at: point, time: ProcessInfo.processInfo.systemUptime)

        let panelD: CGFloat = 68
        let dragFrame = CGRect(x: round(point.x - panelD * 0.5), y: round(point.y - panelD * 0.5), width: panelD, height: panelD)
        panel.setFrame(dragFrame, display: true)
        updateVisibility()
    }

    private func catchBall(at point: CGPoint) {
        guard let panel, let model else { return }
        stopFlight()
        stopSpring()
        cancelTimers()
        hoop.touchInteraction()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        model.isFlying = false
        model.isDragging = true
        model.isPointerOver = true
        model.travel = nil
        model.flightVelocity = .zero
        model.bounceSquash = 0
        model.canvasMode = .dragging
        panel.allowsKeyFocus = false

        dragTracker.reset(at: point, time: ProcessInfo.processInfo.systemUptime)

        let panelD: CGFloat = 68
        let dragFrame = CGRect(x: round(point.x - panelD * 0.5), y: round(point.y - panelD * 0.5), width: panelD, height: panelD)
        panel.setFrame(dragFrame, display: true)
        updateVisibility()
    }

    private func updateDrag(to point: CGPoint) {
        guard let panel, let model, model.isDragging else { return }
        let panelD: CGFloat = 68
        panel.setFrameOrigin(CGPoint(x: round(point.x - panelD * 0.5), y: round(point.y - panelD * 0.5)))

        let now = ProcessInfo.processInfo.systemUptime
        if dragTracker.record(point, at: now), !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let center = dragTracker.shakeCentroid(fallback: point)
            let screen = ScreenMetrics.screenContaining(point: center)
            let side: DropEdge = center.x < screen.screenFrame.midX ? .right : .left
            if !hoop.isActive || hoop.geometry?.screenID != screen.screenID {
                hoop.show(on: screen, edge: side)
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                flashThrowCheer(duration: 0.45)
            }
        }
    }

    private func endDrag(at point: CGPoint) {
        guard panel != nil, model != nil, state != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let velocity = dragTracker.releaseVelocity(at: now)
        let speed = hypot(velocity.dx, velocity.dy)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let dropScreen = ScreenMetrics.screenContaining(point: point)
        let lockNotch = BallPhysics.shouldLockToNotchOnRelease(point: point, screen: dropScreen)

        if !reduceMotion && !lockNotch && speed >= BallPhysics.throwMinSpeed {
            startFlight(from: point, velocity: velocity)
            return
        }

        let latched = latchPlacement(for: point)
        let targetScreen = ScreenMetrics.resolve(screenID: latched.screenID)
        if lockNotch {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        if hoop.isActive {
            if hoop.geometry?.screenID != targetScreen.screenID {
                hoop.hide(animated: true)
            } else {
                hoop.scheduleAutoDismiss(after: 2.2)
            }
        }
        landOrb(at: point, placement: latched, screen: targetScreen)
    }

    private func startFlight(from origin: CGPoint, velocity: CGVector, allowAutoDismiss: Bool = true) {
        guard let panel, let model else { return }
        stopSpring()
        stopFlight()
        cancelTimers()
        hoop.touchInteraction()

        clearInteractiveOverlays(in: model)
        model.isDragging = false
        model.isFlying = true
        model.isPointerOver = false
        model.bounceSquash = 0
        model.flightVelocity = velocity
        model.canvasMode = .dragging
        panel.allowsKeyFocus = false

        let panelD: CGFloat = 68
        panel.setFrame(CGRect(x: round(origin.x - panelD * 0.5), y: round(origin.y - panelD * 0.5), width: panelD, height: panelD), display: true)
        panel.orderFrontRegardless()
        updateVisibility()
        _ = DockFloor.refreshRectCG()

        var physics = BallPhysics(position: origin, velocity: velocity)
        var lastTick = ProcessInfo.processInfo.systemUptime

        flightTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, let model = self.model, model.isFlying else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let dt = CGFloat(now - lastTick)
                lastTick = now

                if model.bounceSquash > 0 {
                    model.bounceSquash = max(0, model.bounceSquash - dt * 5.2)
                }

                let dockRect = DockFloor.cachedRectCG(maxAge: 0.12)
                let primaryMaxY = NSScreen.screens.first?.frame.maxY
                let screens = NSScreen.screens.map { ScreenMetrics.from(screen: $0, dockRectCG: dockRect, primaryMaxY: primaryMaxY) }
                let events = physics.step(dt: dt, screens: screens, hoop: self.hoop.geometry)

                model.flightVelocity = physics.velocity
                let spd = hypot(physics.velocity.dx, physics.velocity.dy)
                if spd > 12 {
                    let reach = min(1, spd / 900)
                    model.travel = CGPoint(
                        x: physics.velocity.dx / spd * reach,
                        y: -physics.velocity.dy / spd * reach
                    )
                }

                for event in events {
                    switch event {
                    case .bounced(let normal, let intensity):
                        model.bounceNormal = normal
                        model.bounceSquash = min(1, max(model.bounceSquash, 0.35 + intensity * 0.65))
                        if now - self.lastBounceHaptic > 0.06 {
                            self.lastBounceHaptic = now
                            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                        }
                    case .scored:
                        self.hoop.recordScore()
                        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                        self.flashThrowCheer(duration: 0.75)
                    case .landed(let placement, let screen):
                        self.finishFlight(
                            landing: placement,
                            screen: screen,
                            scored: physics.scoredThisThrow,
                            at: physics.position,
                            allowAutoDismiss: allowAutoDismiss
                        )
                        return
                    }
                }

                panel.setFrameOrigin(CGPoint(
                    x: round(physics.position.x - panelD * 0.5),
                    y: round(physics.position.y - panelD * 0.5)
                ))
            }
        }
    }

    private func finishFlight(
        landing placement: DropPlacement,
        screen: ScreenMetrics,
        scored: Bool,
        at landingCenter: CGPoint,
        allowAutoDismiss: Bool
    ) {
        stopFlight()
        guard panel != nil, model != nil, state != nil else { return }

        if hoop.isActive {
            if !scored {
                hoop.recordMiss()
            }
            if hoop.geometry?.screenID != screen.screenID {
                hoop.hide(animated: true)
            } else if allowAutoDismiss {
                hoop.scheduleAutoDismiss(after: 3.0)
            }
        }

        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        landOrb(at: landingCenter, placement: placement, screen: screen)
    }

    private func landOrb(at center: CGPoint, placement: DropPlacement, screen: ScreenMetrics) {
        guard let panel, let model, let state else { return }
        model.isFlying = false
        model.isDragging = false
        model.isPointerOver = false
        model.travel = nil
        model.flightVelocity = .zero
        model.bounceSquash = 0
        model.screen = screen
        model.placement = placement
        model.canvasMode = desiredRestCanvasMode()
        if persistPlacement {
            Self.savePlacement(placement)
        }

        let orbRect = CGRect(x: round(center.x - 22), y: round(center.y - 22), width: 44, height: 44)
        panel.setFrame(orbRect, display: true)
        panel.orderFrontRegardless()
        updateVisibility()
        let layout = IslandSurfaceLayout.resolve(state: state, model: model)
        let targetFrame = computeFrame(layout: layout, placement: placement, screen: screen)
        animatePanel(panel, to: targetFrame)
    }

    private func flashThrowCheer(duration: TimeInterval) {
        cheerTimer?.invalidate()
        model?.throwCheer = true
        cheerTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.model?.throwCheer = false
                self?.cheerTimer = nil
            }
        }
    }

    private func stopFlight() {
        flightTimer?.invalidate()
        flightTimer = nil
    }

    func latchPlacement(for point: CGPoint) -> DropPlacement {
        let screen = ScreenMetrics.screenContaining(point: point)
        if BallPhysics.isInNotchCaptureZone(point: point, screen: screen) {
            return DropPlacement(edge: .notch, fraction: 0.5, screenID: screen.screenID)
        }

        let usable = screen.visibleFrame
        let dLeft = abs(point.x - screen.screenFrame.minX)
        let dRight = abs(screen.screenFrame.maxX - point.x)
        let dTop = abs(screen.screenFrame.maxY - point.y)
        let dBottom = abs(point.y - screen.bottomFloorY)
        let minDist = min(dLeft, dRight, dTop, dBottom)

        let edge: DropEdge
        let rawFraction: CGFloat
        if minDist == dLeft || minDist == dRight {
            edge = minDist == dLeft ? .left : .right
            rawFraction = usable.height > 0 ? (usable.maxY - point.y) / usable.height : 0.5
        } else {
            edge = minDist == dTop ? .top : .bottom
            rawFraction = usable.width > 0 ? (point.x - usable.minX) / usable.width : 0.5
        }

        let fraction = min(0.92, max(0.08, rawFraction))

        let raw = DropPlacement(edge: edge, fraction: fraction, screenID: screen.screenID)
        return BallPhysics.normalizePlacement(raw, on: screen)
    }

    private func relayout(animated: Bool) {
        guard let panel, let state, let model, !model.isOrb, model.travel == nil else { return }
        let layout = IslandSurfaceLayout.resolve(state: state, model: model)
        let target = computeFrame(layout: layout, placement: model.placement, screen: model.screen)
        if model.canvasMode != .compact {
            cancelTuck(visible: true)
        }
        if model.isTuckAnimating {
            let anim = IslandTuckRender.animFrame(home: target, edge: model.placement.edge, isHardwareNotch: layout.isHardwareNotch)
            if panel.frame != anim {
                panel.setFrame(anim, display: false)
            }
        } else if tucked {
            stopSpring()
            if panel.frame != target {
                panel.setFrame(target, display: false)
            }
        } else if animated {
            animatePanel(panel, to: target)
        } else {
            stopSpring()
            panel.setFrame(target, display: true)
        }
        updateVisibility()
        if self === Self.shared {
            NotchWidgetFallbackController.shared.sync(state: state, fridayEdge: model.placement.edge, screen: model.screen)
            if model.canvasMode == .notchWidgetExpanded, !model.notchWidgetClosing, model.placement.edge == .notch, state.notchWidget?.progressiveBlur == true {
                NotchWidgetBackdrop.shared.show(around: dropScreenRect(panelFrame: target, layout: layout), below: panel.level, screen: model.screen.screenFrame)
            } else {
                NotchWidgetBackdrop.shared.hide()
            }
        }
        syncAgentWallAnchor(targetPanelFrame: target, layout: layout)
        if layout.dropHeight != headHeight {
            headHeight = layout.dropHeight
            headSurfaceChanged()
        }
    }

    private func syncAgentWallAnchor(targetPanelFrame: CGRect? = nil, layout: IslandSurfaceLayout? = nil) {
        guard self === Self.shared, let state, let model else { return }
        let resolvedLayout = layout ?? IslandSurfaceLayout.resolve(state: state, model: model)
        let frame = targetPanelFrame ?? panel?.frame ?? computeFrame(layout: resolvedLayout, placement: model.placement, screen: model.screen)
        let dropRect = dropScreenRect(panelFrame: frame, layout: resolvedLayout)
        AgentEyesController.shared.updateIslandAnchor(
            rect: dropRect,
            edge: model.placement.edge,
            screen: model.screen,
            activePromptID: model.isComposing && model.composeShowsPrompt ? model.activePromptID : nil
        )
    }

    private func cancelTuck(visible: Bool) {
        tuckDriver.snap(hidden: !visible)
        tucked = !visible
        if let model {
            model.isTuckAnimating = false
            model.tuckAmount = visible ? 0 : 1
            model.tuckHiding = !visible
            model.tuckGaze = nil
        }
        panel?.alphaValue = visible ? 1 : 0
    }

    private func tuckStaggerDelay() -> TimeInterval {
        guard self !== Self.shared, let idx = Self.headIndex(for: self) else { return 0 }
        return min(0.18, 0.045 * Double(idx + 1))
    }

    private func pulseFullScreenTransition(for screenIDs: Set<String>) {
        guard let state, let model,
              !tucked,
              !state.isFullScreen(on: model.screen.screenID),
              screenIDs.contains(model.screen.screenID),
              state.phase == .idle,
              model.canvasMode == .compact,
              !model.isOrb, model.travel == nil,
              !model.isHovered, !model.isComposing, !model.isAgentHome,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        stopSpring()
        runTuckDriver(pulse: true, hidden: false, delay: tuckStaggerDelay())
    }

    private func updateVisibility(immediate: Bool = false) {
        guard let panel, let state, let model else { return }
        let onFullScreen = state.isFullScreen(on: model.screen.screenID)
        let hidden = onFullScreen && state.phase == .idle && desiredRestCanvasMode() == .compact
            && !model.isPointerOver && !model.isHovered && !model.isComposing && !model.isAgentHome && !model.isOrb
        guard hidden != tucked else { return }
        tucked = hidden
        let layout = IslandSurfaceLayout.resolve(state: state, model: model)
        let home = model.isOrb || model.travel != nil ? panel.frame
            : computeFrame(layout: layout, placement: model.placement, screen: model.screen)

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || model.canvasMode != .compact || model.isOrb || model.travel != nil {
            cancelTuck(visible: !hidden)
            if !model.isOrb && model.travel == nil {
                panel.setFrame(home, display: !hidden)
            }
            return
        }

        stopSpring()
        runTuckDriver(pulse: false, hidden: hidden, delay: immediate ? 0 : tuckStaggerDelay())
    }

    private func runTuckDriver(pulse: Bool, hidden: Bool, delay: TimeInterval) {
        let onStart: @MainActor () -> Void = { [weak self] in
            guard let self, let panel = self.panel, let state = self.state, let model = self.model else { return }
            let liveLayout = IslandSurfaceLayout.resolve(state: state, model: model)
            let liveHome = self.computeFrame(layout: liveLayout, placement: model.placement, screen: model.screen)
            let anim = IslandTuckRender.animFrame(home: liveHome, edge: model.placement.edge, isHardwareNotch: liveLayout.isHardwareNotch)
            let initial = self.tuckDriver.physics.value
            let isHiding = self.tuckDriver.physics.hiding
            model.tuckAmount = initial
            model.tuckHiding = isHiding
            model.tuckGaze = IslandTuckRender.gazeVector(
                edge: model.placement.edge,
                isHardwareNotch: liveLayout.isHardwareNotch,
                hiding: isHiding,
                tuck: initial
            )
            model.isTuckAnimating = true
            panel.setFrame(anim, display: true)
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
        let onFrame: @MainActor (CGFloat, Bool) -> Void = { [weak self] value, isHiding in
            guard let self, let state = self.state, let model = self.model else { return }
            let liveLayout = IslandSurfaceLayout.resolve(state: state, model: model)
            model.tuckAmount = value
            model.tuckHiding = isHiding
            model.tuckGaze = IslandTuckRender.gazeVector(
                edge: model.placement.edge,
                isHardwareNotch: liveLayout.isHardwareNotch,
                hiding: isHiding,
                tuck: value
            )
        }
        let onFinish: @MainActor (Bool) -> Void = { [weak self] isHiding in
            guard let self, let panel = self.panel, let state = self.state, let model = self.model else { return }
            let liveLayout = IslandSurfaceLayout.resolve(state: state, model: model)
            let liveHome = self.computeFrame(layout: liveLayout, placement: model.placement, screen: model.screen)
            model.isTuckAnimating = false
            model.tuckAmount = isHiding ? 1 : 0
            model.tuckHiding = isHiding
            model.tuckGaze = nil
            if isHiding {
                panel.alphaValue = 0
                panel.setFrame(liveHome, display: false)
            } else {
                panel.alphaValue = 1
                panel.setFrame(liveHome, display: true)
                panel.invalidateShadow()
            }
        }
        if pulse {
            tuckDriver.pulse(delay: delay, onStart: onStart, onFrame: onFrame, onFinish: onFinish)
        } else {
            tuckDriver.animate(to: hidden, delay: delay, onStart: onStart, onFrame: onFrame, onFinish: onFinish)
        }
    }

    private func computeFrame(
        layout: IslandSurfaceLayout,
        placement: DropPlacement,
        screen: ScreenMetrics
    ) -> CGRect {
        let w = layout.panelSize.width
        let h = layout.panelSize.height

        if layout.isHardwareNotch || layout.isFakeNotch {
            let centerX = layout.isHardwareNotch ? screen.notchCenterX : screen.screenFrame.midX
            let x = centerX - w * 0.5
            let y = screen.screenFrame.maxY - h
            return CGRect(x: round(x), y: round(y), width: w, height: h)
        }

        let visible = screen.visibleFrame
        let frac = min(1, max(0, placement.fraction))

        let x: CGFloat
        let y: CGFloat
        switch placement.edge {
        case .left, .right:
            x = placement.edge == .left ? screen.screenFrame.minX : screen.screenFrame.maxX - w
            let anchorY = visible.maxY - frac * visible.height
            let dropCenterFromTop = layout.dropOriginInPanel.y + layout.dropHeight * 0.5
            let rawY = anchorY - (h - dropCenterFromTop)
            y = min(max(rawY, visible.minY + 4), max(visible.minY + 4, visible.maxY - h - 4))
        case .top, .bottom:
            let centerX = visible.minX + frac * visible.width
            x = min(max(centerX - w * 0.5, visible.minX + 4), max(visible.minX + 4, visible.maxX - w - 4))
            y = placement.edge == .top ? screen.screenFrame.maxY - h : round(screen.bottomFloorY)
        case .notch:
            x = screen.screenFrame.midX - w * 0.5
            y = screen.screenFrame.maxY - h
        }

        return CGRect(x: round(x), y: round(y), width: w, height: h)
    }

    private func animatePanel(_ panel: DropPanel, to target: CGRect) {
        stopSpring()
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            panel.setFrame(target, display: true)
            return
        }
        guard let view = panel.contentView else {
            panel.setFrame(target, display: true)
            return
        }
        var current = panel.frame
        var vx: CGFloat = 0
        var vy: CGFloat = 0
        var vw: CGFloat = 0
        var vh: CGFloat = 0
        let closing = target.height < current.height
        let response: CGFloat = closing ? 0.40 : 0.42
        let dampingRatio: CGFloat = closing ? 0.72 : 0.65
        let omega = 2 * .pi / response
        let stiffness = omega * omega
        let damping = 2 * dampingRatio * omega
        var lastTimestamp: CFTimeInterval = 0
        var elapsed: CGFloat = 0

        let ticker = DisplayTick { [weak self, weak panel] link in
            MainActor.assumeIsolated {
                guard let self, self.springLink === link, let panel else {
                    link.invalidate()
                    return
                }
                let frameDt = lastTimestamp == 0 ? link.targetTimestamp - link.timestamp : link.timestamp - lastTimestamp
                lastTimestamp = link.timestamp
                let step = min(max(CGFloat(frameDt), 1.0 / 240.0), 1.0 / 30.0)
                elapsed += step
                let dt = step / 2
                for _ in 0..<2 {
                    vx += ((target.origin.x - current.origin.x) * stiffness - vx * damping) * dt
                    vy += ((target.origin.y - current.origin.y) * stiffness - vy * damping) * dt
                    vw += ((target.size.width - current.size.width) * stiffness - vw * damping) * dt
                    vh += ((target.size.height - current.size.height) * stiffness - vh * damping) * dt
                    current.origin.x += vx * dt
                    current.origin.y += vy * dt
                    current.size.width = max(16, current.size.width + vw * dt)
                    current.size.height = max(16, current.size.height + vh * dt)
                }

                let done = abs(target.origin.x - current.origin.x) < 0.4
                    && abs(target.origin.y - current.origin.y) < 0.4
                    && abs(target.size.width - current.size.width) < 0.4
                    && abs(target.size.height - current.size.height) < 0.4
                    && hypot(hypot(vx, vy), hypot(vw, vh)) < 4
                    || elapsed >= 1.0

                if done {
                    panel.setFrame(target, display: true)
                    panel.invalidateShadow()
                    self.stopSpring()
                } else {
                    panel.setFrame(current.integral, display: true)
                }
            }
        }
        let link = view.displayLink(target: ticker, selector: #selector(DisplayTick.tick(_:)))
        springTicker = ticker
        springLink = link
        link.add(to: .main, forMode: .common)
    }

    private func stopSpring() {
        springTimer?.invalidate()
        springTimer = nil
        springLink?.invalidate()
        springLink = nil
        springTicker = nil
    }

    private static func loadPlacement() -> DropPlacement {
        if let data = UserDefaults.standard.data(forKey: placementKey),
           let decoded = try? JSONDecoder().decode(DropPlacement.self, from: data) {
            return decoded
        }
        return ScreenMetrics.defaultPlacement()
    }

    private static func savePlacement(_ placement: DropPlacement) {
        if let data = try? JSONEncoder().encode(placement) {
            UserDefaults.standard.set(data, forKey: placementKey)
        }
    }
}
