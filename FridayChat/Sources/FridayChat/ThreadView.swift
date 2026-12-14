import SwiftUI

public struct ThreadView: View {
    @ObservedObject var engine: ChatEngine
    let defaultThoughtExpanded: Bool
    let defaultSourcesOpen: Bool
    let streamingPreview: Bool
    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @State private var scroll = ScrollState()
    @State private var editingMessage: ChatMessage?

    public init(
        engine: ChatEngine,
        defaultThoughtExpanded: Bool = false,
        defaultSourcesOpen: Bool = false,
        streamingPreview: Bool = false
    ) {
        self.engine = engine
        self.defaultThoughtExpanded = defaultThoughtExpanded
        self.defaultSourcesOpen = defaultSourcesOpen
        self.streamingPreview = streamingPreview
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    let lastMessageID = engine.chat.messages.last?.id
                    LazyVStack(alignment: .leading, spacing: 22) {
                        ForEach(engine.chat.messages) { message in
                            if message.role == .user {
                                UserMessageRow(message: message) {
                                    editingMessage = message
                                }
                            } else {
                                let isLive = message.id == engine.replyID
                                let isPreviewLast = streamingPreview && message.id == lastMessageID
                                ReplyView(
                                    message: message,
                                    working: isLive ? engine.action : nil,
                                    streaming: (isLive && engine.replying) || isPreviewLast,
                                    engine: engine,
                                    defaultThoughtExpanded: defaultThoughtExpanded,
                                    defaultSourcesOpen: defaultSourcesOpen && !message.sources.isEmpty
                                )
                            }
                        }
                        if let failure = engine.failure {
                            HStack(alignment: .center, spacing: 10) {
                                FridayEyeBadge(
                                    inputs: FaceInputs(phase: .error, startAwake: true),
                                    width: 32,
                                    height: 20,
                                    animated: false
                                )
                                Text(failure)
                                    .font(.callout)
                                    .foregroundStyle(ChatTheme.danger)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(ChatTheme.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous).strokeBorder(ChatTheme.danger.opacity(0.35), lineWidth: 1))
                        }
                    }
                    if let pending = engine.pendingQuestion {
                        QuestionCardView(
                            questions: pending.questions,
                            summary: pending.title.isEmpty ? nil : pending.title,
                            onSubmit: { _, answers, text in
                                engine.submitQuestionAnswer(answers, text: text)
                            },
                            onCancel: {
                                engine.cancelQuestion()
                            }
                        )
                        .padding(.top, 14)
                    }
                    Color.clear.frame(height: 1).id("end").modifier(BottomTracker(scroll: scroll))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom)
            .overlay(alignment: .bottom) {
                JumpButton(scroll: scroll) { withAnimation(.snappy) { proxy.scrollTo("end", anchor: .bottom) } }
            }
            .onChange(of: engine.chat.id) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: engine.pendingQuestion?.id) {
                if engine.pendingQuestion != nil {
                    withAnimation(.snappy) { proxy.scrollTo("end", anchor: .bottom) }
                }
            }
            .onChange(of: engine.chat.messages.last?.text.count) {
                if engine.replying { ChatHaptics.streamTick() }
            }
        }
        .sheet(item: $editingMessage) { message in
            EditMessageSheet(initialText: message.text) { updated in
                engine.edit(message.id, to: updated)
            }
        }
    }
}

private final class ScrollState: ObservableObject {
    @Published var atBottom = true
}

private struct JumpButton: View {
    @ObservedObject var scroll: ScrollState
    let action: () -> Void

    var body: some View {
        if !scroll.atBottom {
            Button(action: action) {
                Image(systemName: "arrow.down")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(ChatTheme.mint)
                    .padding(11)
                    .fridayGlass(in: Circle(), interactive: true, prominent: true, borderColor: ChatTheme.hairlineStrong)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 10)
            .transition(.opacity)
            .accessibilityLabel("Jump to latest")
        }
    }
}

private struct BottomTracker: ViewModifier {
    let scroll: ScrollState

    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content.onScrollVisibilityChange(threshold: 0.01) { visible in
                if scroll.atBottom != visible { scroll.atBottom = visible }
            }
        } else {
            content
        }
    }
}

public struct UserMessageRow: View {
    let message: ChatMessage
    let onEdit: (() -> Void)?

    public init(message: ChatMessage, onEdit: (() -> Void)? = nil) {
        self.message = message
        self.onEdit = onEdit
    }

    public var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !message.images.isEmpty {
                ForEach(Array(message.images.enumerated()), id: \.offset) { _, image in
                    if let picture = decodeChatImage(image) {
                        picture.resizable().scaledToFit()
                            .frame(maxWidth: 220, maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 0.85))
                    }
                }
            }
            if !message.files.isEmpty {
                ForEach(message.files) { file in
                    HStack(spacing: 8) {
                        Image(systemName: file.mime == "application/pdf" ? "doc.richtext" : "doc.text")
                            .foregroundStyle(ChatTheme.mint)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.name).font(.caption.weight(.medium)).foregroundStyle(ChatTheme.inkPrimary).lineLimit(1)
                            Text(formatFileSize(file.size)).font(.caption2).foregroundStyle(ChatTheme.inkSecondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .fridayGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            if !message.text.isEmpty {
                Text(message.text)
                    .foregroundStyle(ChatTheme.inkPrimary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 10)
                    .background(ChatTheme.userBubble, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.bubble, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.bubble, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 0.85))
                    .contextMenu {
                        Button("Copy", systemImage: "doc.on.doc") { copyToClipboard(message.text) }
                        if let onEdit { Button("Edit", systemImage: "pencil", action: onEdit) }
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 48)
    }
}

public struct EditMessageSheet: View {
    @State private var text: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    public init(initialText: String, onSave: @escaping (String) -> Void) {
        _text = State(initialValue: initialText)
        self.onSave = onSave
    }

    private var canSave: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $text)
                    .font(.body)
                    .foregroundStyle(ChatTheme.inkPrimary)
                    .tint(ChatTheme.mint)
                    .padding(10)
                    .scrollContentBackground(.hidden)
                    .fridayGlass(in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous))
                    .frame(height: 180)
                Text("Sending edits this message and generates a new response from here.")
                    .font(.footnote)
                    .foregroundStyle(ChatTheme.inkSecondary)
                Spacer()
            }
            .padding(16)
            .background(ChatTheme.background.ignoresSafeArea())
            .navigationTitle("Edit Message")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .presentationDetents([.medium, .large])
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        onSave(text.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                    .foregroundStyle(canSave ? ChatTheme.mint : ChatTheme.inkMuted)
                    .disabled(!canSave)
                }
            }
        }
        .tint(ChatTheme.mint)
    }
}
