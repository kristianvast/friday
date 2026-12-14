import FridayUI
import SwiftUI

struct VoicePage: View {
    @State private var selectedVoice = Config.voice
    @State private var wakeWord = Config.wakeWord
    @State private var meetingNotes = Config.meetingNotes
    @State private var wakePhrase = Config.wakePhrase
    @State private var speechEngine = Config.speechEngine
    @State private var cursorSpeed = Config.cursorSpeed
    @FocusState private var phraseFocused: Bool
    @State private var phraseSaved = false
    @State private var tapRules = Config.writerTapRules
    @State private var editRules = Config.writerEditRules
    @State private var rulesSaved = false

    private var phraseChanged: Bool {
        wakePhrase.trimmingCharacters(in: .whitespacesAndNewlines) != Config.wakePhrase
    }

    private let descriptions: [String: String] = [
        "Aoede": "Warm and natural",
        "Kore": "Clear and steady",
        "Leda": "Light and conversational",
        "Puck": "Bright and lively",
        "Charon": "Deep and calm",
        "Fenrir": "Crisp and direct",
    ]

    var body: some View {
        DashboardScroll {
            DashboardSection("Voice") {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: FridayStyle.Space.sm), GridItem(.flexible(), spacing: FridayStyle.Space.sm)],
                    spacing: FridayStyle.Space.sm
                ) {
                    ForEach(Config.voices, id: \.self) { voice in
                        let selected = selectedVoice == voice
                        Button {
                            selectedVoice = voice
                            Config.voice = voice
                        } label: {
                            HStack(spacing: FridayStyle.Space.md) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? FridayStyle.accent : .secondary)
                                    .font(.system(size: 16))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(voice)
                                        .font(.body.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                    if let detail = descriptions[voice] {
                                        Text(detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(FridayStyle.Space.md)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DashboardTileBackground(selected: selected))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            DashboardSection("Speech Recognition") {
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("On-device engine")
                            .font(.body.weight(.medium))
                        Text("Hears the wake word and your dictation in the edit bar. Parakeet downloads about 480 MB once and stays loaded; Apple’s needs macOS 26.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Engine", selection: Binding(
                        get: { speechEngine },
                        set: { engine in
                            speechEngine = engine
                            Config.speechEngine = engine
                        }
                    )) {
                        ForEach(Config.SpeechEngine.allCases) { engine in
                            Text(engine.label).tag(engine)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
            }

            DashboardSection("Pointer") {
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pointer speed")
                            .font(.body.weight(.medium))
                        Text("How fast Friday moves the pointer when she works on your screen. Slow is easier to follow; move the mouse yourself to pause her, press Esc twice to stop her.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Pointer speed", selection: Binding(
                        get: { cursorSpeed },
                        set: { speed in
                            cursorSpeed = speed
                            Config.cursorSpeed = speed
                            CursorHalo.speed = speed.rate
                        }
                    )) {
                        ForEach(Config.CursorSpeed.allCases) { speed in
                            Text(speed.label).tag(speed)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
            }

            DashboardSection("Wake Word") {
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Listen for a wake word")
                            .font(.body.weight(.medium))
                        Text("While idle, Friday listens on this Mac for the phrase below and opens a conversation. No audio leaves the Mac until she wakes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { wakeWord },
                        set: { enabled in
                            wakeWord = enabled
                            Config.wakeWord = enabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                DashboardDivider()
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Wake phrase")
                            .font(.body.weight(.medium))
                        Text("Two or more words wake her less by accident.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if phraseSaved {
                            Label("Saved. Friday now listens for “\(Config.wakePhrase)”.", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(FridayStyle.statusOK)
                        }
                    }
                    Spacer()
                    TextField("Wake phrase", text: $wakePhrase, prompt: Text(Config.defaultWakePhrase))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .focused($phraseFocused)
                        .onSubmit(saveWakePhrase)
                        .onChange(of: phraseFocused) { _, focused in if !focused { saveWakePhrase() } }
                        .onChange(of: wakePhrase) { _, _ in if phraseChanged { phraseSaved = false } }
                        .disabled(!wakeWord)
                    Button("Save", action: saveWakePhrase)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(!wakeWord || !phraseChanged)
                }
            }

            DashboardSection("Meeting Notes") {
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Offer notes during calls")
                            .font(.body.weight(.medium))
                        Text("When a call app or browser starts using the microphone, Friday asks to take notes. She transcribes you and the call on this Mac, keeps the audio, and saves a summary to memory when the call ends.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { meetingNotes },
                        set: { enabled in
                            meetingNotes = enabled
                            Config.meetingNotes = enabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }

            DashboardSection("Talk Shortcuts") {
                shortcutRow(
                    keys: "Tap right ⌥",
                    title: "Talk",
                    detail: "Tap to talk openly, tap again to end. Or hold the key while you speak and release to hear Friday’s reply."
                )
                DashboardDivider()
                shortcutRow(
                    keys: "Double tap right ⌥",
                    title: "Write",
                    detail: "In a text field, opens the edit bar. Say what to change, or tap once more and Friday drafts, fixes or rewrites from context."
                )
                DashboardDivider()
                shortcutRow(
                    keys: "Right ⌥ + Esc",
                    title: "Stop everything",
                    detail: "Ends the active voice conversation and stops whatever she is doing immediately."
                )
            }

            DashboardSection("Writer Prompts") {
                VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                    rulesEditor("From context", detail: "How Friday replies, fixes, finishes your sentence and answers /f lines.", text: $tapRules)
                    rulesEditor("Edit bar", detail: "How Friday applies what you type or say in the edit bar, and highlighted text.", text: $editRules)
                    HStack(spacing: FridayStyle.Space.sm) {
                        Text("The reply format and safety rules stay built in.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if rulesSaved {
                            Label("Saved", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(FridayStyle.statusOK)
                        }
                        Spacer()
                        Button("Reset to Default") {
                            tapRules = Config.defaultWriterTapRules
                            editRules = Config.defaultWriterEditRules
                            saveRules()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(tapRules == Config.defaultWriterTapRules && editRules == Config.defaultWriterEditRules)
                        Button("Save", action: saveRules)
                            .buttonStyle(.borderedProminent)
                            .disabled(tapRules == Config.writerTapRules && editRules == Config.writerEditRules)
                    }
                }
                .onChange(of: tapRules) { _, _ in rulesSaved = false }
                .onChange(of: editRules) { _, _ in rulesSaved = false }
            }
        }
        .onAppear {
            selectedVoice = Config.voice
            wakeWord = Config.wakeWord
            wakePhrase = Config.wakePhrase
            speechEngine = Config.speechEngine
        }
        .onReceive(NotificationCenter.default.publisher(for: Config.wakeChanged)) { _ in
            wakeWord = Config.wakeWord
            speechEngine = Config.speechEngine
            if !phraseFocused { wakePhrase = Config.wakePhrase }
        }
    }

    private func saveWakePhrase() {
        guard phraseChanged else { return }
        Config.wakePhrase = wakePhrase
        wakePhrase = Config.wakePhrase
        phraseSaved = true
    }

    private func saveRules() {
        Config.writerTapRules = tapRules
        Config.writerEditRules = editRules
        tapRules = Config.writerTapRules
        editRules = Config.writerEditRules
        rulesSaved = true
    }

    private func rulesEditor(_ title: String, detail: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.body.weight(.medium))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
            DashboardTextEditor(text: text, height: 140...220)
                .padding(.top, FridayStyle.Space.xs)
        }
    }

    private func shortcutRow(keys: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: FridayStyle.Space.md) {
            KeyCap(label: keys)
                .frame(width: 118, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct DashboardTextEditor: View {
    @Binding var text: String
    var height: ClosedRange<CGFloat> = 120...150
    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var surface: Color {
        let active = GlassSettings.isGlassActive(
            GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency),
            reduceTransparency: reduceTransparency
        )
        guard active else { return FridayStyle.editorFill }
        return colorScheme == .dark ? Color.black.opacity(0.28) : Color.white.opacity(0.56)
    }

    var body: some View {
        TextEditor(text: $text)
            .font(.system(.callout, design: .monospaced))
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .frame(minHeight: height.lowerBound, maxHeight: height.upperBound)
            .padding(FridayStyle.Space.xs)
            .background(
                RoundedRectangle(cornerRadius: FridayStyle.Radius.sm, style: .continuous)
                    .fill(surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: FridayStyle.Radius.sm, style: .continuous)
                    .strokeBorder(FridayStyle.border, lineWidth: 1)
            )
    }
}
