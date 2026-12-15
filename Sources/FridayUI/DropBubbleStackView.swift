import AppKit
import FridayChat
import SwiftUI

struct BubbleStackContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct DropBubbleStackView: View {
    let items: [DropBubbleItem]
    let prompt: IslandPromptItem?
    let promptCount: Int
    let promptIndex: Int
    @ObservedObject var model: IslandModel
    let replying: Bool
    let actionText: String
    let engine: ChatEngine?
    let stackUp: Bool
    let visible: Bool
    let exiting: Bool
    let columnWidth: CGFloat
    let maxHeight: CGFloat
    let glassStyle: GlassStyle
    let glassClarity: Double
    let reduceMotion: Bool
    let onTapNudge: (() -> Void)?
    let onDismissNudge: (() -> Void)?
    let onSelectPromptIndex: (Int) -> Void
    let onDismissPrompt: (String) -> Void
    let onDismissAllPrompts: () -> Void
    let onLeavePromptUnread: (() -> Void)?
    let onPromptFocus: () -> Void
    let onMeasuredHeight: (CGFloat) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var measuredContentHeight: CGFloat = 0

    private var overflows: Bool {
        measuredContentHeight > maxHeight + 1
    }

    private var showsSheet: Bool {
        prompt == nil && !items.isEmpty
    }

    private var sheetAnimation: Animation {
        if reduceMotion { return .easeOut(duration: 0.16) }
        return exiting ? IslandTheme.Motion.bubbleExitCurve : IslandTheme.Motion.bubbleMoveSpring
    }

    var body: some View {
        ScrollViewReader { proxy in
            let scroll = ScrollView(.vertical) {
                VStack(spacing: IslandTheme.Spacing.chatRowGap) {
                    if let prompt {
                        DropPromptBubbleRow(
                            item: prompt,
                            totalCount: promptCount,
                            currentIndex: promptIndex,
                            model: model,
                            maxBubbleWidth: columnWidth,
                            stackUp: stackUp,
                            visible: visible,
                            exiting: exiting,
                            glassStyle: glassStyle,
                            glassClarity: glassClarity,
                            reduceMotion: reduceMotion,
                            onSelectIndex: onSelectPromptIndex,
                            onDismiss: { onDismissPrompt(prompt.id) },
                            onDismissAll: onDismissAllPrompts,
                            onLeaveUnread: prompt.kind == .agentFinished ? onLeavePromptUnread : nil,
                            onFocus: onPromptFocus
                        )
                        .id("prompt-\(prompt.id)")
                    } else {
                        let latestReplyID = items.last(where: { !$0.fromUser && !$0.isNudge })?.id
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            DropChatRow(
                                item: item,
                                live: replying && index == items.count - 1 && !item.fromUser,
                                latest: item.id == latestReplyID,
                                actionText: actionText,
                                engine: engine,
                                stackUp: stackUp,
                                staggerIndex: stackUp ? items.count - 1 - index : index,
                                visible: visible,
                                exiting: exiting,
                                glassStyle: glassStyle,
                                glassClarity: glassClarity,
                                reduceMotion: reduceMotion,
                                onTapNudge: onTapNudge,
                                onDismissNudge: onDismissNudge
                            )
                            .id(item.id)
                        }
                    }
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 18)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: BubbleStackContentHeightKey.self, value: ceil(geo.size.height))
                    }
                )
            }
            .scrollContentBackground(.hidden)
            .scrollIndicators(overflows ? .visible : .hidden)
            .scrollClipDisabled(!overflows)
            .background(Color.clear)

            Group {
                if #available(macOS 26, *) {
                    sheeted(scroll.scrollEdgeEffectHidden(true, for: .all))
                } else {
                    sheeted(scroll)
                }
            }
            .onPreferenceChange(BubbleStackContentHeightKey.self) { height in
                if height > 1 && abs(measuredContentHeight - height) > 0.5 {
                    measuredContentHeight = height
                    onMeasuredHeight(height)
                }
            }
            .onChange(of: items.count) { _, _ in
                if prompt == nil { scrollToLatest(proxy) }
            }
            .onChange(of: items.last?.message) { _, _ in
                if prompt == nil { scrollToLatest(proxy) }
            }
            .onChange(of: model.promptHighlightedOption) { _, newIdx in
                guard model.promptKeyboardNavigating, let prompt,
                      model.promptStepIndex >= 0, model.promptStepIndex < prompt.questions.count else { return }
                let q = prompt.questions[model.promptStepIndex]
                guard newIdx >= 0, newIdx < q.options.count else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo("opt-\(q.id)-\(newIdx)", anchor: .center)
                }
            }
            .onChange(of: prompt?.id) { _, _ in
                measuredContentHeight = 0
            }
            .onChange(of: model.promptStepIndex) { _, _ in
                measuredContentHeight = 0
            }
            .onAppear {
                if prompt == nil { scrollToLatest(proxy) }
            }
        }
    }

    private func sheeted(_ content: some View) -> some View {
        content
            .frame(width: columnWidth + 36)
            .frame(height: measuredContentHeight > 1 ? min(measuredContentHeight, maxHeight) : nil)
            .frame(maxHeight: maxHeight)
            .background {
                if showsSheet {
                    DropGlassFill(
                        shape: RoundedRectangle(cornerRadius: IslandTheme.Radius.chatSheet, style: .continuous),
                        style: GlassSettings.effectiveStyle(glassStyle, reduceTransparency: reduceTransparency),
                        clarity: glassClarity,
                        isDark: colorScheme == .dark
                    )
                    .opacity(visible && !exiting ? 1 : 0)
                    .animation(sheetAnimation, value: visible && !exiting)
                }
            }
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        if let last = items.last {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }
}

func inlineMarkdownText(_ text: String) -> Text {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    if let attributed = try? AttributedString(markdown: text, options: options) {
        return Text(attributed)
    }
    return Text(text)
}

private struct DropChatRow: View {
    let item: DropBubbleItem
    let live: Bool
    let latest: Bool
    let actionText: String
    let engine: ChatEngine?
    let stackUp: Bool
    let staggerIndex: Int
    let visible: Bool
    let exiting: Bool
    let glassStyle: GlassStyle
    let glassClarity: Double
    let reduceMotion: Bool
    let onTapNudge: (() -> Void)?
    let onDismissNudge: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isDark: Bool { colorScheme == .dark }

    private var yOffset: CGFloat {
        guard !reduceMotion else { return 0 }
        let sign: CGFloat = stackUp ? 1 : -1
        if exiting { return 14 * sign }
        return visible ? 0 : 18 * sign
    }

    private var scale: CGFloat {
        guard !reduceMotion else { return 1 }
        if exiting { return 0.94 }
        return visible ? 1.0 : 0.96
    }

    private var rowAnimation: Animation {
        if reduceMotion {
            return .easeOut(duration: 0.16)
        }
        if exiting {
            return IslandTheme.Motion.bubbleExitCurve
                .delay(Double(min(staggerIndex, 8)) * IslandTheme.Motion.bubbleExitStagger)
        }
        return IslandTheme.Motion.bubbleMoveSpring
            .delay(Double(min(staggerIndex, 8)) * IslandTheme.Motion.bubbleEnterStagger)
    }

    var body: some View {
        Group {
            if item.isNudge {
                nudge
            } else if item.fromUser {
                UserMessageRow(message: item.message)
            } else {
                ReplyView(
                    message: item.message,
                    working: live ? actionText : nil,
                    streaming: live,
                    engine: engine,
                    compact: true,
                    showsFace: latest,
                    gaze: { IslandPointerGaze.vector(for: $0) }
                )
            }
        }
        .offset(y: yOffset)
        .scaleEffect(scale, anchor: item.fromUser ? .bottomTrailing : .bottomLeading)
        .opacity(visible && !exiting ? 1 : 0)
        .animation(rowAnimation, value: visible)
        .animation(rowAnimation, value: exiting)
    }

    private var nudge: some View {
        let shape = RoundedRectangle(cornerRadius: IslandTheme.Radius.bubble, style: .continuous)
        let ink = isDark ? IslandTheme.Colors.bubbleGlassDarkText : IslandTheme.Colors.bubbleGlassLightText
        return HStack(alignment: .top, spacing: 6) {
            inlineMarkdownText(item.text)
                .font(IslandTheme.Typography.bubbleText)
                .lineSpacing(3)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            if let onDismissNudge {
                Button(action: onDismissNudge) {
                    DropIcon(kind: .close, size: 10, lineWidth: 1.6)
                        .foregroundStyle(ink.opacity(0.60))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 9)
        .padding(.horizontal, 13)
        .background(DropGlassFill(
            shape: shape,
            style: GlassSettings.effectiveStyle(glassStyle, reduceTransparency: reduceTransparency),
            clarity: glassClarity,
            isDark: isDark
        ))
        .contentShape(shape)
        .onTapGesture { onTapNudge?() }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DropGlassFill<S: InsettableShape>: View {
    let shape: S
    let style: GlassStyle
    let clarity: Double
    let isDark: Bool

    var body: some View {
        let rim = isDark ? IslandTheme.Colors.bubbleGlassDarkRim : IslandTheme.Colors.bubbleGlassLightRim

        Group {
            if style == .solid {
                shape
                    .fill(isDark ? IslandTheme.Colors.bubbleGlassDarkSolid : IslandTheme.Colors.bubbleGlassLightSolid)
                    .overlay(shape.strokeBorder(rim, lineWidth: 0.5))
            } else if isDark {
                let clearAdjust = style == .clear ? max(0.55, 0.85 - clarity * 0.25) : 1.0
                let fill = IslandTheme.Colors.bubbleGlassDarkSolid.opacity(0.84 * clearAdjust)

                ZStack {
                    if #available(macOS 26, *) {
                        Color.clear
                            .glassEffect(.clear, in: shape)
                    } else {
                        shape.fill(.ultraThinMaterial)
                    }
                    shape.fill(fill)
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.38), rim],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                }
            } else {
                let lightOpacity = style == .clear ? max(0.76, 0.90 - clarity * 0.14) : 0.86
                ZStack {
                    shape.fill(.ultraThinMaterial)
                        .environment(\.colorScheme, .light)
                    shape.fill(IslandTheme.Colors.bubbleGlassLightSolid.opacity(lightOpacity))
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.95), rim],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                }
            }
        }
        .shadow(
            color: Color.black.opacity(isDark ? 0.32 : 0.14),
            radius: isDark ? 7 : 6,
            x: 0,
            y: 4
        )
        .shadow(
            color: Color.black.opacity(isDark ? 0.22 : 0.08),
            radius: 1.5,
            x: 0,
            y: 1
        )
    }
}
