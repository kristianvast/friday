import Foundation
import SwiftUI

public enum FridayPreSignInStep: String, CaseIterable, Identifiable, Sendable {
    case whatIsFriday
    case whereFridayLives
    case fridayGetsLost
    case whereHeardAbout
    case pickLanguage
    case pickVoiceLanguage
    case openFriday
    case hatched
    case skillSelection
    case subagents
    case readyToStart

    public var id: String { rawValue }
    public var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

public enum FridayTutorialStep: String, CaseIterable, Identifiable, Sendable {
    case micCheck
    case speakerCheck
    case voiceHello
    case fridayInterview
    case drawDemo
    case drawHologram
    case drawToAsk
    case fridayDrive
    case textMode
    case emailDraft
    case dictation
    case editText
    case finale

    public var id: String { rawValue }
    public var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    public var shortLabel: String {
        switch self {
        case .micCheck: return "Mic"
        case .speakerCheck: return "Speaker"
        case .voiceHello: return "Voice"
        case .fridayInterview: return "Interview"
        case .drawDemo: return "Draw"
        case .drawHologram: return "Hologram"
        case .drawToAsk: return "Circle"
        case .fridayDrive: return "Drive"
        case .textMode: return "Text"
        case .emailDraft: return "Email"
        case .dictation: return "Dictate"
        case .editText: return "Edit"
        case .finale: return "Finale"
        }
    }
}

public struct FridayPermissionStepKind: Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let shortName: String
    public let explanation: String
    public let privacyLine: String
    public let actionTitle: String
    public let symbol: String
    public let settingsPane: String

    public static let microphone = Self(
        id: "microphone", title: "Let me hear you", shortName: "Mic",
        explanation: "The microphone powers push-to-talk, HUD follow-up voice, and handoff capture. Nothing stays hot in the background unless you explicitly start it.",
        privacyLine: "Only while you’re holding the shortcut.", actionTitle: "Allow Microphone",
        symbol: "mic.fill", settingsPane: "Privacy_Microphone"
    )
    public static let screenRecording = Self(
        id: "screen", title: "Let me see your screen", shortName: "Screen",
        explanation: "I look at your screen when you ask, so I can point at things and draw on it.",
        privacyLine: "I only see your screen when you press the hotkey.", actionTitle: "Grant Screen Recording",
        symbol: "rectangle.dashed.badge.record", settingsPane: "Privacy_ScreenCapture"
    )
    public static let accessibility = Self(
        id: "accessibility", title: "I need accessibility permissions.", shortName: "Accessibility",
        explanation: "Friday uses Accessibility to follow the focused app, attach to text inputs, and keep the companion feeling physically connected to your workflow.",
        privacyLine: "Needed for focus tracking and handoff, not background watching.", actionTitle: "Grant Accessibility",
        symbol: "figure.arms.open", settingsPane: "Privacy_Accessibility"
    )
    public static let friday: [Self] = [.microphone, .screenRecording, .accessibility]

    public var isFriday: Bool { Self.friday.contains(self) }

    /// A permission an installed extension names in its store listing (`permissions`); `app` is the display name for `automation:<bundle id>`.
    public static func declared(_ id: String, by name: String, app: String? = nil) -> Self? {
        switch id {
        case "system_audio":
            return Self(id: id, title: "Let \(name) hear your Mac’s sound", shortName: "Sound",
                        explanation: "\(name) uses the sound your Mac plays.", privacyLine: "Only what apps play, never your microphone.",
                        actionTitle: "Allow System Audio", symbol: "waveform", settingsPane: "Privacy_ScreenCapture")
        case "calendar":
            return Self(id: id, title: "Let \(name) read your calendar", shortName: "Calendar",
                        explanation: "\(name) shows your upcoming events.", privacyLine: "Read on this Mac only.",
                        actionTitle: "Allow Calendar", symbol: "calendar", settingsPane: "Privacy_Calendars")
        case "input_monitoring":
            return Self(id: id, title: "Let \(name) hear your keyboard", shortName: "Keys",
                        explanation: "\(name) reacts to the keys you press in any app.", privacyLine: "Keys stay on this Mac.",
                        actionTitle: "Allow Input Monitoring", symbol: "keyboard", settingsPane: "Privacy_ListenEvent")
        default:
            guard id.hasPrefix("automation:"), let app else { return nil }
            return Self(id: id, title: "Let \(name) control \(app)", shortName: app,
                        explanation: "\(name) sends commands to \(app) when you use it.", privacyLine: "Only \(app), nothing else.",
                        actionTitle: "Allow \(app)", symbol: "applescript", settingsPane: "Privacy_Automation")
        }
    }
}

public enum FridayModelPath: String, Sendable {
    case signIn, signInEmail, local, ownKey
}

public enum FridayNotchCardPhase: String, Equatable, Sendable {
    case signedOut
    case permissionIntro
    case permissionActive
    case ready
}

public enum FridayOnboardingStage: Equatable, Sendable {
    case preSignIn(FridayPreSignInStep)
    case notchPermissions
    case tourInvite
    case tutorial(FridayTutorialStep)
    case completed
}

public enum FridayJumpStep: String, CaseIterable, Identifiable, Sendable {
    case whatIsFriday
    case whereFridayLives
    case fridayGetsLost
    case whereHeardAbout
    case pickLanguage
    case pickVoiceLanguage
    case openFriday
    case hatched
    case skillSelection
    case subagents
    case readyToStart
    case notchPermissions
    case tourInvite
    case micCheck
    case speakerCheck
    case voiceHello
    case fridayInterview
    case drawDemo
    case drawHologram
    case drawToAsk
    case fridayDrive
    case textMode
    case emailDraft
    case dictation
    case editText
    case finale
    case skipWinBack
    case completed

    public init(_ stage: FridayOnboardingStage) {
        switch stage {
        case .preSignIn(let s): self = Self(rawValue: s.rawValue) ?? .whatIsFriday
        case .notchPermissions: self = .notchPermissions
        case .tourInvite: self = .tourInvite
        case .tutorial(let t): self = Self(rawValue: t.rawValue) ?? .micCheck
        case .completed: self = .completed
        }
    }

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .whatIsFriday: return "A1 Welcome"
        case .whereFridayLives: return "A2 Notch"
        case .fridayGetsLost: return "A3 Dock"
        case .whereHeardAbout: return "A4 Source"
        case .pickLanguage: return "A5 App Lang"
        case .pickVoiceLanguage: return "A6 Voice Lang"
        case .openFriday: return "A7 Color"
        case .hatched: return "A8 Hatch+Voice"
        case .skillSelection: return "A9 Skills"
        case .subagents: return "A10 Friday Chat"
        case .readyToStart: return "A11 Sign In"
        case .notchPermissions: return "B Permissions"
        case .tourInvite: return "D Tour Invite"
        case .micCheck: return "E1 Mic"
        case .speakerCheck: return "E2 Speaker"
        case .voiceHello: return "E3 Hello"
        case .fridayInterview: return "E4 Interview"
        case .drawDemo: return "E5 Draw"
        case .drawHologram: return "E5b Hologram"
        case .drawToAsk: return "E6 Circle"
        case .fridayDrive: return "E7 Drive"
        case .textMode: return "E8 Text Mode"
        case .emailDraft: return "E9 Email"
        case .dictation: return "E10 Dictate"
        case .editText: return "E11 Edit"
        case .finale: return "E12 Finale"
        case .skipWinBack: return "F Win-Back"
        case .completed: return "Done"
        }
    }

    public static var screenshotMatrix: [FridayJumpStep] { allCases }
}

public enum FridayDiscoveryChannel: String, CaseIterable, Identifiable, Sendable {
    case instagramAd, instagram, youtubeAd, youtube, tiktok, xAd, x, linkedin, reddit, chatgpt, claude, google, friend, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .instagramAd: return "Instagram Ad"
        case .instagram: return "Instagram"
        case .youtubeAd: return "YouTube Ad"
        case .youtube: return "YouTube"
        case .tiktok: return "TikTok"
        case .xAd: return "X Ad"
        case .x: return "X"
        case .linkedin: return "LinkedIn"
        case .reddit: return "Reddit"
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude"
        case .google: return "Google"
        case .friend: return "A friend"
        case .other: return "Other"
        }
    }

    public var assetName: String? {
        switch self {
        case .instagramAd, .instagram: return "instagram-logo"
        case .youtubeAd, .youtube: return "youtube-logo"
        case .tiktok: return "tiktok-logo"
        case .xAd, .x: return "x-logo"
        case .linkedin: return "linkedin-logo"
        case .reddit: return "reddit-logo"
        case .chatgpt: return "chatgpt-logo"
        case .claude: return "claude-logo"
        case .google: return "google-logo"
        case .friend, .other: return nil
        }
    }

    public var fallbackSymbol: String {
        switch self {
        case .instagramAd, .instagram: return "camera"
        case .youtubeAd, .youtube: return "play.rectangle.fill"
        case .tiktok: return "music.note"
        case .xAd, .x: return "xmark"
        case .linkedin: return "briefcase.fill"
        case .reddit: return "bubble.left.and.bubble.right.fill"
        case .chatgpt: return "sparkles"
        case .claude: return "sun.max.fill"
        case .google: return "magnifyingglass"
        case .friend: return "person.2.fill"
        case .other: return "ellipsis.circle"
        }
    }
}

public struct FridayAppLanguage: Identifiable, Codable, Equatable, Sendable {
    public let code: String
    public let native: String
    public let english: String
    public let rtl: Bool
    public let voice: String?
    public var id: String { code }
}

public enum FridayVoicePickerVariant: String, CaseIterable, Identifiable, Sendable {
    case slider, checklist
    public var id: String { rawValue }
}

public struct FridayVoiceOption: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let trait: String
    public let blurb: String

    public var previewURL: URL? {
        Bundle.module.url(forResource: id.lowercased(), withExtension: "m4a", subdirectory: "VoicePreviews")
    }
}

public enum FridayOnboardingInstall: String, CaseIterable, Sendable {
    case fridayChat = "friday-agents"
    case notch = "friday-notch"
    case line = "friday-line"

    public var title: String {
        switch self {
        case .fridayChat: return "Friday Chat & sub-agents"
        case .notch: return "Friday Notch"
        case .line: return "Friday Line"
        }
    }

    public var subtitle: String {
        switch self {
        case .fridayChat: return "Coding agents Friday hands jobs to"
        case .notch: return "Music, volume and calendar in the notch"
        case .line: return "Screenshots and copies on a line up top"
        }
    }
}

public struct FridayHermesSkill: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let subtitle: String
    public let category: String
    public let assetName: String?
    public let fallbackSymbol: String
    public let preselected: Bool
}

public struct FridayInterviewLine: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let fromFriday: Bool
    public var text: String

    public init(id: UUID = UUID(), fromFriday: Bool, text: String) {
        self.id = id
        self.fromFriday = fromFriday
        self.text = text
    }
}

public enum FridayOnboardingCatalog {
    public static let liveLanguageCodes: [String] = [
        "en", "af", "ak", "sq", "am", "ar", "hy", "as", "az", "eu", "be",
        "bn", "bs", "bg", "my", "ca", "ceb", "zh-Hans", "zh-Hant", "hr", "cs", "da",
        "nl", "et", "fo", "fil", "fi", "fr", "gl", "ka", "de", "el", "gu",
        "ha", "he", "hi", "hu", "is", "id", "ga", "it", "ja", "kn", "kk",
        "km", "rw", "ko", "ku", "ky", "lo", "lv", "lt", "mk", "ms", "ml",
        "mt", "mi", "mr", "mn", "ne", "no", "or", "om", "ps", "fa", "pl",
        "pt-BR", "pt-PT", "pa", "qu", "ro", "rm", "ru", "sr", "sd", "si", "sk",
        "sl", "so", "st", "es", "sw", "sv", "tg", "ta", "te", "th", "tn",
        "tr", "tk", "uk", "ur", "uz", "vi", "cy", "fy", "wo", "yo", "zu",
    ]

    public static let languages: [FridayAppLanguage] = liveLanguageCodes.map { code in
        let english = Locale(identifier: "en").localizedString(forIdentifier: code) ?? code
        let native = Locale(identifier: code).localizedString(forIdentifier: code) ?? english
        return FridayAppLanguage(
            code: code,
            native: native.prefix(1).uppercased() + native.dropFirst(),
            english: english,
            rtl: Locale.Language(identifier: code).characterDirection == .rightToLeft,
            voice: code == "en" ? nil : code
        )
    }

    public static let voices: [FridayVoiceOption] = [
        FridayVoiceOption(id: "Aoede", name: "Aoede", trait: "Warm default", blurb: "Warm, clear, and easy to listen to."),
        FridayVoiceOption(id: "Kore", name: "Kore", trait: "Crisp", blurb: "Clean edges, direct pacing, and steady clarity."),
        FridayVoiceOption(id: "Leda", name: "Leda", trait: "Light & bright", blurb: "Light and expressive; keeps things moving."),
        FridayVoiceOption(id: "Puck", name: "Puck", trait: "Lively", blurb: "Upbeat and quick on its feet; great for momentum."),
        FridayVoiceOption(id: "Charon", name: "Charon", trait: "Calm & even", blurb: "Even-keeled and composed; grounded delivery."),
        FridayVoiceOption(id: "Fenrir", name: "Fenrir", trait: "Deep & steady", blurb: "Measured and resonant; clear and unhurried."),
    ]

    public static let skills: [FridayHermesSkill] = [
        FridayHermesSkill(id: "apple-notes", displayName: "Apple Notes", subtitle: "Create, search, and edit Mac notes", category: "Productivity", assetName: "apple-notes-logo", fallbackSymbol: "note.text", preselected: true),
        FridayHermesSkill(id: "apple-reminders", displayName: "Apple Reminders", subtitle: "Add, list, and complete reminders", category: "Productivity", assetName: "apple-reminders-logo", fallbackSymbol: "checklist", preselected: true),
        FridayHermesSkill(id: "obsidian", displayName: "Obsidian", subtitle: "Read, search, and edit vault notes", category: "Productivity", assetName: "obsidian-logo", fallbackSymbol: "diamond.fill", preselected: false),
        FridayHermesSkill(id: "claude-code", displayName: "Claude Code", subtitle: "Its sessions show up in Friday", category: "Developer", assetName: "claude-logo", fallbackSymbol: "terminal.fill", preselected: true),
        FridayHermesSkill(id: "codex", displayName: "Codex", subtitle: "Delegate coding to Codex CLI", category: "Developer", assetName: "openai-logo", fallbackSymbol: "chevron.left.forwardslash.chevron.right", preselected: false),
        FridayHermesSkill(id: "github", displayName: "GitHub", subtitle: "PRs, reviews, issues, repos and CI", category: "Developer", assetName: "github-logo", fallbackSymbol: "arrow.triangle.pull", preselected: true),
        FridayHermesSkill(id: "blender", displayName: "Blender", subtitle: "3D geometry, materials, and rigging", category: "Creative", assetName: nil, fallbackSymbol: "cube.transparent", preselected: false),
        FridayHermesSkill(id: "imessage", displayName: "iMessage", subtitle: "Send and receive Messages on Mac", category: "Communication", assetName: "imessage-logo", fallbackSymbol: "message.fill", preselected: true),
        FridayHermesSkill(id: "maps", displayName: "Maps", subtitle: "Geocode, POIs, routes, and timezones", category: "Communication", assetName: nil, fallbackSymbol: "map.fill", preselected: false),
        FridayHermesSkill(id: "spotify", displayName: "Spotify", subtitle: "Play, search, queue, and playlists", category: "Media", assetName: "spotify-logo", fallbackSymbol: "music.note.list", preselected: true),
    ]

    public static let skipPills: [String] = [
        "Explain what's on my screen",
        "Show me a heart in 3D",
        "Please write a reply to this email",
        "Build me a simple landing page for my idea",
    ]
}
