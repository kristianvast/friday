import AppKit
import SwiftUI

public enum NotchWidgetExpandedMode: String, Codable, Equatable, CaseIterable, Sendable {
    case nowPlaying
    case calendar
    case duo

    public var label: String {
        switch self {
        case .nowPlaying: return "Music"
        case .calendar: return "Calendar"
        case .duo: return "Duo"
        }
    }

    public var symbol: String {
        switch self {
        case .nowPlaying: return "music.note"
        case .calendar: return "calendar"
        case .duo: return "rectangle.split.2x1"
        }
    }
}

public struct NotchWidgetMediaState: Equatable, Sendable {
    public var active: Bool
    public var isPlaying: Bool
    public var title: String
    public var artist: String
    public var album: String
    public var appName: String
    public var bundleID: String
    public var duration: Double
    public var elapsed: Double
    public var elapsedTimestamp: Double
    public var playbackRate: Double
    public var isShuffling: Bool
    public var repeatMode: String
    public var artworkBase64: String
    public var artworkColorHex: String
    public var artworkSecondaryHex: String
    public var waveform: [Double]

    public init(
        active: Bool = false,
        isPlaying: Bool = false,
        title: String = "",
        artist: String = "",
        album: String = "",
        appName: String = "",
        bundleID: String = "",
        duration: Double = 0,
        elapsed: Double = 0,
        elapsedTimestamp: Double = 0,
        playbackRate: Double = 1.0,
        isShuffling: Bool = false,
        repeatMode: String = "off",
        artworkBase64: String = "",
        artworkColorHex: String = "#34D399",
        artworkSecondaryHex: String = "#60A5FA",
        waveform: [Double] = [0.22, 0.44, 0.62, 0.36, 0.24]
    ) {
        self.active = active
        self.isPlaying = isPlaying
        self.title = title
        self.artist = artist
        self.album = album
        self.appName = appName
        self.bundleID = bundleID
        self.duration = duration
        self.elapsed = elapsed
        self.elapsedTimestamp = elapsedTimestamp
        self.playbackRate = playbackRate
        self.isShuffling = isShuffling
        self.repeatMode = repeatMode
        self.artworkBase64 = artworkBase64
        self.artworkColorHex = artworkColorHex
        self.artworkSecondaryHex = artworkSecondaryHex
        self.waveform = waveform
    }

    public var progress: Double {
        guard duration > 0.1 else { return 0 }
        return min(1.0, max(0.0, elapsed / duration))
    }

    public var waveformEnergy: Double {
        guard !waveform.isEmpty else { return 0 }
        return waveform.reduce(0, +) / Double(waveform.count)
    }

    public static func from(_ json: [String: Any]) -> NotchWidgetMediaState {
        let wave = (json["waveform"] as? [NSNumber])?.map(\.doubleValue) ?? [0.22, 0.44, 0.62, 0.36, 0.24]
        return NotchWidgetMediaState(
            active: (json["active"] as? Bool) ?? false,
            isPlaying: (json["is_playing"] as? Bool) ?? false,
            title: (json["title"] as? String) ?? "",
            artist: (json["artist"] as? String) ?? "",
            album: (json["album"] as? String) ?? "",
            appName: (json["app_name"] as? String) ?? "",
            bundleID: (json["bundle_id"] as? String) ?? "",
            duration: (json["duration"] as? NSNumber)?.doubleValue ?? 0,
            elapsed: (json["elapsed"] as? NSNumber)?.doubleValue ?? 0,
            elapsedTimestamp: (json["elapsed_timestamp"] as? NSNumber)?.doubleValue ?? 0,
            playbackRate: (json["playback_rate"] as? NSNumber)?.doubleValue ?? 1.0,
            isShuffling: (json["is_shuffling"] as? Bool) ?? false,
            repeatMode: (json["repeat_mode"] as? String) ?? "off",
            artworkBase64: (json["artwork_base64"] as? String) ?? "",
            artworkColorHex: (json["artwork_color_hex"] as? String) ?? "#34D399",
            artworkSecondaryHex: (json["artwork_secondary_hex"] as? String) ?? "#60A5FA",
            waveform: wave.isEmpty ? [0.22, 0.44, 0.62, 0.36, 0.24] : wave
        )
    }
}

public struct NotchWidgetHUDState: Equatable, Sendable {
    public var active: Bool
    public var kind: String
    public var value: Double
    public var muted: Bool
    public var label: String
    public var icon: String
    public var sequence: Int

    public init(
        active: Bool = false,
        kind: String = "volume",
        value: Double = 0.5,
        muted: Bool = false,
        label: String = "Volume",
        icon: String = "speaker.wave.2.fill",
        sequence: Int = 0
    ) {
        self.active = active
        self.kind = kind
        self.value = value
        self.muted = muted
        self.label = label
        self.icon = icon
        self.sequence = sequence
    }

    public static func from(_ json: [String: Any]) -> NotchWidgetHUDState {
        NotchWidgetHUDState(
            active: (json["active"] as? Bool) ?? false,
            kind: (json["kind"] as? String) ?? "volume",
            value: (json["value"] as? NSNumber)?.doubleValue ?? 0.5,
            muted: (json["muted"] as? Bool) ?? false,
            label: (json["label"] as? String) ?? "Volume",
            icon: (json["icon"] as? String) ?? "speaker.wave.2.fill",
            sequence: (json["sequence"] as? NSNumber)?.intValue ?? 0
        )
    }
}

public struct NotchWidgetPeekState: Equatable, Sendable {
    public var active: Bool
    public var id: String
    public var kind: String
    public var title: String
    public var subtitle: String
    public var icon: String
    public var colorHex: String
    public var badgeText: String
    public var batteryPercent: Int?
    public var actionLabel: String
    public var actionURL: String
    public var sequence: Int

    public init(
        active: Bool = false,
        id: String = "",
        kind: String = "",
        title: String = "",
        subtitle: String = "",
        icon: String = "sparkles",
        colorHex: String = "#34D399",
        badgeText: String = "",
        batteryPercent: Int? = nil,
        actionLabel: String = "",
        actionURL: String = "",
        sequence: Int = 0
    ) {
        self.active = active
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.colorHex = colorHex
        self.badgeText = badgeText
        self.batteryPercent = batteryPercent
        self.actionLabel = actionLabel
        self.actionURL = actionURL
        self.sequence = sequence
    }

    public static func from(_ json: [String: Any]) -> NotchWidgetPeekState {
        NotchWidgetPeekState(
            active: (json["active"] as? Bool) ?? false,
            id: (json["id"] as? String) ?? "",
            kind: (json["kind"] as? String) ?? "",
            title: (json["title"] as? String) ?? "",
            subtitle: (json["subtitle"] as? String) ?? "",
            icon: (json["icon"] as? String) ?? "sparkles",
            colorHex: (json["color_hex"] as? String) ?? "#34D399",
            badgeText: (json["badge_text"] as? String) ?? "",
            batteryPercent: (json["battery_percent"] as? NSNumber)?.intValue,
            actionLabel: (json["action_label"] as? String) ?? "",
            actionURL: (json["action_url"] as? String) ?? "",
            sequence: (json["sequence"] as? NSNumber)?.intValue ?? 0
        )
    }
}

public struct NotchWidgetBatteryState: Equatable, Sendable {
    public var percentage: Int
    public var isCharging: Bool
    public var isPluggedIn: Bool
    public var isLowPower: Bool
    public var hasBattery: Bool

    public init(
        percentage: Int = 100,
        isCharging: Bool = false,
        isPluggedIn: Bool = false,
        isLowPower: Bool = false,
        hasBattery: Bool = false
    ) {
        self.percentage = percentage
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.isLowPower = isLowPower
        self.hasBattery = hasBattery
    }

    public static func from(_ json: [String: Any]) -> NotchWidgetBatteryState {
        NotchWidgetBatteryState(
            percentage: (json["percentage"] as? NSNumber)?.intValue ?? 100,
            isCharging: (json["is_charging"] as? Bool) ?? false,
            isPluggedIn: (json["is_plugged_in"] as? Bool) ?? false,
            isLowPower: (json["is_low_power"] as? Bool) ?? false,
            hasBattery: (json["has_battery"] as? Bool) ?? false
        )
    }
}

public struct NotchWidgetFocusState: Equatable, Sendable {
    public var active: Bool
    public var name: String
    public var symbol: String
    public var colorHex: String

    public init(active: Bool = false, name: String = "", symbol: String = "moon.fill", colorHex: String = "#8B5CF6") {
        self.active = active
        self.name = name
        self.symbol = symbol
        self.colorHex = colorHex
    }

    public static func from(_ json: [String: Any]) -> NotchWidgetFocusState {
        NotchWidgetFocusState(
            active: (json["active"] as? Bool) ?? false,
            name: (json["name"] as? String) ?? "",
            symbol: (json["symbol"] as? String) ?? "moon.fill",
            colorHex: (json["color_hex"] as? String) ?? "#8B5CF6"
        )
    }
}

public struct NotchWidgetCalendarEvent: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let startTime: Double
    public let endTime: Double
    public let isAllDay: Bool
    public let calendarTitle: String
    public let colorHex: String
    public let location: String
    public let meetingURL: String
    public let meetingLabel: String

    public init(
        id: String,
        title: String,
        startTime: Double,
        endTime: Double,
        isAllDay: Bool = false,
        calendarTitle: String = "Calendar",
        colorHex: String = "#38BDF8",
        location: String = "",
        meetingURL: String = "",
        meetingLabel: String = ""
    ) {
        self.id = id
        self.title = title
        self.startTime = startTime
        self.endTime = endTime
        self.isAllDay = isAllDay
        self.calendarTitle = calendarTitle
        self.colorHex = colorHex
        self.location = location
        self.meetingURL = meetingURL
        self.meetingLabel = meetingLabel
    }

    public static func from(_ json: [String: Any]) -> NotchWidgetCalendarEvent? {
        guard let title = json["title"] as? String else { return nil }
        return NotchWidgetCalendarEvent(
            id: (json["id"] as? String) ?? UUID().uuidString,
            title: title,
            startTime: (json["start_time"] as? NSNumber)?.doubleValue ?? 0,
            endTime: (json["end_time"] as? NSNumber)?.doubleValue ?? 0,
            isAllDay: (json["is_all_day"] as? Bool) ?? false,
            calendarTitle: (json["calendar_title"] as? String) ?? "Calendar",
            colorHex: (json["color_hex"] as? String) ?? "#38BDF8",
            location: (json["location"] as? String) ?? "",
            meetingURL: (json["meeting_url"] as? String) ?? "",
            meetingLabel: (json["meeting_label"] as? String) ?? ""
        )
    }
}

public struct NotchWidgetState: Equatable, Sendable {
    public var enabled: Bool
    public var expanded: Bool
    public var expandedMode: NotchWidgetExpandedMode
    public var expandOnHover: Bool
    public var swipeGestures: Bool
    public var haptics: Bool
    public var nowPlayingEnabled: Bool
    public var liveWaveform: Bool
    public var waveformStyle: String
    public var hudEnabled: Bool
    public var hudProgressStyle: String
    public var hudShowPercentage: Bool
    public var focusEnabled: Bool
    public var focusReplacesWaveform: Bool
    public var calendarEnabled: Bool
    public var calendarAuthorized: Bool
    public var hideInFullscreen: Bool
    public var media: NotchWidgetMediaState
    public var hud: NotchWidgetHUDState
    public var peek: NotchWidgetPeekState
    public var battery: NotchWidgetBatteryState
    public var focus: NotchWidgetFocusState
    public var events: [NotchWidgetCalendarEvent]

    public init(
        enabled: Bool = true,
        expanded: Bool = false,
        expandedMode: NotchWidgetExpandedMode = .duo,
        expandOnHover: Bool = false,
        swipeGestures: Bool = true,
        haptics: Bool = true,
        nowPlayingEnabled: Bool = true,
        liveWaveform: Bool = true,
        waveformStyle: String = "artwork",
        hudEnabled: Bool = true,
        hudProgressStyle: String = "stylized",
        hudShowPercentage: Bool = true,
        focusEnabled: Bool = true,
        focusReplacesWaveform: Bool = false,
        calendarEnabled: Bool = true,
        calendarAuthorized: Bool = false,
        hideInFullscreen: Bool = true,
        media: NotchWidgetMediaState = NotchWidgetMediaState(),
        hud: NotchWidgetHUDState = NotchWidgetHUDState(),
        peek: NotchWidgetPeekState = NotchWidgetPeekState(),
        battery: NotchWidgetBatteryState = NotchWidgetBatteryState(),
        focus: NotchWidgetFocusState = NotchWidgetFocusState(),
        events: [NotchWidgetCalendarEvent] = []
    ) {
        self.enabled = enabled
        self.expanded = expanded
        self.expandedMode = expandedMode
        self.expandOnHover = expandOnHover
        self.swipeGestures = swipeGestures
        self.haptics = haptics
        self.nowPlayingEnabled = nowPlayingEnabled
        self.liveWaveform = liveWaveform
        self.waveformStyle = waveformStyle
        self.hudEnabled = hudEnabled
        self.hudProgressStyle = hudProgressStyle
        self.hudShowPercentage = hudShowPercentage
        self.focusEnabled = focusEnabled
        self.focusReplacesWaveform = focusReplacesWaveform
        self.calendarEnabled = calendarEnabled
        self.calendarAuthorized = calendarAuthorized
        self.hideInFullscreen = hideInFullscreen
        self.media = media
        self.hud = hud
        self.peek = peek
        self.battery = battery
        self.focus = focus
        self.events = events
    }

    public var hasCompactLiveActivity: Bool {
        guard enabled else { return false }
        return (nowPlayingEnabled && media.active) || (focusEnabled && focus.active)
    }

    public var showsHUD: Bool {
        enabled && hudEnabled && hud.active
    }

    public var showsPeek: Bool {
        enabled && peek.active
    }

    public var showsExpanded: Bool {
        enabled && expanded
    }

    public var hasAnyActivePresentation: Bool {
        showsExpanded || showsHUD || showsPeek || hasCompactLiveActivity
    }

    public static func from(_ json: [String: Any]) -> NotchWidgetState {
        let modeRaw = (json["expanded_mode"] as? String) ?? "duo"
        let rawEvents = (json["events"] as? [[String: Any]]) ?? []
        return NotchWidgetState(
            enabled: (json["enabled"] as? Bool) ?? true,
            expanded: (json["expanded"] as? Bool) ?? false,
            expandedMode: NotchWidgetExpandedMode(rawValue: modeRaw) ?? .duo,
            expandOnHover: (json["expand_on_hover"] as? Bool) ?? false,
            swipeGestures: (json["swipe_gestures"] as? Bool) ?? true,
            haptics: (json["haptics"] as? Bool) ?? true,
            nowPlayingEnabled: (json["now_playing_enabled"] as? Bool) ?? true,
            liveWaveform: (json["live_waveform"] as? Bool) ?? true,
            waveformStyle: (json["waveform_style"] as? String) ?? "artwork",
            hudEnabled: (json["hud_enabled"] as? Bool) ?? true,
            hudProgressStyle: (json["hud_progress_style"] as? String) ?? "stylized",
            hudShowPercentage: (json["hud_show_percentage"] as? Bool) ?? true,
            focusEnabled: (json["focus_enabled"] as? Bool) ?? true,
            focusReplacesWaveform: (json["focus_replaces_waveform"] as? Bool) ?? false,
            calendarEnabled: (json["calendar_enabled"] as? Bool) ?? true,
            calendarAuthorized: (json["calendar_authorized"] as? Bool) ?? false,
            hideInFullscreen: (json["hide_in_fullscreen"] as? Bool) ?? true,
            media: NotchWidgetMediaState.from((json["media"] as? [String: Any]) ?? [:]),
            hud: NotchWidgetHUDState.from((json["hud"] as? [String: Any]) ?? [:]),
            peek: NotchWidgetPeekState.from((json["peek"] as? [String: Any]) ?? [:]),
            battery: NotchWidgetBatteryState.from((json["battery"] as? [String: Any]) ?? [:]),
            focus: NotchWidgetFocusState.from((json["focus"] as? [String: Any]) ?? [:]),
            events: rawEvents.compactMap(NotchWidgetCalendarEvent.from)
        )
    }
}

public enum NotchWidgetEyeAnimationPhase: Equatable, Sendable {
    case idle
    case openingPop
    case openingScanLeft
    case openingScanRight
    case closingBlink
    case hudGlance
    case peekReact
    case tabGlance(NotchWidgetExpandedMode)
    case swipeDart(CGFloat)
}

public extension Color {
    init(notchWidgetHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
