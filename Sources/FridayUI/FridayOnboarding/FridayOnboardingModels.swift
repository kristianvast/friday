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

public enum FridayPermissionStepKind: String, CaseIterable, Identifiable, Sendable {
    case microphone
    case screenRecording
    case accessibility

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .microphone: return "Let me hear you"
        case .screenRecording: return "Let me see your screen"
        case .accessibility: return "I need accessibility permissions."
        }
    }

    public var shortName: String {
        switch self {
        case .microphone: return "Mic"
        case .screenRecording: return "Screen"
        case .accessibility: return "Accessibility"
        }
    }

    public var explanation: String {
        switch self {
        case .microphone:
            return "The microphone powers push-to-talk, HUD follow-up voice, and handoff capture. Nothing stays hot in the background unless you explicitly start it."
        case .screenRecording:
            return "I look at your screen when you ask, so I can point at things and draw on it."
        case .accessibility:
            return "Friday uses Accessibility to follow the focused app, attach to text inputs, and keep the companion feeling physically connected to your workflow."
        }
    }

    public var privacyLine: String {
        switch self {
        case .microphone: return "Only while you’re holding the shortcut."
        case .screenRecording: return "I only see your screen when you press the hotkey."
        case .accessibility: return "Needed for focus tracking and handoff, not background watching."
        }
    }

    public var actionTitle: String {
        switch self {
        case .microphone: return "Allow Microphone"
        case .screenRecording: return "Grant Screen Recording"
        case .accessibility: return "Grant Accessibility"
        }
    }
}

public enum FridayModelPath: String, Sendable {
    case signIn, local, ownKey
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
        FridayHermesSkill(id: "google-workspace", displayName: "Google Workspace", subtitle: "Gmail, Calendar, Drive, Docs & Sheets", category: "Productivity", assetName: "gmail-logo", fallbackSymbol: "envelope.fill", preselected: true),
        FridayHermesSkill(id: "apple-notes", displayName: "Apple Notes", subtitle: "Create, search, and edit Mac notes", category: "Productivity", assetName: "apple-notes-logo", fallbackSymbol: "note.text", preselected: true),
        FridayHermesSkill(id: "apple-reminders", displayName: "Apple Reminders", subtitle: "Add, list, and complete reminders", category: "Productivity", assetName: "apple-reminders-logo", fallbackSymbol: "checklist", preselected: true),
        FridayHermesSkill(id: "notion", displayName: "Notion", subtitle: "Pages, databases, blocks, and search", category: "Productivity", assetName: "notion-logo", fallbackSymbol: "doc.richtext", preselected: true),
        FridayHermesSkill(id: "obsidian", displayName: "Obsidian", subtitle: "Read, search, and edit vault notes", category: "Productivity", assetName: "obsidian-logo", fallbackSymbol: "diamond.fill", preselected: false),
        FridayHermesSkill(id: "airtable", displayName: "Airtable", subtitle: "Records CRUD, filters, and upserts", category: "Productivity", assetName: "airtable-logo", fallbackSymbol: "tablecells", preselected: false),
        FridayHermesSkill(id: "ocr-and-documents", displayName: "OCR & Documents", subtitle: "Extract text from PDFs and scans", category: "Productivity", assetName: nil, fallbackSymbol: "doc.text.viewfinder", preselected: true),
        FridayHermesSkill(id: "powerpoint", displayName: "PowerPoint", subtitle: "Create, read, and edit .pptx decks", category: "Productivity", assetName: "powerpoint-logo", fallbackSymbol: "rectangle.on.rectangle", preselected: false),
        FridayHermesSkill(id: "claude-code", displayName: "Claude Code", subtitle: "Its sessions show up in Friday", category: "Developer", assetName: "claude-logo", fallbackSymbol: "terminal.fill", preselected: true),
        FridayHermesSkill(id: "codex", displayName: "Codex", subtitle: "Delegate coding to Codex CLI", category: "Developer", assetName: "openai-logo", fallbackSymbol: "chevron.left.forwardslash.chevron.right", preselected: false),
        FridayHermesSkill(id: "linear", displayName: "Linear", subtitle: "Manage issues, projects, and teams", category: "Developer", assetName: "linear-logo", fallbackSymbol: "line.3.horizontal.decrease.circle", preselected: true),
        FridayHermesSkill(id: "github-pr-workflow", displayName: "GitHub PR Workflow", subtitle: "Branches, commits, PRs, CI, merges", category: "Developer", assetName: "github-logo", fallbackSymbol: "arrow.triangle.pull", preselected: true),
        FridayHermesSkill(id: "github-code-review", displayName: "GitHub Code Review", subtitle: "Review diffs and inline PR comments", category: "Developer", assetName: "github-logo", fallbackSymbol: "checkmark.seal", preselected: false),
        FridayHermesSkill(id: "github-issues", displayName: "GitHub Issues", subtitle: "Create, triage, label, assign issues", category: "Developer", assetName: "github-logo", fallbackSymbol: "exclamationmark.circle", preselected: false),
        FridayHermesSkill(id: "github-repo-management", displayName: "GitHub Repos", subtitle: "Clone, fork, remotes, and releases", category: "Developer", assetName: "github-logo", fallbackSymbol: "folder.badge.gearshape", preselected: false),
        FridayHermesSkill(id: "github-auth", displayName: "GitHub Auth", subtitle: "HTTPS tokens, SSH keys, gh login", category: "Developer", assetName: "github-logo", fallbackSymbol: "key.fill", preselected: false),
        FridayHermesSkill(id: "claude-design", displayName: "Claude Design", subtitle: "HTML prototypes, decks, and landings", category: "Creative", assetName: "claude-logo", fallbackSymbol: "paintbrush.pointed.fill", preselected: false),
        FridayHermesSkill(id: "excalidraw", displayName: "Excalidraw", subtitle: "Hand-drawn architecture diagrams", category: "Creative", assetName: "excalidraw-logo", fallbackSymbol: "scribble.variable", preselected: true),
        FridayHermesSkill(id: "blender", displayName: "Blender", subtitle: "3D geometry, materials, and rigging", category: "Creative", assetName: nil, fallbackSymbol: "cube.transparent", preselected: false),
        FridayHermesSkill(id: "imessage", displayName: "iMessage", subtitle: "Send and receive Messages on Mac", category: "Communication", assetName: "imessage-logo", fallbackSymbol: "message.fill", preselected: true),
        FridayHermesSkill(id: "findmy", displayName: "Find My", subtitle: "Track Apple devices and AirTags", category: "Communication", assetName: "findmy-logo", fallbackSymbol: "location.circle.fill", preselected: false),
        FridayHermesSkill(id: "maps", displayName: "Maps", subtitle: "Geocode, POIs, routes, and timezones", category: "Communication", assetName: nil, fallbackSymbol: "map.fill", preselected: false),
        FridayHermesSkill(id: "spotify", displayName: "Spotify", subtitle: "Play, search, queue, and playlists", category: "Media", assetName: "spotify-logo", fallbackSymbol: "music.note.list", preselected: true),
        FridayHermesSkill(id: "youtube-content", displayName: "YouTube", subtitle: "Transcripts to summaries and blogs", category: "Media", assetName: "youtube-logo", fallbackSymbol: "play.tv.fill", preselected: false),
        FridayHermesSkill(id: "polymarket", displayName: "Polymarket", subtitle: "Markets, prices, and orderbooks", category: "Media", assetName: "polymarket-logo", fallbackSymbol: "chart.line.uptrend.xyaxis", preselected: false),
    ]

    public static let skipPills: [String] = [
        "Explain what's on my screen",
        "Show me a heart in 3D",
        "Please write a reply to this email",
        "Build me a simple landing page for my idea",
    ]
}
