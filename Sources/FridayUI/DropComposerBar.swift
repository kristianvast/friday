import AppKit
import FridayChat
import SwiftUI

struct DropBubbleItem: Identifiable, Equatable {
    let id: String
    let message: ChatMessage
    let isNudge: Bool
    var fromUser: Bool { message.role == .user }
    var text: String { message.text }
}

struct DropComposerBar: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: IslandModel
    let faceInputs: FaceInputs
    let reduceMotion: Bool
    let onSend: (String, [Data], [ChatFile]) -> Void
    let onClose: () -> Void
    let onOpenChatWindow: () -> Void
    let onNewChat: () -> Void
    let onPromptStepBack: () -> Void
    let onPromptStepNext: () -> Void
    let onPromptSubmit: () -> Void

    @FocusState private var inputFocused: Bool
    @State private var hoveredTool: String?

    private var activePrompt: IslandPromptItem? {
        guard model.composeShowsPrompt else { return nil }
        return model.activePrompt(in: state)
    }

    private var hasQuestions: Bool {
        guard let prompt = activePrompt else { return false }
        return prompt.isQuestion && !prompt.questions.isEmpty
    }

    private var isNoteStep: Bool {
        guard let prompt = activePrompt, hasQuestions else { return false }
        return model.promptStepIndex >= prompt.questions.count
    }

    private var isFinalStep: Bool {
        !hasQuestions || isNoteStep
    }

    private var activeQuestion: PromptQuestion? {
        guard let prompt = activePrompt, hasQuestions,
              model.promptStepIndex >= 0, model.promptStepIndex < prompt.questions.count else { return nil }
        return prompt.questions[model.promptStepIndex]
    }

    private var activeQuestionAnswered: Bool {
        guard let q = activeQuestion else { return false }
        return model.isQuestionAnswered(q.id)
    }

    private var promptAccent: Color {
        guard let prompt = activePrompt else { return IslandTheme.Colors.accentSystem }
        return PromptVisualTokens.accent(for: prompt, isDark: true)
    }

    private var inputBinding: Binding<String> {
        if isNoteStep {
            return $model.promptNoteDraft
        }
        if let question = activeQuestion {
            return Binding(
                get: { model.promptAnswers[question.id]?.text ?? "" },
                set: { newValue in
                    var current = model.promptAnswers[question.id] ?? PromptAnswer()
                    current.text = newValue
                    model.promptAnswers[question.id] = current
                }
            )
        }
        return $model.composeDraft
    }

    private var currentText: String {
        inputBinding.wrappedValue
    }

    private var placeholderText: String {
        if let prompt = activePrompt {
            if model.promptReplyMode == .askFriday && prompt.allowsAskFridayToggle {
                return "Ask Friday about this…"
            }
            if isNoteStep {
                return "Add an optional note…"
            }
            if hasQuestions {
                return "Or type a custom answer…"
            }
            return "Reply to \(prompt.agent)…"
        }
        if state.projectPickerOpen { return "Search…" }
        return state.chatReplying ? "Friday is replying…" : "Ask \(state.dropChatKind?.title ?? "Friday")"
    }

    private var hasComposeAttachments: Bool {
        activePrompt == nil && (!model.composeImages.isEmpty || !model.composeFiles.isEmpty)
    }

    private var canSendChat: Bool {
        !model.composeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasComposeAttachments
    }

    private var canSubmitPrompt: Bool {
        guard let prompt = activePrompt else { return false }
        return model.canSubmitPrompt(prompt)
    }

    private var showsChatActionButtons: Bool {
        activePrompt == nil && (state.projectPickerOpen || !canSendChat) && !state.chatReplying
    }

    var body: some View {
        VStack(spacing: 4) {
            if hasComposeAttachments {
                attachmentStrip
                    .padding(.leading, 34)
                    .padding(.top, 2)
            }

            HStack(alignment: .bottom, spacing: 6) {
                Group {
                    if let prompt = activePrompt, prompt.isAgentPrompt {
                        AgentFaceView(
                            look: AgentEyeLook.derive(from: prompt.agentKey),
                            inputs: faceInputs,
                            isLight: false,
                            reduceMotion: reduceMotion,
                            showAccessories: false,
                            gaze: IslandPointerGaze.vector
                        )
                    } else {
                        FridayFace(inputs: faceInputs, isLight: false, reduceMotion: reduceMotion, gaze: IslandPointerGaze.vector)
                    }
                }
                .frame(width: 28, height: 28)
                .padding(.bottom, 4)

                ZStack(alignment: .leading) {
                    if currentText.isEmpty {
                        Text(placeholderText)
                            .font(IslandTheme.Typography.composerInput)
                            .foregroundStyle(IslandTheme.Colors.composerPlaceholder)
                            .lineLimit(1)
                            .padding(.vertical, 7)
                            .allowsHitTesting(false)
                    }

                    TextField("", text: inputBinding, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(IslandTheme.Typography.composerInput)
                        .lineSpacing(5)
                        .lineLimit(1...5)
                        .foregroundStyle(Color.white)
                        .tint(activePrompt == nil ? IslandTheme.Colors.accentSystem : promptAccent)
                        .focused($inputFocused)
                        .padding(.vertical, 7)
                        .onKeyPress(.return) {
                            guard !NSEvent.modifierFlags.contains(.shift) else { return .ignored }
                            handleReturnKey()
                            return .handled
                        }
                        .onKeyPress(.escape) {
                            if state.projectPickerOpen {
                                closeProjectPicker()
                            } else {
                                onClose()
                            }
                            return .handled
                        }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if showsChatActionButtons {
                    HStack(spacing: 4) {
                        if state.projectPickerOpen {
                            projectButton
                        } else {
                            if !state.chat.isEmpty {
                                composerIconButton(kind: .newChat, label: "New chat", action: onNewChat)
                            }
                            projectButton
                            chatKindToggle
                            if state.dropChatKind != nil {
                                composerIconButton(kind: .screenshot, label: "Attach a screenshot", action: attachScreenshot)
                            }
                            composerIconButton(
                                kind: .expand,
                                label: "Open Friday Agents Chat",
                                action: onOpenChatWindow
                            )
                        }
                    }
                    .padding(.bottom, 4)
                }

                trailingActionControls
                    .padding(.bottom, 4)
            }

            if let prompt = activePrompt, prompt.allowsAskFridayToggle {
                promptModeStrip(for: prompt)
                    .padding(.leading, 34)
                    .padding(.bottom, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .onAppear {
            state.dropChatKind = nil
            state.projectPickerOpen = false
            state.clearPendingProjectMessage()
            state.refreshProjects()
            if model.shouldFocusComposeInput {
                DispatchQueue.main.async {
                    inputFocused = true
                }
            }
        }
        .onChange(of: model.composeFocusTick) { _, _ in
            if model.shouldFocusComposeInput {
                inputFocused = true
            }
        }
    }

    @ViewBuilder
    private var trailingActionControls: some View {
        if let prompt = activePrompt {
            HStack(spacing: 4) {
                if hasQuestions && model.promptStepIndex > 0 {
                    Button(action: onPromptStepBack) {
                        Circle()
                            .fill(IslandTheme.Colors.surfaceButton)
                            .frame(width: IslandTheme.Size.composerButton, height: IslandTheme.Size.composerButton)
                            .overlay(
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.92))
                            )
                    }
                    .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
                    .help("Back")
                }

                if !isFinalStep {
                    Button(action: onPromptStepNext) {
                        HStack(spacing: 4) {
                            Text(model.promptStepIndex == prompt.questions.count - 1 ? "Review" : "Next")
                                .font(IslandTheme.Typography.actionButton)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .foregroundStyle(activeQuestionAnswered ? Color.black : Color.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .frame(height: IslandTheme.Size.composerButton)
                        .background(
                            Capsule(style: .continuous)
                                .fill(activeQuestionAnswered ? promptAccent : IslandTheme.Colors.surfaceButton)
                        )
                    }
                    .buttonStyle(PressScaleButtonStyle(pressedScale: 0.94))
                    .help("Next")
                } else if model.promptReplyMode == .askFriday && prompt.allowsAskFridayToggle {
                    Button(action: onPromptSubmit) {
                        HStack(spacing: 4) {
                            Text("Ask Friday")
                                .font(IslandTheme.Typography.actionButton)
                            DropIcon(kind: .sendArrow, size: 11, lineWidth: 2.0)
                        }
                        .foregroundStyle(IslandTheme.Colors.composerSendReadyInk)
                        .padding(.horizontal, 10)
                        .frame(height: IslandTheme.Size.composerButton)
                        .background(
                            Capsule(style: .continuous)
                                .fill(IslandTheme.Colors.accentSystem)
                        )
                    }
                    .buttonStyle(PressScaleButtonStyle(pressedScale: 0.94))
                    .help("Ask Friday")
                } else if isNoteStep {
                    Button(action: onPromptSubmit) {
                        HStack(spacing: 4) {
                            Text("Send")
                                .font(IslandTheme.Typography.actionButton)
                            DropIcon(kind: .sendArrow, size: 11, lineWidth: 2.0)
                        }
                        .foregroundStyle(canSubmitPrompt ? IslandTheme.Colors.composerSendReadyInk : IslandTheme.Colors.composerActionIcon)
                        .padding(.horizontal, 10)
                        .frame(height: IslandTheme.Size.composerButton)
                        .background(
                            Capsule(style: .continuous)
                                .fill(canSubmitPrompt ? promptAccent : IslandTheme.Colors.composerSendIdleFill)
                        )
                    }
                    .buttonStyle(PressScaleButtonStyle(pressedScale: 0.94))
                    .disabled(!canSubmitPrompt)
                    .help("Send")
                } else {
                    sendCircleButton(enabled: canSubmitPrompt, action: onPromptSubmit)
                }
            }
        } else {
            sendCircleButton(enabled: canSendChat, action: submitChatDraft)
        }
    }

    private func sendCircleButton(enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(enabled ? IslandTheme.Colors.accentSystem : IslandTheme.Colors.composerSendIdleFill)
                .frame(width: IslandTheme.Size.composerButton, height: IslandTheme.Size.composerButton)
                .overlay(
                    DropIcon(kind: .sendArrow, size: 14, lineWidth: 2.0)
                        .foregroundStyle(enabled ? IslandTheme.Colors.composerSendReadyInk : IslandTheme.Colors.composerActionIcon)
                )
        }
        .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
        .disabled(!enabled)
        .help("Send")
    }

    private func promptModeStrip(for prompt: IslandPromptItem) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                modePill(title: "Direct", mode: .direct)
                modePill(title: "Ask Friday", mode: .askFriday)
            }
            .padding(2)
            .background(
                Capsule(style: .continuous)
                    .fill(IslandTheme.Colors.surfaceRow)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(IslandTheme.Colors.rimSubtle, lineWidth: 0.75)
                    )
            )

            Spacer(minLength: 4)

            Text(model.promptReplyMode == .direct ? "Direct to \(prompt.agent)" : "Opens Friday chat")
                .font(IslandTheme.Typography.rowDetail)
                .foregroundStyle(IslandTheme.Colors.textMuted)
                .lineLimit(1)
        }
    }

    private func modePill(title: String, mode: PromptReplyMode) -> some View {
        let selected = model.promptReplyMode == mode
        return Button {
            guard model.promptReplyMode != mode else { return }
            IslandHaptics.play(.optionSelected)
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                model.promptReplyMode = mode
            }
        } label: {
            Text(title)
                .font(IslandTheme.Typography.actionButton)
                .foregroundStyle(selected ? IslandTheme.Colors.textPrimary : IslandTheme.Colors.textMuted)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(selected ? IslandTheme.Colors.surfaceButton : .clear)
                )
        }
        .buttonStyle(.plain)
    }

    private var projectButton: some View {
        let hovered = hoveredTool == "project"
        let open = state.projectPickerOpen
        let fill: Color = if open {
            IslandTheme.Colors.surfaceButton
        } else if hovered {
            IslandTheme.Colors.composerActionHoverFill
        } else {
            .clear
        }
        return Button {
            IslandHaptics.play(.optionSelected)
            if open {
                closeProjectPicker()
            } else {
                model.composeDraft = ""
                state.refreshProjects()
                withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                    state.projectPickerOpen = true
                }
            }
            inputFocused = true
        } label: {
            Circle()
                .fill(fill)
                .frame(width: IslandTheme.Size.composerButton, height: IslandTheme.Size.composerButton)
                .overlay(
                    DropProjectIcon(project: state.dropProject, size: 14)
                        .foregroundStyle(open || hovered ? Color.white : IslandTheme.Colors.composerActionIcon)
                )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.14)) {
                if inside {
                    hoveredTool = "project"
                } else if hoveredTool == "project" {
                    hoveredTool = nil
                }
            }
        }
        .help(state.dropProject.map { "Project: \($0.title)" } ?? "Pick a project")
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(model.composeImages.enumerated()), id: \.offset) { index, data in
                    ZStack(alignment: .topTrailing) {
                        if let nsImage = NSImage(data: data) {
                            Image(nsImage: nsImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 40, height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(IslandTheme.Colors.rimSubtle, lineWidth: 0.75)
                                )
                        }
                        Button {
                            guard model.composeImages.indices.contains(index) else { return }
                            model.composeImages.remove(at: index)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.black.opacity(0.85))
                        }
                        .buttonStyle(.plain)
                        .offset(x: 3, y: -3)
                        .help("Remove image")
                    }
                    .padding(.top, 3)
                    .padding(.trailing, 3)
                }

                ForEach(model.composeFiles) { file in
                    HStack(spacing: 5) {
                        Image(systemName: file.mime == "application/pdf" ? "doc.richtext" : "doc.text")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(IslandTheme.Colors.accentSystem)
                        VStack(alignment: .leading, spacing: 0.5) {
                            Text(file.name)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(IslandTheme.Colors.textPrimary)
                                .lineLimit(1)
                            Text(DropClipboard.formattedFileSize(file.size))
                                .font(.system(size: 9.5))
                                .foregroundStyle(IslandTheme.Colors.textMuted)
                        }
                        .frame(maxWidth: 120, alignment: .leading)
                        Button {
                            model.composeFiles.removeAll { $0.id == file.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(IslandTheme.Colors.textMuted)
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(file.name)")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(IslandTheme.Colors.surfaceRow)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(IslandTheme.Colors.rimSubtle, lineWidth: 0.75)
                            )
                    )
                }
            }
        }
    }

    private func closeProjectPicker() {
        model.composeDraft = ""
        state.clearPendingProjectMessage()
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
            state.projectPickerOpen = false
        }
    }

    private func pickFirstProject() {
        let query = model.composeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = state.projectMatches(query).first {
            model.composeDraft = ""
            state.pickProject(first.path)
        } else if !query.isEmpty {
            model.composeDraft = ""
            state.createProject(query)
        }
    }

    private var chatKindToggle: some View {
        HStack(spacing: 1) {
            ForEach(DropChatKind.allCases, id: \.self) { kind in
                let selected = state.dropChatKind == kind
                Button {
                    IslandHaptics.play(.optionSelected)
                    withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                        state.dropChatKind = selected ? nil : kind
                    }
                } label: {
                    Text(kind.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(selected ? IslandTheme.Colors.textPrimary : IslandTheme.Colors.textMuted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(selected ? IslandTheme.Colors.surfaceButton : .clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .frame(height: IslandTheme.Size.composerButton)
        .background(
            Capsule(style: .continuous)
                .fill(IslandTheme.Colors.surfaceRow)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(IslandTheme.Colors.rimSubtle, lineWidth: 0.75)
                )
        )
        .fixedSize()
    }

    private func composerIconButton(kind: DropIconKind, label: String, action: @escaping () -> Void) -> some View {
        let hovered = hoveredTool == label
        return Button(action: action) {
            Circle()
                .fill(hovered ? IslandTheme.Colors.composerActionHoverFill : .clear)
                .frame(width: IslandTheme.Size.composerButton, height: IslandTheme.Size.composerButton)
                .overlay(
                    DropIcon(kind: kind, size: 13, lineWidth: 1.65)
                        .foregroundStyle(hovered ? Color.white : IslandTheme.Colors.composerActionIcon)
                )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.14)) {
                if inside {
                    hoveredTool = label
                } else if hoveredTool == label {
                    hoveredTool = nil
                }
            }
        }
        .help(label)
    }

    private func attachScreenshot() {
        guard model.composeImages.count + model.composeFiles.count < DropClipboard.maxAttachments else { return }
        Task { @MainActor in
            guard let shot = await state.captureScreenshot() else { return }
            model.composeImages.append(shot)
            inputFocused = true
        }
    }

    private func handleReturnKey() {
        if activePrompt != nil {
            if !isFinalStep {
                onPromptStepNext()
            } else if canSubmitPrompt {
                onPromptSubmit()
            }
            return
        }
        submitChatDraft()
    }

    private func submitChatDraft() {
        if state.projectPickerOpen {
            pickFirstProject()
            return
        }
        let trimmed = model.composeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let images = model.composeImages
        let files = model.composeFiles
        guard !trimmed.isEmpty || !images.isEmpty || !files.isEmpty else { return }
        model.composeDraft = ""
        model.composeImages = []
        model.composeFiles = []
        onSend(trimmed, images, files)
    }
}
