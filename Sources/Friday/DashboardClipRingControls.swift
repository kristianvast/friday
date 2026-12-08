import AppKit
import SwiftUI

@MainActor
final class ClipRingBridge: ObservableObject {
    static let shared = ClipRingBridge()

    @Published var enabled = true
    @Published var accessibility = true
    @Published var eventTapActive = false
    @Published var totalItems = 0
    @Published var pinnedCount = 0
    @Published var referenceCount = 0
    @Published var collections: [String] = []
    @Published var activeCollection = "All"
    @Published var interactionSounds = true
    @Published var showHints = true
    @Published var screenshotCapture = false
    @Published var pastePlainDefault = false
    @Published var aiDetailsEnabled = true
    @Published var referenceAppAffinity = true
    @Published var openDelayMs = 140
    @Published var ringLimit = 200
    @Published var unlimitedRing = false

    private init() {}

    func refreshIfLoaded() {
        guard Plugins.shared.isLoaded("clip-ring") else { return }
        Task { await refresh() }
    }

    func refresh() async {
        guard let reply = await Plugins.shared.run("clip_ring_status", [:]) else { return }
        apply(reply)
    }

    func configure(_ args: JSON) {
        Task {
            guard let reply = await Plugins.shared.run("clip_ring_configure", args) else { return }
            apply(reply)
        }
    }

    func manage(_ args: JSON) {
        Task {
            _ = await Plugins.shared.run("clip_ring_manage", args)
            await refresh()
        }
    }

    private func apply(_ json: JSON) {
        if let v = json["enabled"] as? Bool { enabled = v }
        if let v = json["accessibility"] as? Bool { accessibility = v }
        if let v = json["event_tap_active"] as? Bool { eventTapActive = v }
        if let v = (json["total_items"] as? NSNumber)?.intValue { totalItems = v }
        if let v = (json["pinned_count"] as? NSNumber)?.intValue { pinnedCount = v }
        if let v = (json["reference_count"] as? NSNumber)?.intValue { referenceCount = v }
        if let v = json["collections"] as? [String] { collections = v }
        if let v = json["active_collection"] as? String { activeCollection = v }

        if let s = json["settings"] as? JSON {
            if let v = s["enabled"] as? Bool { enabled = v }
            if let v = s["interaction_sounds"] as? Bool { interactionSounds = v }
            if let v = s["show_hints"] as? Bool { showHints = v }
            if let v = s["screenshot_capture"] as? Bool { screenshotCapture = v }
            if let v = s["paste_plain_default"] as? Bool { pastePlainDefault = v }
            if let v = s["ai_details_enabled"] as? Bool { aiDetailsEnabled = v }
            if let v = s["reference_app_affinity"] as? Bool { referenceAppAffinity = v }
            if let v = (s["open_delay_ms"] as? NSNumber)?.intValue { openDelayMs = v }
            if let v = (s["ring_limit"] as? NSNumber)?.intValue { ringLimit = v }
            if let v = s["unlimited_ring"] as? Bool { unlimitedRing = v }
        }
    }
}

struct ClipRingInstalledControls: View {
    @ObservedObject private var ring = ClipRingBridge.shared
    @State private var addingCollection = false
    @State private var newCollectionName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
            statusHeader

            if !ring.accessibility {
                HStack(spacing: FridayStyle.Space.sm) {
                    Image(systemName: "hand.raised.fill")
                        .font(.caption)
                        .foregroundStyle(FridayStyle.statusWarn)
                    Text("Allow Accessibility so Hold ⌘ + Tap V can cycle your clipboard ring.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Settings") {
                        ring.configure(["open_accessibility_settings": true])
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(FridayStyle.Space.sm)
                .background(FridayStyle.subtleFill, in: RoundedRectangle(cornerRadius: FridayStyle.Radius.sm))
            }

            collectionBar

            HStack(spacing: FridayStyle.Space.sm) {
                toggleChip("Active", value: ring.enabled) { ring.configure(["enabled": $0]) }
                toggleChip("Sounds", value: ring.interactionSounds) { ring.configure(["interaction_sounds": $0]) }
                toggleChip("Hints", value: ring.showHints) { ring.configure(["show_hints": $0]) }
                toggleChip("Screenshots", value: ring.screenshotCapture) { ring.configure(["screenshot_capture": $0]) }
                toggleChip("Plain Paste", value: ring.pastePlainDefault) { ring.configure(["paste_plain_default": $0]) }
                toggleChip("AI Details", value: ring.aiDetailsEnabled) { ring.configure(["ai_details_enabled": $0]) }
                toggleChip("Smart Ref", value: ring.referenceAppAffinity) { ring.configure(["reference_app_affinity": $0]) }
            }

            HStack(spacing: FridayStyle.Space.md) {
                HStack(spacing: FridayStyle.Space.xs) {
                    Text("⌘V Delay").font(.caption).foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { Double(ring.openDelayMs) },
                            set: { ring.openDelayMs = Int($0); ring.configure(["open_delay_ms": Int($0)]) }
                        ),
                        in: 60...350,
                        step: 10
                    )
                    .frame(width: 110)
                    Text("\(ring.openDelayMs) ms")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 46, alignment: .trailing)
                }
                Spacer()
                Text("⌘V cycle · ␣ preview / ×2 ref · X transform · D details · P pin · G group · F search")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(FridayStyle.Space.md)
        .background(FridayStyle.subtleFill, in: RoundedRectangle(cornerRadius: FridayStyle.Radius.md))
        .task { await ring.refresh() }
    }

    private var statusHeader: some View {
        HStack(spacing: FridayStyle.Space.sm) {
            let dotColor = !ring.enabled ? FridayStyle.statusMuted : !ring.accessibility ? FridayStyle.statusWarn : FridayStyle.statusOK
            StatusDot(color: dotColor, size: 7)
            Text(
                "\(ring.enabled ? "Active" : "Paused") · \(ring.totalItems) clips · \(ring.pinnedCount) pinned"
                    + (ring.referenceCount > 0 ? " · \(ring.referenceCount) ref" : "")
            )
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            Spacer()
            Button {
                ring.manage(["action": "open_ring", "pinned": true])
            } label: {
                Label("Open Ring", systemImage: "doc.on.clipboard")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            Button("Clear") {
                ring.manage(["action": "clear_history", "keep_pinned": true])
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var collectionBar: some View {
        HStack(spacing: FridayStyle.Space.xs) {
            Text("Collections:").font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    collectionChip(slot: 1, name: "All", active: ring.activeCollection == "All") {
                        ring.manage(["action": "switch_collection", "number": 1])
                    }
                    ForEach(Array(ring.collections.enumerated()), id: \.offset) { offset, name in
                        collectionChip(slot: offset + 2, name: name, active: ring.activeCollection == name) {
                            ring.manage(["action": "switch_collection", "name": name])
                        }
                    }
                    if addingCollection {
                        TextField("Name", text: $newCollectionName)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.mini)
                            .frame(width: 90)
                            .onSubmit { commitNewCollection() }
                        Button("Add") { commitNewCollection() }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    } else if ring.collections.count < 8 {
                        Button {
                            addingCollection = true
                        } label: {
                            Image(systemName: "plus.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("New collection (2–9)")
                    }
                }
            }
        }
    }

    private func commitNewCollection() {
        let trimmed = newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        addingCollection = false
        newCollectionName = ""
        guard !trimmed.isEmpty else { return }
        ring.manage(["action": "create_collection", "name": trimmed])
    }

    private func collectionChip(slot: Int, name: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text("\(slot)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                Text(name).font(.caption2.weight(active ? .semibold : .regular))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(active ? FridayStyle.accentSoft : FridayStyle.cardFill, in: Capsule())
            .overlay(Capsule().strokeBorder(active ? FridayStyle.accent.opacity(0.6) : FridayStyle.border, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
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
}
