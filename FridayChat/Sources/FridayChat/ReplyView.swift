import SwiftUI

public struct ReplyView: View {
    let message: ChatMessage
    let working: String?
    let streaming: Bool
    let engine: ChatEngine?
    let compact: Bool
    let showsFace: Bool
    let gaze: ((CGRect) -> CGPoint)?

    @State private var thoughtExpanded: Bool
    @State private var showingSources: Bool
    @State private var highlightedSources: [ChatSource] = []
    @State private var copied = false
    @State private var selectedImage: String?
    @State private var selectingText = false
    @State private var justFinished = false
    @ObservedObject private var reader = SpeechReader.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(message: ChatMessage, working: String?, streaming: Bool, engine: ChatEngine?,
                defaultThoughtExpanded: Bool = false, defaultSourcesOpen: Bool = false,
                compact: Bool = false, showsFace: Bool = true, gaze: ((CGRect) -> CGPoint)? = nil) {
        self.message = message
        self.working = working
        self.streaming = streaming
        self.engine = engine
        self.compact = compact
        self.showsFace = showsFace
        self.gaze = gaze
        _thoughtExpanded = State(initialValue: defaultThoughtExpanded)
        _showingSources = State(initialValue: defaultSourcesOpen)
    }

    private var isThinkingNow: Bool {
        message.text.isEmpty && !message.thought.isEmpty && (streaming || message.thoughtSeconds == nil)
    }

    private var hasThought: Bool {
        !message.thought.isEmpty || message.thoughtSeconds != nil
    }

    private var isSearchingWeb: Bool {
        if let working, working.localizedCaseInsensitiveContains("search") { return true }
        return !message.queries.isEmpty && message.sources.isEmpty && message.text.isEmpty
    }

    private var cleanGrounding: (sources: [ChatSource], citations: [ChatCitation]) {
        deduplicatedSourcesAndCitations(sources: message.sources, citations: message.citations)
    }

    private var workingText: String? {
        guard streaming && message.text.isEmpty && message.images.isEmpty, let working, !working.isEmpty else { return nil }
        return working
    }

    private var showsHeader: Bool {
        !compact || showsFace || hasThought || isSearchingWeb || workingText != nil
    }

    private var isActiveFace: Bool {
        streaming || isThinkingNow || isSearchingWeb || justFinished
    }

    private var faceInputs: FaceInputs {
        if isSearchingWeb {
            return FaceInputs(phase: .searching, startAwake: true)
        }
        if isThinkingNow || (streaming && message.text.isEmpty && message.images.isEmpty) {
            return FaceInputs(phase: .thinking, startAwake: true)
        }
        if streaming {
            return FaceInputs(phase: .speaking, startAwake: true, speechBounce: true)
        }
        if justFinished {
            return FaceInputs(phase: .idle, awake: true, cheer: true, startAwake: true)
        }
        return FaceInputs(phase: .idle, awake: true, startAwake: true)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsHeader {
            HStack(alignment: .center, spacing: 8) {
                if !compact {
                    FridayEyeBadge(
                        inputs: faceInputs,
                        width: 36,
                        height: 22,
                        animated: isActiveFace,
                        glow: streaming || isThinkingNow || isSearchingWeb
                    )
                } else if showsFace {
                    FridayFace(
                        inputs: faceInputs,
                        isLight: colorScheme == .light,
                        reduceMotion: reduceMotion,
                        gaze: gaze,
                        moodOverride: faceInputs.phase == .searching ? .sassy : nil
                    )
                    .frame(width: 26, height: 16)
                }

                if hasThought {
                    ThinkingTrigger(
                        seconds: message.thoughtSeconds,
                        active: isThinkingNow,
                        expanded: $thoughtExpanded
                    )
                } else if isSearchingWeb {
                    ShimmerText(text: "Searching the web", font: ChatTheme.doto(size: 14, weight: 800))
                } else if let workingText {
                    ShimmerText(text: workingText, font: ChatTheme.doto(size: 14, weight: 800))
                } else if !compact {
                    Text("FRIDAY")
                        .font(ChatTheme.doto(size: 12.5, weight: 800))
                        .foregroundStyle(streaming ? ChatTheme.mint : ChatTheme.inkSecondary)
                }

                Spacer(minLength: 0)
            }
            }

            if hasThought && thoughtExpanded && !message.thought.isEmpty {
                Text(message.thought)
                    .font(.footnote)
                    .foregroundStyle(ChatTheme.inkSecondary)
                    .lineSpacing(3)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ChatTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 0.85))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if isSearchingWeb && (hasThought || !message.queries.isEmpty) {
                WebSearchStatusRow(queries: message.queries, showHeader: hasThought)
            }

            let nonSearchActions = message.actions.filter { !$0.localizedCaseInsensitiveContains("search") }
            if !nonSearchActions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(nonSearchActions, id: \.self) { action in
                        Label(action, systemImage: "sparkle")
                            .font(.footnote)
                            .foregroundStyle(ChatTheme.inkSecondary)
                    }
                }
            }

            let grounding = cleanGrounding
            if !message.text.isEmpty {
                MarkdownView(message.text, streaming: streaming, citations: grounding.citations, sources: grounding.sources) { cited in
                    highlightedSources = cited
                    showingSources = true
                }
            }

            if !message.images.isEmpty {
                GeneratedImagesGrid(images: message.images) { selectedImage = $0 }
            }

            if !grounding.sources.isEmpty {
                SourcesButton(sources: grounding.sources) {
                    highlightedSources = []
                    showingSources = true
                }
            }

            if let engine, !streaming && (!message.text.isEmpty || !message.images.isEmpty) {
                MessageActionsBar(
                    message: message,
                    compact: compact,
                    copied: copied,
                    speaking: reader.speakingID == message.id,
                    onCopy: {
                        copyToClipboard(message.text)
                        ChatHaptics.tap()
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    },
                    onSpeak: {
                        ChatHaptics.tap()
                        reader.toggle(id: message.id, text: message.text)
                    },
                    onRate: { value in
                        ChatHaptics.tap()
                        engine.rate(message.id, message.feedback == value ? 0 : value)
                    },
                    onRegenerate: {
                        ChatHaptics.tap()
                        engine.regenerate(message.id)
                    },
                    onSelectText: {
                        ChatHaptics.tap()
                        selectingText = true
                    },
                    onVersion: { index in
                        ChatHaptics.tap()
                        engine.showVersion(message.id, index)
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: streaming) { wasStreaming, isStreaming in
            if wasStreaming && !isStreaming && (!message.text.isEmpty || !message.images.isEmpty) {
                justFinished = true
                Task {
                    try? await Task.sleep(for: .milliseconds(1100))
                    justFinished = false
                }
            }
        }
        #if os(macOS)
        .popover(isPresented: $showingSources, arrowEdge: .bottom) {
            SourcesSheet(sources: cleanGrounding.sources, highlighted: highlightedSources, queries: message.queries)
                .frame(width: 360, height: 420)
        }
        #else
        .sheet(isPresented: $showingSources) {
            SourcesSheet(sources: cleanGrounding.sources, highlighted: highlightedSources, queries: message.queries)
        }
        #endif
        #if os(iOS)
        .fullScreenCover(isPresented: Binding(get: { selectedImage != nil }, set: { if !$0 { selectedImage = nil } })) {
            if let base64 = selectedImage {
                GeneratedImageLightbox(base64: base64)
            }
        }
        .sheet(isPresented: $selectingText) {
            SelectTextSheet(text: message.text)
        }
        #endif
    }
}

private struct ThinkingTrigger: View {
    let seconds: Double?
    let active: Bool
    @Binding var expanded: Bool

    private var heading: String {
        if active { return "Thinking..." }
        guard let seconds else { return "Thought" }
        let rounded = Int(seconds.rounded())
        if rounded <= 0 { return "Thought for <1s" }
        if rounded == 1 { return "Thought for 1s" }
        return "Thought for \(rounded)s"
    }

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.22)) { expanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                if active {
                    ShimmerText(text: heading, font: ChatTheme.doto(size: 14, weight: 800))
                } else {
                    Text(heading)
                        .font(ChatTheme.doto(size: 13.5, weight: 800))
                        .foregroundStyle(ChatTheme.inkSecondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(ChatTheme.mint.opacity(0.8))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ShimmerText: View {
    let text: String
    var font: Font = ChatTheme.doto(size: 13.5, weight: 700)
    @State private var phase: CGFloat = -0.8
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let mint = ChatTheme.mint(colorScheme)
        Text(text)
            .font(font)
            .foregroundStyle(ChatTheme.inkSecondary)
            .overlay {
                if !reduceMotion {
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, mint, .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: max(geo.size.width * 0.55, 44))
                        .offset(x: phase * geo.size.width)
                        .onAppear {
                            withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                                phase = 1.35
                            }
                        }
                    }
                    .mask(Text(text).font(font))
                }
            }
    }
}

private struct WebSearchStatusRow: View {
    let queries: [String]
    let showHeader: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showHeader {
                HStack(spacing: 6) {
                    Image(systemName: "globe")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ChatTheme.mint)
                    ShimmerText(text: "Searching the web", font: ChatTheme.doto(size: 13, weight: 700))
                }
            }
            if !queries.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(queries, id: \.self) { query in
                            HStack(spacing: 5) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(ChatTheme.mint)
                                Text(query)
                                    .font(.caption)
                                    .foregroundStyle(ChatTheme.inkSecondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .fridayGlass(in: Capsule())
                        }
                    }
                }
            }
        }
    }
}

private struct MessageActionsBar: View {
    let message: ChatMessage
    let compact: Bool
    let copied: Bool
    let speaking: Bool
    let onCopy: () -> Void
    let onSpeak: () -> Void
    let onRate: (Int) -> Void
    let onRegenerate: () -> Void
    let onSelectText: () -> Void
    let onVersion: (Int) -> Void

    private var iconSize: CGFloat { compact ? 11 : 13.5 }
    private var buttonSize: CGFloat { compact ? 22 : 32 }

    var body: some View {
        if compact {
            HStack(spacing: 0) {
                actionButton(copied ? "checkmark" : "doc.on.doc", label: copied ? "Copied" : "Copy", active: copied, action: onCopy)
                actionButton(speaking ? "stop.circle.fill" : "speaker.wave.2", label: speaking ? "Stop reading" : "Read aloud", active: speaking, action: onSpeak)
                feedbackMenu
                actionButton("arrow.clockwise", label: "Regenerate", active: false, action: onRegenerate)
                shareButton
                if message.versions.count > 1 {
                    versionPager
                }
            }
            .padding(.leading, -5)
        } else {
            fullBar
        }
    }

    private var feedbackMenu: some View {
        let symbol = message.feedback == -1 ? "hand.thumbsdown.fill" : (message.feedback == 1 ? "hand.thumbsup.fill" : "hand.thumbsup")
        return Menu {
            Button("Good response", systemImage: "hand.thumbsup") { onRate(1) }
            Button("Bad response", systemImage: "hand.thumbsdown") { onRate(-1) }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(message.feedback != 0 ? ChatTheme.mint : ChatTheme.inkSecondary)
                .frame(width: buttonSize, height: buttonSize)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        #if os(macOS)
        .menuIndicator(.hidden)
        #endif
        .fixedSize()
        .accessibilityLabel("Rate response")
    }

    private var shareButton: some View {
        ShareLink(item: message.text) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(ChatTheme.inkSecondary)
                .frame(width: buttonSize, height: buttonSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Share")
    }

    private var fullBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 1) {
                actionButton(copied ? "checkmark" : "doc.on.doc", label: copied ? "Copied" : "Copy", active: copied, action: onCopy)
                actionButton(speaking ? "stop.circle.fill" : "speaker.wave.2", label: speaking ? "Stop reading" : "Read aloud", active: speaking, action: onSpeak)
                actionButton(message.feedback == 1 ? "hand.thumbsup.fill" : "hand.thumbsup", label: "Good response", active: message.feedback == 1) { onRate(1) }
                actionButton(message.feedback == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown", label: "Bad response", active: message.feedback == -1) { onRate(-1) }
                actionButton("arrow.clockwise", label: "Regenerate", active: false, action: onRegenerate)
                shareButton
                #if os(iOS)
                actionButton("selection.pin.in.out", label: "Select text", active: false, action: onSelectText)
                #endif
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .fridayGlass(in: Capsule())

            if message.versions.count > 1 {
                versionPager
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .fridayGlass(in: Capsule())
            }
        }
        .padding(.top, 2)
    }

    private var versionPager: some View {
        let chevronW: CGFloat = compact ? 18 : 24
        let chevronH: CGFloat = compact ? 22 : 28
        return HStack(spacing: 2) {
            Button {
                if message.version > 0 { onVersion(message.version - 1) }
            } label: {
                Image(systemName: "chevron.left")
                    .font(compact ? .system(size: 9, weight: .semibold) : .caption.weight(.semibold))
                    .frame(width: chevronW, height: chevronH)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(message.version <= 0)
            .foregroundStyle(message.version > 0 ? ChatTheme.inkSecondary : ChatTheme.inkMuted.opacity(0.4))
            .accessibilityLabel("Previous version")

            Text("\(message.version + 1)/\(message.versions.count)")
                .font(ChatTheme.doto(size: compact ? 10 : 11.5, weight: 700))
                .foregroundStyle(ChatTheme.inkSecondary)

            Button {
                if message.version < message.versions.count - 1 { onVersion(message.version + 1) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(compact ? .system(size: 9, weight: .semibold) : .caption.weight(.semibold))
                    .frame(width: chevronW, height: chevronH)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(message.version >= message.versions.count - 1)
            .foregroundStyle(message.version < message.versions.count - 1 ? ChatTheme.inkSecondary : ChatTheme.inkMuted.opacity(0.4))
            .accessibilityLabel("Next version")
        }
    }

    private func actionButton(_ symbol: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(active ? ChatTheme.mint : ChatTheme.inkSecondary)
                .frame(width: buttonSize, height: buttonSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
