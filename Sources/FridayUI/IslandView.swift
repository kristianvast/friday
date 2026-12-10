import FridayChat
import SwiftUI

private struct ComposerHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = IslandTheme.Size.composerMinHeight
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private extension DropAction {
    var tooltipTitle: String {
        switch self {
        case .chat: return "Chat"
        case .dashboard: return "Dashboard"
        }
    }
}

struct IslandRootView: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: IslandModel
    let onLayoutNeeded: () -> Void
    let onFaceClick: () -> Void
    let onNudgeClick: () -> Void
    let onHoverActionChanged: (DropAction?) -> Void
    let onCloseCompose: () -> Void
    let onCloseAgentHome: () -> Void
    let onAgentHomeQuickAction: (DropAction) -> Void
    let onOpenAgentPrompt: (String) -> Void
    let onOpenFridayPrompt: (String) -> Void
    let onPromptFocus: () -> Void
    let onPromptSelectIndex: (Int) -> Void
    let onPromptStepBack: () -> Void
    let onPromptStepNext: () -> Void
    let onPromptSubmit: () -> Void
    let onPromptDismiss: (String) -> Void
    let onPromptDismissAll: () -> Void
    let onPromptLeaveUnread: (() -> Void)?
    let onToggleNotchWidget: () -> Void
    let onCloseNotchWidget: () -> Void
    let onNotchWidgetAction: (String, [String: Any]) -> Void
    let onArtworkHoverPeekChanged: (Bool) -> Void
    let onNotchWidgetContentHeight: (CGFloat) -> Void
    let onComposeNotchCardsHeight: (CGFloat) -> Void

    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var shakeProgress: CGFloat = 1

    private var layout: IslandSurfaceLayout {
        IslandSurfaceLayout.resolve(state: state, model: model)
    }

    private var effectiveGlassStyle: GlassStyle {
        GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency)
    }

    private var notchHeight: CGFloat {
        max(model.screen.notchHeight, 32)
    }

    private var palette: IslandPalette {
        .dark
    }

    private var hasNudge: Bool {
        !trimmedNudge.isEmpty
    }

    private var showsNudge: Bool {
        hasNudge && !state.quietNudge
    }

    private var activePromptIndex: Int {
        model.activePromptIndex(in: state)
    }

    private var activeNotificationPrompt: IslandPromptItem? {
        state.fridayPrompts.first ?? state.prompts.first(where: \.isAgentPrompt)
    }

    private var activeComposePrompt: IslandPromptItem? {
        guard model.composeShowsPrompt else { return nil }
        return model.activePrompt(in: state)
    }

    private var trimmedError: String {
        state.errorText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedAction: String {
        state.actionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedNudge: String {
        state.nudge.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var compactNotchWidget: NotchWidgetState? {
        guard layout.isHardwareNotch || layout.isFakeNotch,
              state.phase != .error,
              !model.isComposing,
              !model.isAgentHome,
              !model.isOrb,
              let notchWidget = state.notchWidget,
              notchWidget.enabled,
              !notchWidget.isSuppressedByContext
        else { return nil }
        return notchWidget
    }

    private var notchWidgetSurfaceHidden: Bool {
        model.canvasMode == .notchWidgetExpanded && (!model.notchWidgetContentShown || model.notchWidgetClosing)
    }

    private var notchWidgetSurfaceAnimation: Animation {
        if reduceMotion { return .easeOut(duration: 0.12) }
        return model.notchWidgetClosing ? .easeIn(duration: 0.17) : .spring(response: 0.42, dampingFraction: 0.65)
    }

    private var activeUnifiedNotchWidget: NotchWidgetState? {
        state.phase == .idle ? compactNotchWidget : nil
    }

    private var notchWidgetEyeCheer: Bool {
        switch model.notchWidgetEyeAnimation {
        case .openingPop:
            return true
        case .peekReact:
            let kind = state.notchWidget?.peek.kind ?? ""
            return kind == "bluetooth" || kind == "battery" || kind == "lock" || kind == "media"
        default:
            return false
        }
    }

    private var notchWidgetEyeScale: CGSize {
        guard !reduceMotion else { return CGSize(width: 1, height: 1) }
        switch model.notchWidgetEyeAnimation {
        case .openingPop:
            return CGSize(width: 1.12, height: 1.18)
        case .closingBlink:
            return CGSize(width: 1.06, height: 0.24)
        case .peekReact:
            return CGSize(width: 1.08, height: 1.12)
        case .hudGlance:
            if state.notchWidget?.hud.muted == true {
                return CGSize(width: 1.04, height: 0.80)
            }
            let boost = (state.notchWidget?.hud.value ?? 0.5) * 0.08
            return CGSize(width: 1.0 + boost * 0.5, height: 1.0 + boost)
        case .hudEdgeLean:
            return CGSize(width: 1.14, height: 0.92)
        case .artworkPeekRead:
            return CGSize(width: 1.04, height: 1.06)
        case .swipeDart:
            return CGSize(width: 1.10, height: 0.94)
        case .idle, .openingScanLeft, .openingScanRight, .tabGlance:
            if let notchWidget = activeUnifiedNotchWidget, notchWidget.nowPlayingEnabled && notchWidget.media.active && notchWidget.media.isPlaying {
                let pulse = CGFloat(notchWidget.media.waveformEnergy) * 0.06
                return CGSize(width: 1.0 + pulse * 0.4, height: 1.0 + pulse)
            }
            return CGSize(width: 1, height: 1)
        }
    }

    private var notchWidgetEyeOffsetY: CGFloat {
        guard !reduceMotion else { return 0 }
        switch model.notchWidgetEyeAnimation {
        case .openingPop: return -2.0
        case .peekReact: return -1.5
        case .idle:
            if let notchWidget = activeUnifiedNotchWidget, notchWidget.nowPlayingEnabled && notchWidget.media.active && notchWidget.media.isPlaying {
                return -CGFloat(notchWidget.media.waveformEnergy) * 1.4
            }
            return 0
        default: return 0
        }
    }

    private var faceInputs: FaceInputs {
        FaceInputs(
            phase: state.phase.facePhase,
            micClosed: state.micClosed,
            micLevel: state.micLevel,
            outLevel: state.outLevel,
            dragging: model.isDragging,
            travel: model.travel,
            awake: model.isPointerOver || model.isHovered || model.isComposing || model.isAgentHome || model.isFlying || model.noticeGlanceStage != .none || (model.isTuckAnimating && !model.tuckHiding) || model.canvasMode == .notchWidgetExpanded || model.canvasMode == .notchWidgetPeek || model.canvasMode == .notchWidgetHUD,
            cheer: model.throwCheer || notchWidgetEyeCheer
        )
    }

    private var activeTuckRender: IslandTuckRender {
        IslandTuckRender.compute(
            tuck: model.isTuckAnimating ? model.tuckAmount : 0,
            edge: dropEdgeForShape,
            isHardwareNotch: layout.isHardwareNotch,
            homeSize: CGSize(width: layout.dropWidth, height: layout.dropHeight),
            notchWidth: model.screen.notchWidth,
            earRadius: layout.earRadius
        )
    }

    @ViewBuilder private func face() -> some View {
        let glanceStage = model.noticeGlanceStage
        let isNotch = layout.isHardwareNotch
        let tuckGaze = model.tuckGaze
        let notchWidgetEyeAnim = model.notchWidgetEyeAnimation
        let gaze: (CGRect) -> CGPoint = { local in
            if let tuckGaze {
                return tuckGaze
            }
            switch notchWidgetEyeAnim {
            case .openingPop:
                return CGPoint(x: 0.25, y: 0.35)
            case .openingScanLeft:
                return CGPoint(x: -0.75, y: 0.72)
            case .openingScanRight:
                return CGPoint(x: 0.85, y: 0.72)
            case .hudGlance:
                return CGPoint(x: 0.98, y: 0.0)
            case .hudEdgeLean(let dir):
                return CGPoint(x: dir, y: -0.15)
            case .peekReact:
                return CGPoint(x: 0.55, y: 0.78)
            case .artworkPeekRead:
                return CGPoint(x: 0.30, y: 0.88)
            case .tabGlance(let mode):
                switch mode {
                case .nowPlaying: return CGPoint(x: -0.65, y: 0.68)
                case .calendar: return CGPoint(x: 0.78, y: 0.68)
                case .duo: return CGPoint(x: 0.15, y: 0.72)
                }
            case .swipeDart(let dir):
                return CGPoint(x: dir, y: 0.0)
            case .idle, .closingBlink:
                break
            }
            switch glanceStage {
            case .dotFirst, .dotSecond:
                return CGPoint(x: 1.0, y: isNotch ? 0.0 : -0.35)
            case .cursor, .none:
                return IslandPointerGaze.vector(for: local)
            }
        }
        let scale = notchWidgetEyeScale
        let offY = notchWidgetEyeOffsetY
        Group {
            if let agent = state.prompts.first(where: \.isAgentPrompt) {
                AgentFaceView(look: AgentEyeLook.derive(from: agent.agentKey), inputs: faceInputs, reduceMotion: reduceMotion, gaze: gaze)
            } else {
                FridayFace(inputs: faceInputs, isLight: false, reduceMotion: reduceMotion, gaze: gaze)
            }
        }
        .scaleEffect(x: scale.width, y: scale.height)
        .offset(y: offY)
        .animation(reduceMotion ? .linear(duration: 0.08) : .spring(duration: 0.28, bounce: 0.38), value: model.notchWidgetEyeAnimation)
        .animation(reduceMotion ? .linear(duration: 0.08) : .spring(duration: 0.22, bounce: 0.2), value: scale.height)
    }

    private var showsMeter: Bool {
        switch state.phase {
        case .idle, .error: return false
        case .connecting, .listening, .thinking, .speaking, .acting: return true
        }
    }

    private func meter(size: CGFloat = 7) -> some View {
        LevelMeter(
            color: palette.accent(for: state.phase, micClosed: state.micClosed),
            level: state.phase == .speaking ? state.outLevel : state.micLevel,
            muted: state.phase == .listening && state.micClosed,
            reduceMotion: reduceMotion,
            size: size
        )
    }

    private var accentColor: Color {
        if state.phase != .idle {
            return palette.accent(for: state.phase, micClosed: state.micClosed)
        }
        if let prompt = activeNotificationPrompt {
            return PromptVisualTokens.dotColor(for: prompt, palette: palette)
        }
        if showsNudge {
            return palette.accentNudge
        }
        if let notchWidget = activeUnifiedNotchWidget {
            if notchWidget.showsPeek {
                return Color(notchWidgetHex: notchWidget.peek.colorHex)
            }
            if (notchWidget.showsExpanded || notchWidget.hasCompactLiveActivity) && notchWidget.media.active {
                return Color(notchWidgetHex: notchWidget.media.artworkColorHex)
            }
        }
        return .clear
    }

    private var dropEdgeForShape: DropEdge {
        if layout.isHardwareNotch || layout.isFakeNotch { return .notch }
        return model.placement.edge
    }

    private var bubbleItems: [DropBubbleItem] {
        var rows = state.chat.map {
            DropBubbleItem(
                id: $0.id.uuidString,
                fromUser: $0.fromUser,
                text: $0.text,
                isNudge: false,
                images: $0.images,
                files: $0.files
            )
        }
        let nudge = trimmedNudge
        if !nudge.isEmpty && !rows.contains(where: { !$0.fromUser && $0.text == nudge }) {
            rows.append(DropBubbleItem(id: "proactive-nudge", fromUser: false, text: nudge, isNudge: true))
        }
        return rows
    }

    private var showsBubbleStack: Bool {
        guard !model.isAgentHome, model.isComposing || model.bubblesExiting else { return false }
        return state.projectPickerOpen || activeComposePrompt != nil || !bubbleItems.isEmpty || state.chatReplying
    }

    private var activeMorphAnimation: Animation {
        if reduceMotion { return IslandTheme.Motion.reducedMotion }
        if model.isComposing || model.isAgentHome { return IslandTheme.Motion.composeOpenSpring }
        if model.lastTransitionWasClose && !model.isHovered { return IslandTheme.Motion.composeCloseSpring }
        return IslandTheme.Motion.hoverSpring
    }

    private var dropContainerAlignment: Alignment {
        if model.isOrb {
            return .center
        }
        if layout.isHardwareNotch || layout.isFakeNotch || model.placement.edge == .top {
            return .top
        }
        if model.placement.edge == .bottom {
            return .bottom
        }
        if model.canvasMode == .agentHome {
            return model.placement.edge == .right ? .topTrailing : .topLeading
        }
        let anchorBottom = model.canvasMode == .compose
            ? layout.stackUp
            : layout.hoverGrowsUp
        if model.placement.edge == .right {
            return anchorBottom ? .bottomTrailing : .topTrailing
        }
        return anchorBottom ? .bottomLeading : .topLeading
    }

    private var dropEdgePadding: EdgeInsets {
        guard layout.isVerticalEdge else { return EdgeInsets() }
        switch model.canvasMode {
        case .agentHome:
            return EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0)
        case .hover:
            return layout.hoverGrowsUp
                ? EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0)
                : EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0)
        case .compose:
            return layout.stackUp
                ? EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0)
                : EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0)
        default:
            return EdgeInsets()
        }
    }

    private var dropContentAlignment: Alignment {
        if layout.isVerticalEdge && layout.hoverGrowsUp && !model.isComposing && !model.isAgentHome {
            return .bottom
        }
        return .top
    }

    var body: some View {
        let morphAnimation: Animation? = (model.isOrb || model.travel != nil || model.isTuckAnimating) ? nil : activeMorphAnimation
        let panelSize = model.isTuckAnimating
            ? IslandTuckRender.animFrame(home: CGRect(origin: .zero, size: layout.panelSize), edge: dropEdgeForShape, isHardwareNotch: layout.isHardwareNotch).size
            : layout.panelSize
        let containerAlignment = model.isTuckAnimating
            ? IslandTuckRender.alignment(edge: dropEdgeForShape, isHardwareNotch: layout.isHardwareNotch)
            : dropContainerAlignment
        return ZStack(alignment: .topLeading) {
            if model.isComposing || model.isAgentHome {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if model.isAgentHome {
                            onCloseAgentHome()
                        } else {
                            onCloseCompose()
                        }
                    }
            }

            if showsBubbleStack {
                bubbleStackOverlay
            }

            ZStack(alignment: containerAlignment) {
                dropBodyView
                    .padding(dropEdgePadding)
            }
            .frame(width: panelSize.width, height: panelSize.height, alignment: containerAlignment)
            .clipped()
            .animation(morphAnimation, value: layout.dropWidth)
            .animation(morphAnimation, value: layout.dropHeight)

            if model.isHovered, let tipAction = model.visibleTooltipAction {
                tooltipOverlay(for: tipAction)
                    .transition(.opacity)
                    .animation(.easeOut(duration: 0.12), value: model.visibleTooltipAction)
            }
        }
        .frame(width: panelSize.width, height: panelSize.height, alignment: .topLeading)
        .modifier(
            IslandShakeEffect(
                amplitude: reduceMotion ? 0 : 6.0,
                shakes: 3,
                progress: shakeProgress
            )
        )
        .onChange(of: state.phase) { _, newPhase in
            if newPhase == .error && !reduceMotion {
                triggerErrorShake()
            }
        }
        .onChange(of: state.errorText) { _, _ in
            if state.phase == .error && !reduceMotion {
                triggerErrorShake()
            }
        }
    }

    private func triggerErrorShake() {
        shakeProgress = 0
        withAnimation(.easeOut(duration: 0.42)) {
            shakeProgress = 1
        }
    }

    private var orbScale: CGSize {
        guard model.isOrb, !reduceMotion else { return CGSize(width: 1, height: 1) }
        var sx: CGFloat = 1
        var sy: CGFloat = 1
        if model.bounceSquash > 0.01 {
            let q = model.bounceSquash
            let nx = abs(model.bounceNormal.dx)
            let ny = abs(model.bounceNormal.dy)
            sx += (ny * 0.14 - nx * 0.18) * q
            sy += (nx * 0.14 - ny * 0.18) * q
        } else if model.isFlying {
            let spd = hypot(model.flightVelocity.dx, model.flightVelocity.dy)
            if spd > 420 {
                let amt = min(0.08, (spd - 420) / 3600)
                let ux = abs(model.flightVelocity.dx) / spd
                let uy = abs(model.flightVelocity.dy) / spd
                sx += (ux - uy) * amt
                sy += (uy - ux) * amt
            }
        }
        return CGSize(width: sx, height: sy)
    }

    private var dropBodyView: some View {
        let tuck = activeTuckRender
        let ear = model.isOrb ? 0 : (model.isTuckAnimating ? tuck.earRadius : layout.earRadius)
        let dropW = model.isTuckAnimating ? tuck.dropSize.width : layout.dropWidth
        let dropH = model.isTuckAnimating ? tuck.dropSize.height : layout.dropHeight
        let clipShape = DockedDropShape(
            edge: dropEdgeForShape,
            earRadius: ear,
            outerCornerRadius: layout.outerCornerRadius
        )
        let scale = orbScale
        let shadowOpacity: Double
        let shadowRadius: CGFloat
        let shadowY: CGFloat
        if model.isOrb {
            shadowOpacity = 0.45
            shadowRadius = 7
            shadowY = 3
        } else if model.isComposing || model.isAgentHome {
            shadowOpacity = 0.42
            shadowRadius = 12
            shadowY = 4
        } else {
            shadowOpacity = 0.28
            shadowRadius = 6
            shadowY = 2
        }
        return ZStack(alignment: dropContentAlignment) {
            surfaceFill

            contentLayer
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: dropContentAlignment)
        }
        .clipShape(clipShape)
        .frame(width: dropW, height: dropH, alignment: dropContentAlignment)
        .scaleEffect(
            x: scale.width * tuck.scaleX,
            y: scale.height * tuck.scaleY,
            anchor: tuck.scaleAnchor
        )
        .offset(x: tuck.offset.width, y: tuck.offset.height)
        .scaleEffect(notchWidgetSurfaceHidden ? (model.notchWidgetClosing ? 0.6 : 0.86) : 1, anchor: .top)
        .blur(radius: notchWidgetSurfaceHidden && !reduceMotion ? 10 : 0)
        .opacity(notchWidgetSurfaceHidden ? (model.notchWidgetClosing ? 0 : 0.5) : 1)
        .animation(notchWidgetSurfaceAnimation, value: notchWidgetSurfaceHidden)
        .shadow(
            color: layout.isHardwareNotch ? .clear : Color.black.opacity(shadowOpacity),
            radius: shadowRadius,
            x: 0,
            y: shadowY
        )
    }

    @ViewBuilder
    private var surfaceFill: some View {
        if model.isOrb {
            Circle()
                .fill(IslandTheme.Colors.surface)
                .overlay(
                    Circle()
                        .strokeBorder(
                            model.throwCheer
                                ? AnyShapeStyle(palette.accentSuccess)
                                : AnyShapeStyle(LinearGradient(
                                    colors: [Color.white.opacity(0.34), Color.white.opacity(0.12)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )),
                            lineWidth: model.throwCheer ? 1.5 : 1.0
                        )
                )
        } else {
            let ear = model.isTuckAnimating ? activeTuckRender.earRadius : layout.earRadius
            let shape = DockedDropShape(
                edge: dropEdgeForShape,
                earRadius: ear,
                outerCornerRadius: layout.outerCornerRadius
            )
            let contour = DockedDropContourShape(
                edge: dropEdgeForShape,
                earRadius: ear,
                outerCornerRadius: layout.outerCornerRadius
            )
            let rimAccent = compactNotchWidget == nil ? accentColor : .clear
            ZStack {
                shape.fill(compactNotchWidget == nil ? IslandTheme.Colors.surface : .black)

                if rimAccent != .clear && !model.isComposing && !model.isAgentHome {
                    shape.fill(
                        RadialGradient(
                            colors: [accentColor.opacity(state.phase == .error ? 0.16 : 0.10), Color.clear],
                            center: .center,
                            startRadius: 2,
                            endRadius: max(layout.dropWidth, layout.dropHeight) * 0.55
                        )
                    )
                }

                if model.isComposing || model.isAgentHome || layout.isHardwareNotch {
                    contour.stroke(
                        LinearGradient(
                            stops: [
                                .init(color: IslandTheme.Colors.rimSubtle, location: 0),
                                .init(color: IslandTheme.Colors.rimNeutral, location: 0.35),
                                .init(color: rimAccent == .clear ? IslandTheme.Colors.rimNeutral : rimAccent.opacity(0.45), location: 0.5),
                                .init(color: IslandTheme.Colors.rimNeutral, location: 0.65),
                                .init(color: IslandTheme.Colors.rimSubtle, location: 1)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        lineWidth: 0.75
                    )
                } else {
                    contour.stroke(IslandTheme.Colors.rimSubtle, lineWidth: 0.75)
                }
            }
        }
    }

    @ViewBuilder
    private var contentLayer: some View {
        if model.isOrb {
            draggingDropContent
        } else if model.isAgentHome {
            agentHomeContent
        } else if model.isComposing {
            composeContent
        } else if let notchWidget = activeUnifiedNotchWidget, model.canvasMode == .notchWidgetExpanded || notchWidget.showsExpanded {
            NotchWidgetExpandedContent(
                notchWidget: notchWidget,
                notchWidth: layout.isHardwareNotch ? model.screen.notchWidth : 140,
                notchHeight: notchHeight,
                earRadius: layout.earRadius,
                dropWidth: layout.dropWidth,
                showsFridayEyes: true,
                reduceMotion: reduceMotion,
                onFaceClick: {
                    onCloseNotchWidget()
                    onFaceClick()
                },
                onAction: onNotchWidgetAction,
                onContentHeight: onNotchWidgetContentHeight,
                faceView: { face() }
            )
        } else if let notchWidget = activeUnifiedNotchWidget, model.canvasMode == .notchWidgetHUD || notchWidget.showsHUD {
            NotchWidgetHUDContent(
                notchWidget: notchWidget,
                notchWidth: layout.isHardwareNotch ? model.screen.notchWidth : 140,
                notchHeight: notchHeight,
                earRadius: layout.earRadius,
                dropWidth: layout.dropWidth,
                showsFridayEyes: true,
                reduceMotion: reduceMotion,
                faceView: { face() }
            )
        } else if let notchWidget = activeUnifiedNotchWidget, model.canvasMode == .notchWidgetPeek || notchWidget.showsPeek {
            NotchWidgetPeekContent(
                notchWidget: notchWidget,
                notchWidth: layout.isHardwareNotch ? model.screen.notchWidth : 140,
                notchHeight: notchHeight,
                earRadius: layout.earRadius,
                dropWidth: layout.dropWidth,
                showsFridayEyes: true,
                reduceMotion: reduceMotion,
                onTapBody: onToggleNotchWidget,
                onDismiss: { onNotchWidgetAction("dismiss_peek", [:]) },
                onAction: onNotchWidgetAction,
                faceView: { face() }
            )
        } else if model.isHovered {
            hoverContent
        } else if layout.isHardwareNotch {
            hardwareNotchCompactContent
        } else {
            dockedCompactContent
        }
    }

    private var agentHomeContent: some View {
        AgentHomeView(
            state: state,
            model: model,
            layout: layout,
            faceInputs: faceInputs,
            reduceMotion: reduceMotion,
            onClose: onCloseAgentHome,
            onQuickAction: onAgentHomeQuickAction,
            onOpenAgentPrompt: onOpenAgentPrompt,
            onOpenFridayPrompt: onOpenFridayPrompt,
            onDismissPrompt: onPromptDismiss,
            onMeasuredHeight: { height in
                let clamped = max(IslandTheme.Size.agentHomeMinBodyHeight, min(layout.agentHomeMaxBodyHeight, ceil(height)))
                if abs(model.measuredAgentHomeHeight - clamped) > 1 {
                    model.measuredAgentHomeHeight = clamped
                    onLayoutNeeded()
                }
            }
        )
    }

    private var draggingDropContent: some View {
        face()
            .frame(width: 34, height: 34)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var composeContent: some View {
        let shown = model.composeContentShown
        let topPad: CGFloat
        if layout.isHardwareNotch {
            topPad = notchHeight
        } else if layout.isVerticalEdge {
            topPad = layout.earRadius
        } else {
            topPad = 0
        }
        let bottomPad: CGFloat = layout.isVerticalEdge ? layout.earRadius : 0
        let sidePad: CGFloat = layout.isVerticalEdge ? 0 : layout.earRadius

        return VStack(spacing: 0) {
            if topPad > 0 {
                Color.clear
                    .frame(height: topPad)
                    .overlay(alignment: .trailing) {
                        if layout.isHardwareNotch {
                            composeDashboardButton
                                .padding(.trailing, sidePad + 10)
                                .opacity(shown ? 1 : 0)
                        }
                    }
            }

            DropComposerBar(
                state: state,
                model: model,
                faceInputs: faceInputs,
                reduceMotion: reduceMotion,
                onSend: { text, images, files in
                    state.sendFromDrop(text, images: images, files: files)
                },
                onClose: onCloseCompose,
                onOpenChatWindow: {
                    onCloseCompose()
                    state.openChatWindow()
                },
                onNewChat: {
                    state.newChat()
                },
                onPromptStepBack: onPromptStepBack,
                onPromptStepNext: onPromptStepNext,
                onPromptSubmit: onPromptSubmit
            )
            .padding(.horizontal, sidePad)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ComposerHeightKey.self, value: geo.size.height)
                }
            )
            .onPreferenceChange(ComposerHeightKey.self) { height in
                let clamped = max(IslandTheme.Size.composerMinHeight, min(184, ceil(height)))
                if abs(model.measuredComposerHeight - clamped) > 1 {
                    model.measuredComposerHeight = clamped
                    onLayoutNeeded()
                }
            }
            .opacity(shown ? 1 : 0)
            .blur(radius: (reduceMotion || shown) ? 0 : 6)
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.14)
                    : .easeOut(duration: shown ? IslandTheme.Motion.contentFadeIn : IslandTheme.Motion.contentExit),
                value: shown
            )
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.14)
                    : .easeOut(duration: shown ? IslandTheme.Motion.contentBlurIn : IslandTheme.Motion.contentExit),
                value: shown
            )

            if let notchWidget = layout.composeNotchWidget {
                NotchWidgetExpandedContent(
                    notchWidget: notchWidget,
                    notchWidth: model.screen.notchWidth,
                    notchHeight: notchHeight,
                    earRadius: layout.earRadius,
                    dropWidth: layout.dropWidth,
                    showsFridayEyes: false,
                    showsHeader: false,
                    reduceMotion: reduceMotion,
                    onFaceClick: {},
                    onAction: onNotchWidgetAction,
                    onContentHeight: onComposeNotchCardsHeight,
                    faceView: { EmptyView() }
                )
                .opacity(shown ? 1 : 0)
                .animation(.easeOut(duration: shown ? IslandTheme.Motion.contentFadeIn : IslandTheme.Motion.contentExit), value: shown)
            }

            if bottomPad > 0 {
                Color.clear.frame(height: bottomPad)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var composeDashboardButton: some View {
        Button {
            onCloseCompose()
            state.perform(.dashboard)
        } label: {
            DropIcon(kind: DropIconKind(action: .dashboard), size: IslandTheme.Size.hoverIconGlyph, lineWidth: 1.5)
                .foregroundStyle(IslandTheme.Colors.hoverIcon)
                .frame(width: IslandTheme.Size.hoverButton, height: IslandTheme.Size.hoverButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(DropAction.dashboard.tooltipTitle)
    }

    private var bubbleStackOverlay: some View {
        let promptForStack = activeComposePrompt
        let rows = bubbleItems

        let stackX: CGFloat = {
            let stackVisualW = layout.bubbleColumnWidth + 36
            if layout.isVerticalEdge {
                return model.placement.edge == .right
                    ? (layout.panelSize.width - stackVisualW)
                    : 0
            }
            return (layout.panelSize.width - stackVisualW) * 0.5
        }()

        let stackFrameY: CGFloat = layout.stackUp
            ? 2
            : (layout.dropOriginInPanel.y + layout.dropHeight + IslandTheme.Spacing.bubbleStackOffset - 12)
        let stackHeight: CGFloat = layout.stackUp
            ? max(44, layout.dropOriginInPanel.y - IslandTheme.Spacing.bubbleStackOffset + 12)
            : max(44, layout.panelSize.height - stackFrameY - 2)

        let handleMeasuredHeight: (CGFloat) -> Void = { height in
            let measured = ceil(height)
            if abs(model.measuredBubbleStackHeight - measured) > 1 {
                model.measuredBubbleStackHeight = measured
                onLayoutNeeded()
            }
        }

        return VStack(spacing: 0) {
            if layout.stackUp { Spacer(minLength: 0) }
            if state.projectPickerOpen && model.isComposing {
                DropProjectPicker(
                    state: state,
                    query: model.composeDraft,
                    columnWidth: layout.bubbleColumnWidth,
                    maxHeight: min(layout.bubbleMaxHeight, stackHeight),
                    glassStyle: effectiveGlassStyle,
                    glassClarity: glassClarity,
                    onMeasuredHeight: handleMeasuredHeight
                )
            } else {
                DropBubbleStackView(
                    items: rows,
                    prompt: promptForStack,
                    promptCount: state.allPrompts.count,
                    promptIndex: activePromptIndex,
                    model: model,
                    isReplying: promptForStack == nil && state.chatReplying && !state.chatStreaming,
                    streaming: state.chatStreaming,
                    actionText: state.chatAction,
                    stackUp: layout.stackUp,
                    visible: model.bubblesVisible,
                    exiting: model.bubblesExiting,
                    columnWidth: layout.bubbleColumnWidth,
                    maxHeight: min(layout.bubbleMaxHeight, stackHeight),
                    glassStyle: effectiveGlassStyle,
                    glassClarity: glassClarity,
                    reduceMotion: reduceMotion,
                    onTapNudge: {
                        if !model.isComposing {
                            onNudgeClick()
                        }
                    },
                    onDismissNudge: {
                        state.nudge = ""
                    },
                    onSelectPromptIndex: onPromptSelectIndex,
                    onDismissPrompt: onPromptDismiss,
                    onDismissAllPrompts: onPromptDismissAll,
                    onLeavePromptUnread: onPromptLeaveUnread,
                    onPromptFocus: onPromptFocus,
                    onMeasuredHeight: handleMeasuredHeight
                )
            }
            if !layout.stackUp { Spacer(minLength: 0) }
        }
        .frame(width: layout.bubbleColumnWidth + 36, height: stackHeight)
        .offset(x: stackX, y: stackFrameY)
    }

    @ViewBuilder
    private var hoverContent: some View {
        if layout.isHardwareNotch {
            hardwareNotchHoverContent
        } else if layout.isVerticalEdge {
            verticalEdgeHoverContent
        } else {
            horizontalEdgeHoverContent
        }
    }

    private var hardwareNotchHoverContent: some View {
        let notchW = model.screen.notchWidth
        let notchH = notchHeight
        let bodyW = layout.dropWidth - layout.earRadius * 2
        let wingW = max(0, (bodyW - notchW) * 0.5)

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    if let notchWidget = activeUnifiedNotchWidget, notchWidget.showsMediaCompact {
                        NotchWidgetArtworkView(media: notchWidget.media, size: 20, cornerRadius: 5, showGlow: false, allowFlip: !notchWidget.disableArtworkFlip, reduceMotion: reduceMotion)
                            .contentShape(Rectangle())
                            .onTapGesture { onToggleNotchWidget() }
                    }
                    face()
                        .frame(width: 34, height: notchH - 4)
                        .contentShape(Rectangle())
                        .onTapGesture { onFaceClick() }
                }
                .frame(width: wingW, height: notchH, alignment: .center)

                Color.clear.frame(width: notchW)

                HStack(spacing: 2) {
                    ForEach(DropAction.allCases, id: \.self) { action in
                        hoverIconButton(for: action)
                    }
                    if let notchWidget = activeUnifiedNotchWidget {
                        Button {
                            onToggleNotchWidget()
                        } label: {
                            Group {
                                if notchWidget.showsMediaCompact {
                                    NotchWidgetWaveformView(media: notchWidget.media, style: notchWidget.waveformStyle, size: 7, reduceMotion: reduceMotion)
                                } else {
                                    Image(systemName: "waveform")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(IslandTheme.Colors.hoverIcon)
                                }
                            }
                            .frame(width: IslandTheme.Size.hoverButton, height: IslandTheme.Size.hoverButton)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Open Friday Notch")
                    }
                }
                .frame(width: wingW, height: notchH, alignment: .center)
            }
            .padding(.horizontal, layout.earRadius)
            .frame(height: notchH)

            if layout.showsExtraHoverInfo {
                hoverExtraStrip
                    .padding(.horizontal, layout.earRadius + 12)
                    .frame(height: 22)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var verticalEdgeHoverContent: some View {
        let faceButton = face()
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
            .onTapGesture { onFaceClick() }

        return VStack(spacing: 2) {
            if !layout.hoverGrowsUp {
                faceButton.padding(.bottom, 4)
            }

            if layout.hoverGrowsUp {
                Spacer(minLength: 0)
            }

            ForEach(DropAction.allCases, id: \.self) { action in
                hoverIconButton(for: action)
            }

            if !layout.hoverGrowsUp {
                Spacer(minLength: 0)
            }

            if layout.hoverGrowsUp {
                faceButton.padding(.top, 4)
            }
        }
        .padding(.vertical, layout.earRadius + 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: layout.hoverGrowsUp ? .bottom : .top)
    }

    private var horizontalEdgeHoverContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                face()
                    .frame(width: 32, height: 28)
                    .contentShape(Rectangle())
                    .onTapGesture { onFaceClick() }
                    .padding(.trailing, 4)

                ForEach(DropAction.allCases, id: \.self) { action in
                    hoverIconButton(for: action)
                }
            }
            .padding(.horizontal, layout.earRadius + 8)
            .frame(height: 36)

            if layout.showsExtraHoverInfo {
                hoverExtraStrip
                    .padding(.horizontal, layout.earRadius + 10)
                    .frame(height: 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func hoverIconButton(for action: DropAction) -> some View {
        let isFocused = model.hoveredAction == action
        let showNudgeBadge = action == .chat && showsNudge
        let iconVisible = model.hoverIconsShown
        let iconAnimation: Animation
        if reduceMotion {
            iconAnimation = .easeOut(duration: 0.14)
        } else if iconVisible {
            iconAnimation = .easeOut(duration: IslandTheme.Motion.hoverIconFadeIn).delay(IslandTheme.Motion.hoverIconFadeInDelay)
        } else {
            iconAnimation = .easeOut(duration: IslandTheme.Motion.hoverIconFadeOut)
        }

        return Button {
            onHoverActionChanged(nil)
            state.perform(action)
        } label: {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: IslandTheme.Radius.button, style: .continuous)
                    .fill(isFocused ? IslandTheme.Colors.hoverIconFill : .clear)
                    .frame(width: IslandTheme.Size.hoverButton, height: IslandTheme.Size.hoverButton)
                    .overlay(
                        DropIcon(
                            kind: DropIconKind(action: action),
                            size: IslandTheme.Size.hoverIconGlyph,
                            lineWidth: 1.5
                        )
                        .foregroundStyle(isFocused ? Color.white : IslandTheme.Colors.hoverIcon)
                        .shadow(color: Color.black.opacity(0.55), radius: 1.5, x: 0, y: 0.5)
                    )

                if showNudgeBadge {
                    Circle()
                        .fill(palette.accentNudge)
                        .frame(width: 6, height: 6)
                        .offset(x: -2, y: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .opacity(iconVisible ? 1 : 0)
        .animation(iconAnimation, value: iconVisible)
        .animation(.easeOut(duration: 0.12), value: isFocused)
        .onHover { inside in
            if inside {
                onHoverActionChanged(action)
            } else if model.hoveredAction == action {
                onHoverActionChanged(nil)
            }
        }
    }

    @ViewBuilder
    private func tooltipOverlay(for action: DropAction) -> some View {
        let idx = CGFloat(DropAction.allCases.firstIndex(of: action) ?? 0)
        let iconCount = CGFloat(DropAction.allCases.count)
        let iconsTotalW: CGFloat = iconCount * IslandTheme.Size.hoverButton + max(0, iconCount - 1) * 2
        let tip = DropTooltipBadge(text: action.tooltipTitle)

        if layout.isVerticalEdge {
            let iconBlockTop = layout.dropOriginInPanel.y + layout.earRadius + 6 + (layout.hoverGrowsUp ? 0 : 34)
            let buttonCenterY = iconBlockTop + idx * IslandTheme.Size.hoverIconStep + IslandTheme.Size.hoverButton * 0.5
            let isRight = model.placement.edge == .right
            let tipWidth: CGFloat = 104
            HStack {
                if isRight { Spacer(minLength: 0) }
                tip
                if !isRight { Spacer(minLength: 0) }
            }
            .frame(width: tipWidth)
            .position(
                x: isRight ? (layout.dropOriginInPanel.x - 6 - tipWidth * 0.5) : (layout.dropOriginInPanel.x + layout.dropWidth + 6 + tipWidth * 0.5),
                y: min(max(buttonCenterY, 16), layout.panelSize.height - 16)
            )
            .allowsHitTesting(false)
        } else if layout.isHardwareNotch {
            let bodyW = layout.dropWidth - layout.earRadius * 2
            let wingW = max(0, (bodyW - model.screen.notchWidth) * 0.5)
            let rightWingStart = layout.dropOriginInPanel.x + layout.earRadius + wingW + model.screen.notchWidth
            let iconsStart = rightWingStart + (wingW - iconsTotalW) * 0.5
            let buttonCenterX = iconsStart + idx * IslandTheme.Size.hoverIconStep + IslandTheme.Size.hoverButton * 0.5
            tip
                .position(
                    x: min(max(buttonCenterX, 54), layout.panelSize.width - 54),
                    y: layout.dropOriginInPanel.y + layout.dropHeight + 16
                )
                .allowsHitTesting(false)
        } else {
            let rowTotalW: CGFloat = 32 + 4 + 2 + iconsTotalW
            let rowStart = layout.dropOriginInPanel.x + (layout.dropWidth - rowTotalW) * 0.5
            let buttonCenterX = rowStart + 38 + idx * IslandTheme.Size.hoverIconStep + IslandTheme.Size.hoverButton * 0.5
            let isBottom = model.placement.edge == .bottom
            tip
                .position(
                    x: min(max(buttonCenterX, 54), layout.panelSize.width - 54),
                    y: isBottom ? (layout.dropOriginInPanel.y - 16) : (layout.dropOriginInPanel.y + layout.dropHeight + 16)
                )
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var hoverExtraStrip: some View {
        if state.phase == .error && !trimmedError.isEmpty {
            HStack(spacing: 5) {
                Circle()
                    .fill(palette.accentError)
                    .frame(width: 6, height: 6)
                Text(trimmedError)
                    .font(IslandTheme.Typography.rowDetail)
                    .foregroundStyle(palette.accentErrorLight)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        } else if showsNudge {
            Button {
                onNudgeClick()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(palette.accentNudge)
                        .frame(width: 6, height: 6)
                    Text(trimmedNudge)
                        .font(IslandTheme.Typography.rowDetail)
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .buttonStyle(.plain)
        } else if state.phase == .acting && !trimmedAction.isEmpty {
            HStack(spacing: 5) {
                ActingOrbitalSpinner(reduceMotion: reduceMotion, size: 11, palette: palette)
                Text(trimmedAction)
                    .font(IslandTheme.Typography.rowDetail)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var hardwareNotchCompactContent: some View {
        let tuck = activeTuckRender
        let tunedW = model.screen.notchWidth + CGFloat(compactNotchWidget?.notchAdjustedWidth ?? 0)
        let tunedH = notchHeight + CGFloat(compactNotchWidget?.notchAdjustedHeight ?? 0)
        let dropW = model.isTuckAnimating ? tuck.dropSize.width : layout.dropWidth
        let ear = model.isTuckAnimating ? tuck.earRadius : layout.earRadius
        let bodyW = max(0, dropW - ear * 2)
        let wingW = max(0, (bodyW - tunedW) * 0.5)
        let showingArtworkPeek = model.notchWidgetArtworkHoverPeek && (compactNotchWidget?.showsMediaCompact == true)
        let musicEnergy: CGFloat? = {
            guard !reduceMotion, model.canvasMode == .compact, !showingArtworkPeek,
                  let widget = activeUnifiedNotchWidget, widget.showsMediaCompact, widget.media.isPlaying,
                  widget.liveWaveform, !widget.disableCompactWaveform, !showsNudge, activeNotificationPrompt == nil,
                  !(widget.focusEnabled && widget.focus.active && widget.focusReplacesWaveform)
            else { return nil }
            return CGFloat(max(0, min(1, (widget.media.waveformEnergy - 0.02) / 0.98)))
        }()
        let beat = musicEnergy ?? 0

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                if wingW > 0.5 {
                    Color.clear
                        .frame(width: wingW, height: tunedH)
                        .overlay(alignment: .trailing) {
                            HStack(spacing: 6) {
                                if let notchWidget = compactNotchWidget, notchWidget.showsMediaCompact {
                                    NotchWidgetArtworkView(
                                        media: notchWidget.media,
                                        size: showingArtworkPeek ? 22 : 19,
                                        cornerRadius: 5,
                                        showGlow: false,
                                        allowFlip: !notchWidget.disableArtworkFlip,
                                        reduceMotion: reduceMotion
                                    )
                                    .onHover { onArtworkHoverPeekChanged($0) }
                                }
                                face()
                                    .frame(width: (compactNotchWidget?.hasCompactLiveActivity == true) ? 30 : 34, height: tunedH)
                                    .animation(musicEnergy == nil ? nil : .easeOut(duration: 0.12)) { eyes in
                                        eyes.scaleEffect(x: 1, y: 1 - 0.08 * beat * beat)
                                            .offset(y: -3 * beat)
                                    }
                                    .scaleEffect(model.isPointerOver ? 1.08 : 1.0)
                                    .scaleEffect(x: tuck.eyeScaleX, y: tuck.eyeScaleY)
                                    .offset(tuck.contentOffset)
                                    .opacity(tuck.contentOpacity)
                                    .animation(.spring(duration: 0.3, bounce: 0.2), value: model.isPointerOver)
                            }
                        }
                        .clipped()
                }

                Color.clear.frame(width: min(tunedW, bodyW))

                if wingW > 0.5 {
                    Color.clear
                        .frame(width: wingW, height: tunedH)
                        .overlay {
                            trailingWing
                                .opacity(tuck.contentOpacity)
                        }
                        .clipped()
                }
            }
            .padding(.horizontal, ear)
            .frame(height: tunedH)

            if showingArtworkPeek, let notchWidget = compactNotchWidget {
                let shownTitle = notchWidget.hideMediaTitleExtras ? notchWidget.media.cleanTitle : notchWidget.media.title
                let marqueeLine = notchWidget.media.artist.isEmpty ? shownTitle : "\(shownTitle)  ∙  \(notchWidget.media.artist)"
                HStack(spacing: 5) {
                    Image(systemName: "music.note")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.8))
                    NotchWidgetMarqueeText(
                        text: marqueeLine,
                        font: .system(size: 11.5, weight: .semibold),
                        color: NotchWidgetPalette.stoneBrighter.opacity(0.88),
                        reduceMotion: reduceMotion
                    )
                }
                .padding(.horizontal, ear + 14)
                .padding(.bottom, 7)
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            } else if state.phase == .error && model.showsBriefError && !trimmedError.isEmpty {
                HStack(spacing: 5) {
                    Circle()
                        .fill(palette.accentError)
                        .frame(width: 6, height: 6)
                    Text(trimmedError)
                        .font(IslandTheme.Typography.rowDetail)
                        .foregroundStyle(palette.accentErrorLight)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, layout.earRadius + IslandTheme.Spacing.md)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }

    private var dockedCompactContent: some View {
        let tuck = activeTuckRender
        let isVertical = layout.isVerticalEdge
        let padH: CGFloat = isVertical ? 0 : layout.earRadius
        let padV: CGFloat = isVertical ? layout.earRadius : 0

        return HStack(spacing: 6) {
            face()
                .frame(width: 32, height: 28)
                .scaleEffect(model.isPointerOver ? 1.08 : 1.0)
                .scaleEffect(x: tuck.eyeScaleX, y: tuck.eyeScaleY)
                .offset(tuck.contentOffset)
                .opacity(tuck.contentOpacity)
                .animation(.spring(duration: 0.3, bounce: 0.2), value: model.isPointerOver)
                .overlay(alignment: .bottom) {
                    if showsMeter {
                        meter(size: 4.5)
                            .offset(y: 4)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if state.phase == .idle, let prompt = activeNotificationPrompt {
                        NudgeDotView(
                            reduceMotion: reduceMotion,
                            size: 6.5,
                            palette: palette,
                            color: PromptVisualTokens.dotColor(for: prompt, palette: palette)
                        )
                        .offset(x: 3, y: -2)
                    }
                }

            if state.phase == .error && model.showsBriefError && !trimmedError.isEmpty {
                Text(trimmedError)
                    .font(IslandTheme.Typography.rowDetail)
                    .foregroundStyle(palette.accentErrorLight)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, padH + (state.phase != .idle ? 6 : 0))
        .padding(.vertical, padV)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    @ViewBuilder
    private var trailingWing: some View {
        switch state.phase {
        case .idle:
            if let prompt = activeNotificationPrompt {
                NudgeDotView(
                    reduceMotion: reduceMotion,
                    palette: palette,
                    color: PromptVisualTokens.dotColor(for: prompt, palette: palette)
                )
            } else if showsNudge {
                NudgeDotView(reduceMotion: reduceMotion, palette: palette)
            } else if let notchWidget = activeUnifiedNotchWidget {
                if notchWidget.focusEnabled && notchWidget.focus.active && (notchWidget.focusReplacesWaveform || !notchWidget.showsMediaCompact) {
                    Image(systemName: notchWidget.focus.symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color(notchWidgetHex: notchWidget.focus.colorHex))
                } else if notchWidget.showsMediaCompact {
                    if notchWidget.liveWaveform && !notchWidget.disableCompactWaveform {
                        NotchWidgetWaveformView(media: notchWidget.media, style: notchWidget.waveformStyle, size: 7, reduceMotion: reduceMotion)
                    } else {
                        Image(systemName: notchWidget.media.isPlaying ? "music.note" : "pause.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(notchWidgetHex: notchWidget.media.artworkColorHex))
                    }
                }
            }
        case .connecting, .listening, .thinking, .speaking:
            meter()
        case .acting:
            ActingOrbitalSpinner(reduceMotion: reduceMotion, size: 12, palette: palette)
        case .error:
            Image(systemName: "exclamationmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(palette.accentErrorLight)
        }
    }
}
