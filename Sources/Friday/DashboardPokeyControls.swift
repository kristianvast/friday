import AppKit
import SwiftUI

struct PokeyStyleOption: Identifiable, Equatable {
    let id: String
    let label: String
    let symbol: String

    static let all: [PokeyStyleOption] = [
        PokeyStyleOption(id: "hand", label: "Tiny Hand", symbol: "hand.point.up.left.fill"),
        PokeyStyleOption(id: "paw", label: "Cat Paw", symbol: "pawprint.fill"),
        PokeyStyleOption(id: "middle", label: "Middle Child", symbol: "hand.raised.fingers.spread.fill"),
        PokeyStyleOption(id: "arrow", label: "Arrow", symbol: "cursorarrow"),
        PokeyStyleOption(id: "friday", label: "Friday", symbol: "eyes"),
    ]
}

@MainActor
final class PokeyBridge: ObservableObject {
    static let shared = PokeyBridge()

    @Published var enabled = false
    @Published var presentationMode = false
    @Published var style = "hand"
    @Published var colorHex = "#F7C6A3"
    @Published var size = 1.0
    @Published var mood = 0.45
    @Published var flashes = true
    @Published var sound = "knock"
    @Published var volume = 0.75
    @Published var muted = false
    @Published var toggleHotkey = "ctrl+option+p"
    @Published var presentationHotkey = "ctrl+option+t"

    static let colors: [(name: String, hex: String)] = [
        ("Peach", "#F7C6A3"), ("Warm", "#E8B088"), ("Tan", "#C98D63"), ("Brown", "#8E5A3C"),
        ("Espresso", "#593524"), ("Mint", "#34D399"), ("Pink", "#F9A8D4"), ("White", "#F8FAFC"),
        ("Black", "#1E293B"), ("Gold", "#FACC15"),
    ]
    static let sounds: [(id: String, label: String)] = [
        ("knock", "Knock"), ("tap", "Tap"), ("pop", "Pop"), ("slap", "Slap"), ("boop", "Boop"), ("none", "Off"),
    ]

    private init() {}

    func refreshIfLoaded() {
        guard Plugins.shared.isLoaded("pokey") else { return }
        Task { await refresh() }
    }

    func refresh() async {
        guard let reply = await Plugins.shared.sendEvent("pokey", name: "pokey_status") else { return }
        apply(reply)
    }

    func toggle(enabled: Bool? = nil, presentationMode: Bool? = nil) {
        var payload: JSON = [:]
        if let enabled { payload["enabled"] = enabled }
        if let presentationMode { payload["presentation_mode"] = presentationMode }
        Task {
            guard let reply = await Plugins.shared.sendEvent("pokey", name: "pokey_toggle", payload: payload) else { return }
            apply(reply)
        }
    }

    func configure(_ payload: JSON) {
        Task {
            guard let reply = await Plugins.shared.sendEvent("pokey", name: "pokey_configure", payload: payload) else { return }
            apply(reply)
        }
    }

    func testPoke(count: Int = 2) {
        Task {
            _ = await Plugins.shared.sendEvent("pokey", name: "pokey_poke", payload: ["count": count])
            await refresh()
        }
    }

    private func apply(_ json: JSON) {
        if let v = json["enabled"] as? Bool { enabled = v }
        if let v = json["presentation_mode"] as? Bool { presentationMode = v }
        if let cfg = json["config"] as? JSON {
            if let v = cfg["style"] as? String { style = v }
            if let v = cfg["color"] as? String { colorHex = v }
            if let v = (cfg["size"] as? NSNumber)?.doubleValue { size = v }
            if let v = (cfg["mood"] as? NSNumber)?.doubleValue { mood = v }
            if let v = cfg["flashes"] as? Bool { flashes = v }
            if let v = cfg["sound"] as? String { sound = v }
            if let v = (cfg["volume"] as? NSNumber)?.doubleValue { volume = v }
            if let v = cfg["muted"] as? Bool { muted = v }
            if let v = cfg["toggle_hotkey"] as? String { toggleHotkey = v }
            if let v = cfg["presentation_hotkey"] as? String { presentationHotkey = v }
        }
    }
}

struct PokeyInstalledControls: View {
    @ObservedObject private var pokey = PokeyBridge.shared

    var body: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
            HStack(spacing: FridayStyle.Space.sm) {
                let dotColor = !pokey.enabled ? FridayStyle.statusMuted : pokey.presentationMode ? FridayStyle.statusWarn : FridayStyle.statusOK
                StatusDot(color: dotColor, size: 7)
                Text(
                    !pokey.enabled ? "Standby · \(pokey.toggleHotkey)"
                        : pokey.presentationMode ? "Presentation Mode · \(pokey.presentationHotkey)"
                        : "Active · \(pokey.toggleHotkey)"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                Spacer()
                Button(pokey.enabled ? "Turn Off" : "Turn On") {
                    pokey.toggle(enabled: !pokey.enabled)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                Button {
                    pokey.testPoke()
                } label: {
                    Label("Poke", systemImage: "hand.tap.fill").font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            HStack(spacing: FridayStyle.Space.xs) {
                ForEach(PokeyStyleOption.all) { opt in
                    let selected = opt.id == pokey.style
                    Button {
                        pokey.style = opt.id
                        pokey.configure(["style": opt.id])
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: opt.symbol).font(.caption2)
                            Text(opt.label).font(.caption2.weight(selected ? .semibold : .regular)).lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(selected ? FridayStyle.accentSoft : FridayStyle.cardFill, in: RoundedRectangle(cornerRadius: FridayStyle.Radius.sm))
                        .overlay(RoundedRectangle(cornerRadius: FridayStyle.Radius.sm).strokeBorder(selected ? FridayStyle.accent : FridayStyle.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: FridayStyle.Space.md) {
                HStack(spacing: FridayStyle.Space.xs) {
                    Text("Mood").font(.caption).foregroundStyle(.secondary).frame(width: 38, alignment: .leading)
                    Slider(
                        value: Binding(get: { pokey.mood }, set: { pokey.mood = $0; pokey.configure(["mood": $0]) }),
                        in: 0...1
                    )
                    Text("\(Int((pokey.mood * 100).rounded()))%")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                }
                HStack(spacing: FridayStyle.Space.xs) {
                    Text("Size").font(.caption).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
                    Slider(
                        value: Binding(get: { pokey.size }, set: { pokey.size = $0; pokey.configure(["size": $0]) }),
                        in: 0.5...2.5
                    )
                    Text(String(format: "%.1f×", pokey.size))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                }
            }

            HStack(spacing: FridayStyle.Space.xs) {
                Text("Color").font(.caption).foregroundStyle(.secondary).frame(width: 38, alignment: .leading)
                ForEach(PokeyBridge.colors, id: \.hex) { swatch in
                    let selected = pokey.colorHex.caseInsensitiveCompare(swatch.hex) == .orderedSame
                    Button {
                        pokey.colorHex = swatch.hex
                        pokey.configure(["color": swatch.hex])
                    } label: {
                        Circle()
                            .fill(Self.hexColor(swatch.hex))
                            .frame(width: 16, height: 16)
                            .overlay(Circle().strokeBorder(selected ? FridayStyle.accent : Color.primary.opacity(0.22), lineWidth: selected ? 2 : 0.75))
                    }
                    .buttonStyle(.plain)
                    .help(swatch.name)
                }
                Spacer()
                HStack(spacing: FridayStyle.Space.xs) {
                    Text("Vol").font(.caption).foregroundStyle(.secondary)
                    Slider(
                        value: Binding(get: { pokey.volume }, set: { pokey.volume = $0; pokey.configure(["volume": $0]) }),
                        in: 0...1
                    )
                    .frame(width: 80)
                }
            }

            HStack(spacing: FridayStyle.Space.xs) {
                Text("Sound").font(.caption).foregroundStyle(.secondary).frame(width: 38, alignment: .leading)
                ForEach(PokeyBridge.sounds, id: \.id) { s in
                    let selected = !pokey.muted && pokey.sound == s.id || (pokey.muted && s.id == "none")
                    chip(s.label, active: selected) {
                        pokey.sound = s.id
                        pokey.muted = (s.id == "none")
                        pokey.configure(["sound": s.id, "muted": s.id == "none"])
                    }
                }
                Spacer()
                chip("Flashes", active: pokey.flashes) {
                    pokey.flashes.toggle()
                    pokey.configure(["flashes": pokey.flashes])
                }
                chip("Presentation", active: pokey.presentationMode) {
                    pokey.toggle(presentationMode: !pokey.presentationMode)
                }
            }
        }
        .padding(FridayStyle.Space.md)
        .background(FridayStyle.subtleFill, in: RoundedRectangle(cornerRadius: FridayStyle.Radius.md))
        .task { await pokey.refresh() }
    }

    private func chip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(active ? .semibold : .regular))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(active ? FridayStyle.accentSoft : FridayStyle.cardFill, in: Capsule())
                .overlay(Capsule().strokeBorder(active ? FridayStyle.accent.opacity(0.6) : FridayStyle.border, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }

    private static func hexColor(_ hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        return Color(red: Double((int >> 16) & 0xFF) / 255.0, green: Double((int >> 8) & 0xFF) / 255.0, blue: Double(int & 0xFF) / 255.0)
    }
}
