import AppKit
import SwiftUI

struct KeysSwitchOption: Identifiable, Equatable {
    let slug: String
    let brand: String
    let name: String
    let colors: [String]
    let isNew: Bool
    let isCustom: Bool

    var id: String { slug }
    var displayName: String { isCustom ? name : "\(brand) \(name)" }
}

@MainActor
final class KeysBridge: ObservableObject {
    static let shared = KeysBridge()

    @Published var enabled = true
    @Published var activeSwitch = "japanese-black"
    @Published var volume = 0.75
    @Published var pitchVariation = 0.35
    @Published var spatialAudio = true
    @Published var mouseClicks = true
    @Published var scrollSounds = true
    @Published var scrollHaptics = true
    @Published var sleepOnVoice = true
    @Published var sleepOnMic = true
    @Published var sleepOnScreenShare = true
    @Published var sleepOnFocus = false
    @Published var sleepOnMedia = false
    @Published var sleeping = false
    @Published var sleepReason = ""
    @Published var inputMonitoring = true
    @Published var switches: [KeysSwitchOption] = []
    @Published var todayKeystrokes = 0
    @Published var todayClicks = 0
    @Published var todayScrolls = 0
    @Published var previewingSlug: String?

    private init() {}

    func refreshIfLoaded() {
        guard Plugins.shared.isLoaded("friday-keys") else { return }
        Task { await refresh() }
    }

    func refresh() async {
        guard let reply = await Plugins.shared.run("keys_status", [:]) else { return }
        apply(reply)
    }

    func configure(_ args: JSON) {
        Task {
            guard let reply = await Plugins.shared.run("keys_configure", args) else { return }
            apply(reply)
        }
    }

    func preview(_ slug: String) {
        previewingSlug = slug
        Task {
            _ = await Plugins.shared.run("keys_preview", ["switch": slug])
            try? await Task.sleep(for: .milliseconds(950))
            if previewingSlug == slug { previewingSlug = nil }
        }
    }

    func resetStats() {
        Task {
            _ = await Plugins.shared.run("keys_stats", ["reset": true])
            await refresh()
        }
    }

    private func apply(_ json: JSON) {
        if let settings = json["settings"] as? JSON {
            if let v = settings["enabled"] as? Bool { enabled = v }
            if let v = settings["switch"] as? String { activeSwitch = v }
            if let v = (settings["volume"] as? NSNumber)?.doubleValue { volume = v }
            if let v = (settings["pitch_variation"] as? NSNumber)?.doubleValue { pitchVariation = v }
            if let v = settings["spatial_audio"] as? Bool { spatialAudio = v }
            if let v = settings["mouse_clicks"] as? Bool { mouseClicks = v }
            if let v = settings["scroll_sounds"] as? Bool { scrollSounds = v }
            if let v = settings["scroll_haptics"] as? Bool { scrollHaptics = v }
            if let v = settings["sleep_on_voice"] as? Bool { sleepOnVoice = v }
            if let v = settings["sleep_on_mic"] as? Bool { sleepOnMic = v }
            if let v = settings["sleep_on_screen_share"] as? Bool { sleepOnScreenShare = v }
            if let v = settings["sleep_on_focus"] as? Bool { sleepOnFocus = v }
            if let v = settings["sleep_on_media"] as? Bool { sleepOnMedia = v }
        }
        if let sleep = json["sleep"] as? JSON {
            sleeping = (sleep["sleeping"] as? Bool) ?? false
            sleepReason = (sleep["reason"] as? String) ?? ""
        }
        if let perm = json["input_monitoring"] as? Bool {
            inputMonitoring = perm
        }
        if let list = json["switches"] as? [JSON] {
            switches = list.compactMap { row in
                guard let slug = row["slug"] as? String, let name = row["name"] as? String else { return nil }
                return KeysSwitchOption(
                    slug: slug,
                    brand: (row["brand"] as? String) ?? "",
                    name: name,
                    colors: (row["colors"] as? [String]) ?? ["#878078", "#44403c"],
                    isNew: (row["is_new"] as? Bool) ?? false,
                    isCustom: (row["custom"] as? Bool) ?? false
                )
            }
        }
        if let stats = json["stats"] as? JSON {
            todayKeystrokes = (stats["today_keystrokes"] as? NSNumber)?.intValue ?? todayKeystrokes
            todayClicks = (stats["today_clicks"] as? NSNumber)?.intValue ?? todayClicks
            todayScrolls = (stats["today_scrolls"] as? NSNumber)?.intValue ?? todayScrolls
        }
    }
}

struct KeysInstalledControls: View {
    @ObservedObject private var friday-keys = KeysBridge.shared

    var body: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
            statusHeader
            if !friday-keys.inputMonitoring {
                HStack(spacing: FridayStyle.Space.sm) {
                    Image(systemName: "hand.raised.fill")
                        .font(.caption)
                        .foregroundStyle(FridayStyle.statusWarn)
                    Text("Allow Input Monitoring so Friday Keys hears your keyboard everywhere.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Settings") {
                        friday-keys.configure(["open_input_monitoring_settings": true])
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(FridayStyle.Space.sm)
                .background(FridayStyle.subtleFill, in: RoundedRectangle(cornerRadius: FridayStyle.Radius.sm))
            }

            switchGrid

            HStack(spacing: FridayStyle.Space.md) {
                HStack(spacing: FridayStyle.Space.xs) {
                    Text("Volume").font(.caption).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
                    Slider(
                        value: Binding(get: { friday-keys.volume }, set: { friday-keys.volume = $0; friday-keys.configure(["volume": $0]) }),
                        in: 0...1
                    )
                    Text("\(Int((friday-keys.volume * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
                HStack(spacing: FridayStyle.Space.xs) {
                    Text("Pitch").font(.caption).foregroundStyle(.secondary).frame(width: 36, alignment: .leading)
                    Slider(
                        value: Binding(get: { friday-keys.pitchVariation }, set: { friday-keys.pitchVariation = $0; friday-keys.configure(["pitch_variation": $0]) }),
                        in: 0...1
                    )
                }
            }

            HStack(spacing: FridayStyle.Space.md) {
                toggleChip("Sound", value: friday-keys.enabled) { friday-keys.configure(["enabled": $0]) }
                toggleChip("Spatial", value: friday-keys.spatialAudio) { friday-keys.configure(["spatial_audio": $0]) }
                toggleChip("Mouse", value: friday-keys.mouseClicks) { friday-keys.configure(["mouse_clicks": $0]) }
                toggleChip("Scroll", value: friday-keys.scrollSounds) { friday-keys.configure(["scroll_sounds": $0]) }
                toggleChip("Haptics", value: friday-keys.scrollHaptics) { friday-keys.configure(["scroll_haptics": $0]) }
            }

            HStack(spacing: FridayStyle.Space.sm) {
                Text("Sleep on:").font(.caption).foregroundStyle(.secondary)
                toggleChip("Friday Voice", value: friday-keys.sleepOnVoice) { friday-keys.configure(["sleep_on_voice": $0]) }
                toggleChip("Mic", value: friday-keys.sleepOnMic) { friday-keys.configure(["sleep_on_mic": $0]) }
                toggleChip("Screen Share", value: friday-keys.sleepOnScreenShare) { friday-keys.configure(["sleep_on_screen_share": $0]) }
                toggleChip("Focus", value: friday-keys.sleepOnFocus) { friday-keys.configure(["sleep_on_focus": $0]) }
                toggleChip("Media", value: friday-keys.sleepOnMedia) { friday-keys.configure(["sleep_on_media": $0]) }
            }

            HStack {
                Text("Today: \(friday-keys.todayKeystrokes) keys · \(friday-keys.todayClicks) clicks · \(friday-keys.todayScrolls) scrolls")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Reset") { friday-keys.resetStats() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(FridayStyle.Space.md)
        .background(FridayStyle.subtleFill, in: RoundedRectangle(cornerRadius: FridayStyle.Radius.md))
        .task { await friday-keys.refresh() }
    }

    private var statusHeader: some View {
        HStack(spacing: FridayStyle.Space.sm) {
            let dotColor = !friday-keys.enabled ? FridayStyle.statusMuted : friday-keys.sleeping ? FridayStyle.statusWarn : FridayStyle.statusOK
            StatusDot(color: dotColor, size: 7)
            Text(
                !friday-keys.enabled ? "Muted"
                    : friday-keys.sleeping ? "Sleeping · \(friday-keys.sleepReason)"
                    : "Active"
            )
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            Spacer()
            Button {
                friday-keys.preview(friday-keys.activeSwitch)
            } label: {
                Label("Preview", systemImage: "play.fill")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
    }

    private var switchGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: FridayStyle.Space.xs)], spacing: FridayStyle.Space.xs) {
            ForEach(friday-keys.switches) { option in
                let selected = option.slug == friday-keys.activeSwitch
                HStack(spacing: FridayStyle.Space.xs) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(LinearGradient(colors: option.colors.map(Self.hexColor), startPoint: .top, endPoint: .bottom))
                        .frame(width: 14, height: 14)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(option.name).font(.caption.weight(selected ? .semibold : .regular)).lineLimit(1)
                        if !option.brand.isEmpty {
                            Text(option.brand).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 2)
                    Button {
                        friday-keys.preview(option.slug)
                    } label: {
                        Image(systemName: friday-keys.previewingSlug == option.slug ? "speaker.wave.2.fill" : "play.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(selected ? FridayStyle.accent : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Preview \(option.displayName)")
                }
                .padding(.horizontal, FridayStyle.Space.sm)
                .padding(.vertical, 6)
                .background(selected ? FridayStyle.accentSoft : FridayStyle.cardFill, in: RoundedRectangle(cornerRadius: FridayStyle.Radius.sm))
                .overlay(RoundedRectangle(cornerRadius: FridayStyle.Radius.sm).strokeBorder(selected ? FridayStyle.accent : FridayStyle.border, lineWidth: 1))
                .contentShape(Rectangle())
                .onTapGesture {
                    friday-keys.activeSwitch = option.slug
                    friday-keys.configure(["switch": option.slug])
                    friday-keys.preview(option.slug)
                }
            }
        }
    }

    private func toggleChip(_ title: String, value: Bool, onChange: @escaping (Bool) -> Void) -> some View {
        Button {
            onChange(!value)
        } label: {
            Text(title)
                .font(.caption2.weight(value ? .semibold : .regular))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(value ? FridayStyle.accentSoft : FridayStyle.cardFill, in: Capsule())
                .overlay(Capsule().strokeBorder(value ? FridayStyle.accent.opacity(0.6) : FridayStyle.border, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }

    private static func hexColor(_ hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}
