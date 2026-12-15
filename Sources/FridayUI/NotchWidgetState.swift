import AppKit
import SwiftUI

public enum NotchWidgetPalette {
    public static let teal = Color(red: 0.1765, green: 0.8314, blue: 0.7490)
    public static let charging = Color(red: 0.5529, green: 0.9216, blue: 0.5725)
    public static let lowBattery = Color(red: 0.9804, green: 0.3882, blue: 0.4588)
    public static let amberBrighter = Color(red: 0.9882, green: 0.8275, blue: 0.3020)
    public static let skyBright = Color(red: 0.4902, green: 0.8275, blue: 0.9882)
    public static let roseBright = Color(red: 0.9843, green: 0.4431, blue: 0.5216)
    public static let purple = Color(red: 0.6588, green: 0.3333, blue: 0.9686)
    public static let stoneBrighter = Color(red: 0.9608, green: 0.9608, blue: 0.9569)
    public static let stoneMuted = Color(red: 0.8392, green: 0.8275, blue: 0.8196)
    public static let buttonFill = Color.white.opacity(0.06)
    public static let buttonFocusFill = Color.white.opacity(0.13)
    public static let buttonBorder = Color.white.opacity(0.09)
    public static let containerFill = Color.white.opacity(0.04)
    public static let containerBorder = Color.white.opacity(0.08)
}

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
    public var trackID: String
    public var title: String
    public var cleanTitle: String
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
    public var isFavorited: Bool
    public var isExplicit: Bool
    public var trackURL: String
    public var copiedAt: Double
    public var artworkFlipCount: Int
    public var isSourceAppFrontmost: Bool
    public var artworkBase64: String
    public var artworkColorHex: String
    public var artworkSecondaryHex: String
    public var waveform: [Double]

    public init(
        active: Bool = false,
        isPlaying: Bool = false,
        trackID: String = "",
        title: String = "",
        cleanTitle: String = "",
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
        isFavorited: Bool = false,
        isExplicit: Bool = false,
        trackURL: String = "",
        copiedAt: Double = 0,
        artworkFlipCount: Int = 0,
        isSourceAppFrontmost: Bool = false,
        artworkBase64: String = "",
        artworkColorHex: String = "#2DD4BF",
        artworkSecondaryHex: String = "#38BDF8",
        waveform: [Double] = [0.22, 0.44, 0.62, 0.36, 0.24]
    ) {
        self.active = active
        self.isPlaying = isPlaying
        self.trackID = trackID
        self.title = title
        self.cleanTitle = cleanTitle.isEmpty ? title : cleanTitle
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
        self.isFavorited = isFavorited
        self.isExplicit = isExplicit
        self.trackURL = trackURL
        self.copiedAt = copiedAt
        self.artworkFlipCount = artworkFlipCount
        self.isSourceAppFrontmost = isSourceAppFrontmost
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

    public var recentlyCopied: Bool {
        copiedAt > 0 && (Date().timeIntervalSince1970 - copiedAt) < 1.8
    }

    public static func from(_ json: [String: Any]) -> NotchWidgetMediaState {
        let wave = (json["waveform"] as? [NSNumber])?.map(\.doubleValue) ?? [0.22, 0.44, 0.62, 0.36, 0.24]
        let title = (json["title"] as? String) ?? ""
        return NotchWidgetMediaState(
            active: (json["active"] as? Bool) ?? false,
            isPlaying: (json["is_playing"] as? Bool) ?? false,
            trackID: (json["track_id"] as? String) ?? "",
            title: title,
            cleanTitle: (json["clean_title"] as? String) ?? title,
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
            isFavorited: (json["is_favorited"] as? Bool) ?? false,
            isExplicit: (json["is_explicit"] as? Bool) ?? false,
            trackURL: (json["track_url"] as? String) ?? "",
            copiedAt: (json["copied_at"] as? NSNumber)?.doubleValue ?? 0,
            artworkFlipCount: (json["artwork_flip_count"] as? NSNumber)?.intValue ?? 0,
            isSourceAppFrontmost: (json["is_source_app_frontmost"] as? Bool) ?? false,
            artworkBase64: (json["artwork_base64"] as? String) ?? "",
            artworkColorHex: (json["artwork_color_hex"] as? String) ?? "#2DD4BF",
            artworkSecondaryHex: (json["artwork_secondary_hex"] as? String) ?? "#38BDF8",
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
    public var edgeDirection: Int
    public var edgeStretch: Double
    public var sequence: Int

    public init(
        active: Bool = false,
        kind: String = "volume",
        value: Double = 0.5,
        muted: Bool = false,
        label: String = "Volume",
        icon: String = "speaker.wave.2.fill",
        edgeDirection: Int = 0,
        edgeStretch: Double = 0,
        sequence: Int = 0
    ) {
        self.active = active
        self.kind = kind
        self.value = value
        self.muted = muted
        self.label = label
        self.icon = icon
        self.edgeDirection = edgeDirection
        self.edgeStretch = edgeStretch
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
            edgeDirection: (json["edge_direction"] as? NSNumber)?.intValue ?? 0,
            edgeStretch: (json["edge_stretch"] as? NSNumber)?.doubleValue ?? 0,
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
    public var videoPath: String
    public var isUnlocking: Bool
    public var actionLabel: String
    public var actionURL: String
    public var sequence: Int

    public var isDeviceWings: Bool { kind == "bluetooth" }

    public init(
        active: Bool = false,
        id: String = "",
        kind: String = "",
        title: String = "",
        subtitle: String = "",
        icon: String = "sparkles",
        colorHex: String = "#2DD4BF",
        badgeText: String = "",
        batteryPercent: Int? = nil,
        videoPath: String = "",
        isUnlocking: Bool = false,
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
        self.videoPath = videoPath
        self.isUnlocking = isUnlocking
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
            colorHex: (json["color_hex"] as? String) ?? "#2DD4BF",
            badgeText: (json["badge_text"] as? String) ?? "",
            batteryPercent: (json["battery_percent"] as? NSNumber)?.intValue,
            videoPath: (json["video_path"] as? String) ?? "",
            isUnlocking: (json["is_unlocking"] as? Bool) ?? false,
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

    public init(active: Bool = false, name: String = "", symbol: String = "moon.fill", colorHex: String = "#A855F7") {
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
            colorHex: (json["color_hex"] as? String) ?? "#A855F7"
        )
    }
}

public struct NotchWidgetWeatherState: Equatable, Sendable {
    public var available: Bool
    public var temperatureC: Double
    public var condition: String
    public var symbol: String
    public var precipitationChance: Int
    public var locationName: String
    public var isNight: Bool

    public init(
        available: Bool = false,
        temperatureC: Double = 0,
        condition: String = "",
        symbol: String = "sun.max.fill",
        precipitationChance: Int = 0,
        locationName: String = "",
        isNight: Bool = false
    ) {
        self.available = available
        self.temperatureC = temperatureC
        self.condition = condition
        self.symbol = symbol
        self.precipitationChance = precipitationChance
        self.locationName = locationName
        self.isNight = isNight
    }

    public static func from(_ json: [String: Any]) -> NotchWidgetWeatherState {
        NotchWidgetWeatherState(
            available: (json["available"] as? Bool) ?? false,
            temperatureC: (json["temperature_c"] as? NSNumber)?.doubleValue ?? 0,
            condition: (json["condition"] as? String) ?? "",
            symbol: (json["symbol"] as? String) ?? "sun.max.fill",
            precipitationChance: (json["precipitation_chance"] as? NSNumber)?.intValue ?? 0,
            locationName: (json["location_name"] as? String) ?? "",
            isNight: (json["is_night"] as? Bool) ?? false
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
    public var swipeToToggle: Bool
    public var swipeToDismiss: Bool
    public var swipeToSkip: Bool
    public var swipeToCycleActivity: Bool
    public var naturalMovement: Bool
    public var haptics: Bool
    public var progressiveBlur: Bool
    public var contrastOutline: Bool
    public var notchAdjustedWidth: Double
    public var notchAdjustedHeight: Double
    public var forceSimulatedNotch: Bool
    public var hideInFullscreen: Bool
    public var hideWhileGaming: Bool
    public var hideInMissionControl: Bool
    public var hideFromScreenCapture: Bool

    public var nowPlayingEnabled: Bool
    public var liveWaveform: Bool
    public var waveformStyle: String
    public var disableCompactWaveform: Bool
    public var disableArtworkFlip: Bool
    public var hideMediaTitleExtras: Bool
    public var hideWhileSourceAppIsActive: Bool
    public var titleBadge: String

    public var hudEnabled: Bool
    public var hudProgressStyle: String
    public var hudSpeed: String
    public var hudShowPercentage: Bool
    public var hudHideLabel: Bool
    public var hudEdgeStretch: Bool

    public var focusEnabled: Bool
    public var focusReplacesWaveform: Bool
    public var bluetooth3DModels: Bool

    public var enableLockScreen: Bool
    public var lockScreenStyle: String
    public var lockScreenShowVolume: Bool
    public var lockScreenWeather: Bool
    public var lockScreenCalendar: Bool
    public var lockScreenBattery: Bool
    public var lockScreenFocus: Bool
    public var lockScreenOnScreenSaver: Bool
    public var keepAwake: Bool

    public var calendarEnabled: Bool
    public var calendarAuthorized: Bool
    public var calendarApp: String
    public var alwaysShowMonthView: Bool
    public var useCalendarColor: Bool
    public var useEventIndicators: Bool
    public var useColoredCalendarIndicator: Bool
    public var showWeatherOnEmptyDay: Bool

    public var isScreenLocked: Bool
    public var isScreenSaver: Bool
    public var isGaming: Bool
    public var isMissionControl: Bool
    public var currentVolume: Double

    public var media: NotchWidgetMediaState
    public var hud: NotchWidgetHUDState
    public var peek: NotchWidgetPeekState
    public var battery: NotchWidgetBatteryState
    public var focus: NotchWidgetFocusState
    public var weather: NotchWidgetWeatherState
    public var events: [NotchWidgetCalendarEvent]
    public var monthIndicators: [String: [String]]

    public init(
        enabled: Bool = true,
        expanded: Bool = false,
        expandedMode: NotchWidgetExpandedMode = .duo,
        expandOnHover: Bool = false,
        swipeGestures: Bool = true,
        swipeToToggle: Bool = true,
        swipeToDismiss: Bool = true,
        swipeToSkip: Bool = true,
        swipeToCycleActivity: Bool = true,
        naturalMovement: Bool = true,
        haptics: Bool = true,
        progressiveBlur: Bool = true,
        contrastOutline: Bool = true,
        notchAdjustedWidth: Double = 0,
        notchAdjustedHeight: Double = 0,
        forceSimulatedNotch: Bool = false,
        hideInFullscreen: Bool = true,
        hideWhileGaming: Bool = true,
        hideInMissionControl: Bool = false,
        hideFromScreenCapture: Bool = false,
        nowPlayingEnabled: Bool = true,
        liveWaveform: Bool = true,
        waveformStyle: String = "artwork",
        disableCompactWaveform: Bool = false,
        disableArtworkFlip: Bool = false,
        hideMediaTitleExtras: Bool = false,
        hideWhileSourceAppIsActive: Bool = false,
        titleBadge: String = "explicit",
        hudEnabled: Bool = true,
        hudProgressStyle: String = "stylized",
        hudSpeed: String = "smooth",
        hudShowPercentage: Bool = false,
        hudHideLabel: Bool = false,
        hudEdgeStretch: Bool = true,
        focusEnabled: Bool = true,
        focusReplacesWaveform: Bool = false,
        bluetooth3DModels: Bool = true,
        enableLockScreen: Bool = true,
        lockScreenStyle: String = "glass",
        lockScreenShowVolume: Bool = true,
        lockScreenWeather: Bool = true,
        lockScreenCalendar: Bool = true,
        lockScreenBattery: Bool = true,
        lockScreenFocus: Bool = true,
        lockScreenOnScreenSaver: Bool = true,
        keepAwake: Bool = false,
        calendarEnabled: Bool = true,
        calendarAuthorized: Bool = false,
        calendarApp: String = "calendar",
        alwaysShowMonthView: Bool = true,
        useCalendarColor: Bool = true,
        useEventIndicators: Bool = true,
        useColoredCalendarIndicator: Bool = true,
        showWeatherOnEmptyDay: Bool = true,
        isScreenLocked: Bool = false,
        isScreenSaver: Bool = false,
        isGaming: Bool = false,
        isMissionControl: Bool = false,
        currentVolume: Double = 0.65,
        media: NotchWidgetMediaState = NotchWidgetMediaState(),
        hud: NotchWidgetHUDState = NotchWidgetHUDState(),
        peek: NotchWidgetPeekState = NotchWidgetPeekState(),
        battery: NotchWidgetBatteryState = NotchWidgetBatteryState(),
        focus: NotchWidgetFocusState = NotchWidgetFocusState(),
        weather: NotchWidgetWeatherState = NotchWidgetWeatherState(),
        events: [NotchWidgetCalendarEvent] = [],
        monthIndicators: [String: [String]] = [:]
    ) {
        self.enabled = enabled
        self.expanded = expanded
        self.expandedMode = expandedMode
        self.expandOnHover = expandOnHover
        self.swipeGestures = swipeGestures
        self.swipeToToggle = swipeToToggle
        self.swipeToDismiss = swipeToDismiss
        self.swipeToSkip = swipeToSkip
        self.swipeToCycleActivity = swipeToCycleActivity
        self.naturalMovement = naturalMovement
        self.haptics = haptics
        self.progressiveBlur = progressiveBlur
        self.contrastOutline = contrastOutline
        self.notchAdjustedWidth = notchAdjustedWidth
        self.notchAdjustedHeight = notchAdjustedHeight
        self.forceSimulatedNotch = forceSimulatedNotch
        self.hideInFullscreen = hideInFullscreen
        self.hideWhileGaming = hideWhileGaming
        self.hideInMissionControl = hideInMissionControl
        self.hideFromScreenCapture = hideFromScreenCapture
        self.nowPlayingEnabled = nowPlayingEnabled
        self.liveWaveform = liveWaveform
        self.waveformStyle = waveformStyle
        self.disableCompactWaveform = disableCompactWaveform
        self.disableArtworkFlip = disableArtworkFlip
        self.hideMediaTitleExtras = hideMediaTitleExtras
        self.hideWhileSourceAppIsActive = hideWhileSourceAppIsActive
        self.titleBadge = titleBadge
        self.hudEnabled = hudEnabled
        self.hudProgressStyle = hudProgressStyle
        self.hudSpeed = hudSpeed
        self.hudShowPercentage = hudShowPercentage
        self.hudHideLabel = hudHideLabel
        self.hudEdgeStretch = hudEdgeStretch
        self.focusEnabled = focusEnabled
        self.focusReplacesWaveform = focusReplacesWaveform
        self.bluetooth3DModels = bluetooth3DModels
        self.enableLockScreen = enableLockScreen
        self.lockScreenStyle = lockScreenStyle
        self.lockScreenShowVolume = lockScreenShowVolume
        self.lockScreenWeather = lockScreenWeather
        self.lockScreenCalendar = lockScreenCalendar
        self.lockScreenBattery = lockScreenBattery
        self.lockScreenFocus = lockScreenFocus
        self.lockScreenOnScreenSaver = lockScreenOnScreenSaver
        self.keepAwake = keepAwake
        self.calendarEnabled = calendarEnabled
        self.calendarAuthorized = calendarAuthorized
        self.calendarApp = calendarApp
        self.alwaysShowMonthView = alwaysShowMonthView
        self.useCalendarColor = useCalendarColor
        self.useEventIndicators = useEventIndicators
        self.useColoredCalendarIndicator = useColoredCalendarIndicator
        self.showWeatherOnEmptyDay = showWeatherOnEmptyDay
        self.isScreenLocked = isScreenLocked
        self.isScreenSaver = isScreenSaver
        self.isGaming = isGaming
        self.isMissionControl = isMissionControl
        self.currentVolume = currentVolume
        self.media = media
        self.hud = hud
        self.peek = peek
        self.battery = battery
        self.focus = focus
        self.weather = weather
        self.events = events
        self.monthIndicators = monthIndicators
    }

    public var isSuppressedByContext: Bool {
        (hideWhileGaming && isGaming) || (hideInMissionControl && isMissionControl)
    }

    public var showsMediaCompact: Bool {
        enabled && !isSuppressedByContext && nowPlayingEnabled && media.active && !(hideWhileSourceAppIsActive && media.isSourceAppFrontmost)
    }

    public var hasCompactLiveActivity: Bool {
        guard enabled && !isSuppressedByContext else { return false }
        return showsMediaCompact || (focusEnabled && focus.active)
    }

    public var showsHUD: Bool {
        enabled && !isSuppressedByContext && hudEnabled && hud.active
    }

    public var showsPeek: Bool {
        enabled && !isSuppressedByContext && peek.active
    }

    public var showsCardPeek: Bool {
        showsPeek && !peek.isDeviceWings
    }

    public var showsExpanded: Bool {
        enabled && !isSuppressedByContext && expanded
    }

    public var hasAnyActivePresentation: Bool {
        showsExpanded || showsHUD || showsPeek || hasCompactLiveActivity
    }

    public static func from(_ json: [String: Any]) -> NotchWidgetState {
        let modeRaw = (json["expanded_mode"] as? String) ?? "duo"
        let rawEvents = (json["events"] as? [[String: Any]]) ?? []
        let rawIndicators = (json["month_indicators"] as? [String: [String]]) ?? [:]
        return NotchWidgetState(
            enabled: (json["enabled"] as? Bool) ?? true,
            expanded: (json["expanded"] as? Bool) ?? false,
            expandedMode: NotchWidgetExpandedMode(rawValue: modeRaw) ?? .duo,
            expandOnHover: (json["expand_on_hover"] as? Bool) ?? false,
            swipeGestures: (json["swipe_gestures"] as? Bool) ?? true,
            swipeToToggle: (json["swipe_to_toggle"] as? Bool) ?? true,
            swipeToDismiss: (json["swipe_to_dismiss"] as? Bool) ?? true,
            swipeToSkip: (json["swipe_to_skip"] as? Bool) ?? true,
            swipeToCycleActivity: (json["swipe_to_cycle_activity"] as? Bool) ?? true,
            naturalMovement: (json["natural_movement"] as? Bool) ?? true,
            haptics: (json["haptics"] as? Bool) ?? true,
            progressiveBlur: (json["progressive_blur"] as? Bool) ?? true,
            contrastOutline: (json["contrast_outline"] as? Bool) ?? true,
            notchAdjustedWidth: (json["notch_adjusted_width"] as? NSNumber)?.doubleValue ?? 0,
            notchAdjustedHeight: (json["notch_adjusted_height"] as? NSNumber)?.doubleValue ?? 0,
            forceSimulatedNotch: (json["force_simulated_notch"] as? Bool) ?? false,
            hideInFullscreen: (json["hide_in_fullscreen"] as? Bool) ?? true,
            hideWhileGaming: (json["hide_while_gaming"] as? Bool) ?? true,
            hideInMissionControl: (json["hide_in_mission_control"] as? Bool) ?? false,
            hideFromScreenCapture: (json["hide_from_screen_capture"] as? Bool) ?? false,
            nowPlayingEnabled: (json["now_playing_enabled"] as? Bool) ?? true,
            liveWaveform: (json["live_waveform"] as? Bool) ?? true,
            waveformStyle: (json["waveform_style"] as? String) ?? "artwork",
            disableCompactWaveform: (json["disable_compact_waveform"] as? Bool) ?? false,
            disableArtworkFlip: (json["disable_artwork_flip"] as? Bool) ?? false,
            hideMediaTitleExtras: (json["hide_media_title_extras"] as? Bool) ?? false,
            hideWhileSourceAppIsActive: (json["hide_while_source_app_is_active"] as? Bool) ?? false,
            titleBadge: (json["title_badge"] as? String) ?? "explicit",
            hudEnabled: (json["hud_enabled"] as? Bool) ?? true,
            hudProgressStyle: (json["hud_progress_style"] as? String) ?? "stylized",
            hudSpeed: (json["hud_speed"] as? String) ?? "smooth",
            hudShowPercentage: (json["hud_show_percentage"] as? Bool) ?? false,
            hudHideLabel: (json["hud_hide_label"] as? Bool) ?? false,
            hudEdgeStretch: (json["hud_edge_stretch"] as? Bool) ?? true,
            focusEnabled: (json["focus_enabled"] as? Bool) ?? true,
            focusReplacesWaveform: (json["focus_replaces_waveform"] as? Bool) ?? false,
            bluetooth3DModels: (json["bluetooth_3d_models"] as? Bool) ?? true,
            enableLockScreen: (json["enable_lock_screen"] as? Bool) ?? true,
            lockScreenStyle: (json["lock_screen_style"] as? String) ?? "glass",
            lockScreenShowVolume: (json["lock_screen_show_volume"] as? Bool) ?? true,
            lockScreenWeather: (json["lock_screen_weather"] as? Bool) ?? true,
            lockScreenCalendar: (json["lock_screen_calendar"] as? Bool) ?? true,
            lockScreenBattery: (json["lock_screen_battery"] as? Bool) ?? true,
            lockScreenFocus: (json["lock_screen_focus"] as? Bool) ?? true,
            lockScreenOnScreenSaver: (json["lock_screen_on_screen_saver"] as? Bool) ?? true,
            keepAwake: (json["keep_awake"] as? Bool) ?? false,
            calendarEnabled: (json["calendar_enabled"] as? Bool) ?? true,
            calendarAuthorized: (json["calendar_authorized"] as? Bool) ?? false,
            calendarApp: (json["calendar_app"] as? String) ?? "calendar",
            alwaysShowMonthView: (json["always_show_month_view"] as? Bool) ?? true,
            useCalendarColor: (json["use_calendar_color"] as? Bool) ?? true,
            useEventIndicators: (json["use_event_indicators"] as? Bool) ?? true,
            useColoredCalendarIndicator: (json["use_colored_calendar_indicator"] as? Bool) ?? true,
            showWeatherOnEmptyDay: (json["show_weather_on_empty_day"] as? Bool) ?? true,
            isScreenLocked: (json["is_screen_locked"] as? Bool) ?? false,
            isScreenSaver: (json["is_screen_saver"] as? Bool) ?? false,
            isGaming: (json["is_gaming"] as? Bool) ?? false,
            isMissionControl: (json["is_mission_control"] as? Bool) ?? false,
            currentVolume: (json["current_volume"] as? NSNumber)?.doubleValue ?? 0.65,
            media: NotchWidgetMediaState.from((json["media"] as? [String: Any]) ?? [:]),
            hud: NotchWidgetHUDState.from((json["hud"] as? [String: Any]) ?? [:]),
            peek: NotchWidgetPeekState.from((json["peek"] as? [String: Any]) ?? [:]),
            battery: NotchWidgetBatteryState.from((json["battery"] as? [String: Any]) ?? [:]),
            focus: NotchWidgetFocusState.from((json["focus"] as? [String: Any]) ?? [:]),
            weather: NotchWidgetWeatherState.from((json["weather"] as? [String: Any]) ?? [:]),
            events: rawEvents.compactMap(NotchWidgetCalendarEvent.from),
            monthIndicators: rawIndicators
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
    case hudEdgeLean(CGFloat)
    case peekReact
    case artworkPeekRead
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
