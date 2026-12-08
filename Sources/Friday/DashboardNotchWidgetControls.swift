import AppKit
import FridayUI
import SwiftUI

@MainActor
final class NotchWidgetBridge: ObservableObject {
    static let shared = NotchWidgetBridge()

    @Published var enabled = true
    @Published var expanded = false
    @Published var expandedMode = "duo"
    @Published var nowPlayingEnabled = true
    @Published var liveWaveform = true
    @Published var waveformStyle = "artwork"
    @Published var hudEnabled = true
    @Published var hudProgressStyle = "stylized"
    @Published var hudShowPercentage = true
    @Published var batteryAlerts = true
    @Published var bluetoothAlerts = true
    @Published var focusEnabled = true
    @Published var focusReplacesWaveform = false
    @Published var lockAlerts = true
    @Published var lockSounds = true
    @Published var calendarEnabled = true
    @Published var expandOnHover = false
    @Published var swipeGestures = true
    @Published var haptics = true
    @Published var sounds = true
    @Published var accessibilityGranted = true
    @Published var calendarAuthorized = false
    @Published var nowPlayingSummary = ""
    @Published var focusName = ""

    private init() {}

    func refreshIfLoaded() {
        guard Plugins.shared.isLoaded("notch") else { return }
        Task { await refresh() }
    }

    func refresh() async {
        guard let reply = await Plugins.shared.run("notch_status", [:]) else { return }
        apply(reply)
    }

    func configure(_ args: JSON) {
        Task {
            guard let reply = await Plugins.shared.run("notch_configure", args) else { return }
            apply(reply)
        }
    }

    func toggleExpand(open: Bool? = nil, mode: String? = nil) {
        var args: JSON = [:]
        if let open { args["open"] = open }
        if let mode { args["mode"] = mode }
        Task {
            if let reply = await Plugins.shared.run("notch_expand", args) {
                if let exp = reply["expanded"] as? Bool { expanded = exp }
                if let m = reply["mode"] as? String { expandedMode = m }
            }
        }
    }

    func previewHUD(_ kind: String, value: Double = 0.72) {
        Task {
            _ = await Plugins.shared.run("notch_hud", ["kind": kind, "value": value, "preview": true])
        }
    }

    func previewPeek(_ preset: String) {
        Task {
            _ = await Plugins.shared.run("notch_peek", ["preset": preset])
        }
    }

    private func apply(_ json: JSON) {
        if let exp = json["expanded"] as? Bool { expanded = exp }
        if let settings = json["settings"] as? JSON {
            if let v = settings["enabled"] as? Bool { enabled = v }
            if let v = settings["expanded_mode"] as? String { expandedMode = v }
            if let v = settings["now_playing_enabled"] as? Bool { nowPlayingEnabled = v }
            if let v = settings["live_waveform"] as? Bool { liveWaveform = v }
            if let v = settings["waveform_style"] as? String { waveformStyle = v }
            if let v = settings["hud_enabled"] as? Bool { hudEnabled = v }
            if let v = settings["hud_progress_style"] as? String { hudProgressStyle = v }
            if let v = settings["hud_show_percentage"] as? Bool { hudShowPercentage = v }
            if let v = settings["battery_alerts"] as? Bool { batteryAlerts = v }
            if let v = settings["bluetooth_alerts"] as? Bool { bluetoothAlerts = v }
            if let v = settings["focus_enabled"] as? Bool { focusEnabled = v }
            if let v = settings["focus_replaces_waveform"] as? Bool { focusReplacesWaveform = v }
            if let v = settings["lock_alerts"] as? Bool { lockAlerts = v }
            if let v = settings["lock_sounds"] as? Bool { lockSounds = v }
            if let v = settings["calendar_enabled"] as? Bool { calendarEnabled = v }
            if let v = settings["expand_on_hover"] as? Bool { expandOnHover = v }
            if let v = settings["swipe_gestures"] as? Bool { swipeGestures = v }
            if let v = settings["haptics"] as? Bool { haptics = v }
            if let v = settings["sounds"] as? Bool { sounds = v }
        }
        if let perms = json["permissions"] as? JSON {
            if let v = perms["accessibility"] as? Bool { accessibilityGranted = v }
            if let v = perms["calendar"] as? Bool { calendarAuthorized = v }
        }
        if let media = json["media"] as? JSON, (media["active"] as? Bool) == true {
            let title = (media["title"] as? String) ?? ""
            let artist = (media["artist"] as? String) ?? ""
            nowPlayingSummary = artist.isEmpty ? title : "\(title) · \(artist)"
        } else {
            nowPlayingSummary = ""
        }
        if let focus = json["focus"] as? JSON, (focus["active"] as? Bool) == true {
            focusName = (focus["name"] as? String) ?? "Focus"
        } else {
            focusName = ""
        }
    }
}

struct NotchWidgetInstalledControls: View {
    @ObservedObject private var notchWidget = NotchWidgetBridge.shared

    var body: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
            statusHeader

            if !notchWidget.accessibilityGranted {
                permissionBanner(
                    icon: "hand.raised.fill",
                    text: "Allow Accessibility so Friday Notch can replace macOS Volume & Brightness HUDs.",
                    buttonTitle: "Open Settings"
                ) {
                    notchWidget.configure(["open_accessibility_settings": true])
                }
            }

            if notchWidget.calendarEnabled && !notchWidget.calendarAuthorized {
                permissionBanner(
                    icon: "calendar",
                    text: "Allow Calendar access to show upcoming meetings and Join buttons in the notch.",
                    buttonTitle: "Allow Calendar"
                ) {
                    notchWidget.configure(["request_calendar": true])
                }
            }

            HStack(spacing: FridayStyle.Space.md) {
                pickerRow("Expanded", selection: notchWidget.expandedMode, options: [("duo", "Duo"), ("nowPlaying", "Music"), ("calendar", "Calendar")]) {
                    notchWidget.expandedMode = $0
                    notchWidget.configure(["expanded_mode": $0])
                }
                pickerRow("HUD Bar", selection: notchWidget.hudProgressStyle, options: [("stylized", "Stylized"), ("accent", "Accent"), ("white", "White"), ("decibel", "Decibel")]) {
                    notchWidget.hudProgressStyle = $0
                    notchWidget.configure(["hud_progress_style": $0])
                }
            }

            pickerRow("Waveform", selection: notchWidget.waveformStyle, options: [("artwork", "Artwork"), ("color", "Mint"), ("mono", "Mono"), ("gradient", "Gradient")]) {
                notchWidget.waveformStyle = $0
                notchWidget.configure(["waveform_style": $0])
            }

            HStack(spacing: FridayStyle.Space.xs) {
                toggleChip("Active", value: notchWidget.enabled) { notchWidget.configure(["enabled": $0]) }
                toggleChip("Now Playing", value: notchWidget.nowPlayingEnabled) { notchWidget.configure(["now_playing_enabled": $0]) }
                toggleChip("Waveform", value: notchWidget.liveWaveform) { notchWidget.configure(["live_waveform": $0]) }
                toggleChip("HUDs", value: notchWidget.hudEnabled) { notchWidget.configure(["hud_enabled": $0]) }
                toggleChip("Calendar", value: notchWidget.calendarEnabled) { notchWidget.configure(["calendar_enabled": $0]) }
            }

            HStack(spacing: FridayStyle.Space.xs) {
                toggleChip("Battery", value: notchWidget.batteryAlerts) { notchWidget.configure(["battery_alerts": $0]) }
                toggleChip("AirPods", value: notchWidget.bluetoothAlerts) { notchWidget.configure(["bluetooth_alerts": $0]) }
                toggleChip("Focus", value: notchWidget.focusEnabled) { notchWidget.configure(["focus_enabled": $0]) }
                toggleChip("Lock Chimes", value: notchWidget.lockAlerts) { notchWidget.configure(["lock_alerts": $0]) }
                toggleChip("Swipe", value: notchWidget.swipeGestures) { notchWidget.configure(["swipe_gestures": $0]) }
                toggleChip("Hover Open", value: notchWidget.expandOnHover) { notchWidget.configure(["expand_on_hover": $0]) }
            }

            HStack(spacing: FridayStyle.Space.sm) {
                Text("Preview:").font(.caption).foregroundStyle(.secondary)
                previewButton("Volume") { notchWidget.previewHUD("volume", value: 0.75) }
                previewButton("Brightness") { notchWidget.previewHUD("brightness", value: 0.68) }
                previewButton("AirPods") { notchWidget.previewPeek("airpods") }
                previewButton("Charging") { notchWidget.previewPeek("charging") }
                previewButton("Event") { notchWidget.previewPeek("event") }
            }
        }
        .padding(FridayStyle.Space.md)
        .background(FridayStyle.subtleFill, in: RoundedRectangle(cornerRadius: FridayStyle.Radius.md))
        .task { await notchWidget.refresh() }
    }

    private var statusHeader: some View {
        HStack(spacing: FridayStyle.Space.sm) {
            StatusDot(color: notchWidget.enabled ? FridayStyle.statusOK : FridayStyle.statusMuted, size: 7)
            Text(statusSubtitle)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button {
                notchWidget.toggleExpand()
            } label: {
                Label(notchWidget.expanded ? "Collapse Notch" : "Expand Notch", systemImage: notchWidget.expanded ? "chevron.up" : "chevron.down")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
    }

    private var statusSubtitle: String {
        if !notchWidget.enabled { return "Paused" }
        var parts = ["Active in Notch"]
        if !notchWidget.nowPlayingSummary.isEmpty { parts.append(notchWidget.nowPlayingSummary) }
        if !notchWidget.focusName.isEmpty { parts.append(notchWidget.focusName) }
        return parts.joined(separator: " · ")
    }

    private func permissionBanner(icon: String, text: String, buttonTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: FridayStyle.Space.sm) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(FridayStyle.statusWarn)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button(buttonTitle, action: action)
                .buttonStyle(.bordered)
                .controlSize(.mini)
        }
        .padding(FridayStyle.Space.sm)
        .background(FridayStyle.subtleFill, in: RoundedRectangle(cornerRadius: FridayStyle.Radius.sm))
    }

    private func pickerRow(_ label: String, selection: String, options: [(String, String)], onSelect: @escaping (String) -> Void) -> some View {
        HStack(spacing: FridayStyle.Space.xs) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            ForEach(options, id: \.0) { value, title in
                let active = selection == value
                Button {
                    onSelect(value)
                } label: {
                    Text(title)
                        .font(.caption2.weight(active ? .semibold : .regular))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(active ? FridayStyle.accentSoft : FridayStyle.cardFill, in: Capsule())
                        .overlay(Capsule().strokeBorder(active ? FridayStyle.accent.opacity(0.6) : FridayStyle.border, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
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

    private func previewButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.bordered)
            .controlSize(.mini)
    }
}
