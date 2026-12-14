import CoreGraphics
import SwiftUI

struct IslandPalette {
    let isLight: Bool
    let surfaceRow: Color
    let surfaceRowHover: Color
    let surfaceRowDone: Color
    let surfaceButton: Color
    let surfaceButtonHover: Color
    let rimNeutral: Color
    let rimSubtle: Color
    let divider: Color
    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color
    let accentSystem: Color
    let accentSystemLight: Color
    let accentThinking: Color
    let accentVoice: Color
    let accentError: Color
    let accentErrorLight: Color
    let accentConnect: Color
    let accentNudge: Color
    let accentSuccess: Color
    let accentMuted: Color
    let spinnerTrack: Color
    let nudgeStroke: Color

    static let dark = IslandPalette(
        isLight: false,
        surfaceRow: IslandTheme.Colors.surfaceRow,
        surfaceRowHover: IslandTheme.Colors.surfaceRowHover,
        surfaceRowDone: IslandTheme.Colors.surfaceRowDone,
        surfaceButton: IslandTheme.Colors.surfaceButton,
        surfaceButtonHover: IslandTheme.Colors.surfaceButtonHover,
        rimNeutral: IslandTheme.Colors.rimNeutral,
        rimSubtle: IslandTheme.Colors.rimSubtle,
        divider: IslandTheme.Colors.divider,
        textPrimary: IslandTheme.Colors.textPrimary,
        textSecondary: Color.white.opacity(0.76),
        textMuted: Color.white.opacity(0.62),
        accentSystem: IslandTheme.Colors.accentSystem,
        accentSystemLight: IslandTheme.Colors.accentSystemLight,
        accentThinking: IslandTheme.Colors.accentThinking,
        accentVoice: IslandTheme.Colors.accentVoice,
        accentError: IslandTheme.Colors.accentError,
        accentErrorLight: IslandTheme.Colors.accentErrorLight,
        accentConnect: IslandTheme.Colors.accentConnect,
        accentNudge: IslandTheme.Colors.accentNudge,
        accentSuccess: IslandTheme.Colors.accentSuccess,
        accentMuted: IslandTheme.Colors.accentMuted,
        spinnerTrack: Color.white.opacity(0.14),
        nudgeStroke: Color.black.opacity(0.85)
    )

    static let light = IslandPalette(
        isLight: true,
        surfaceRow: Color.black.opacity(0.06),
        surfaceRowHover: Color.black.opacity(0.12),
        surfaceRowDone: Color.black.opacity(0.03),
        surfaceButton: Color.black.opacity(0.09),
        surfaceButtonHover: Color.black.opacity(0.15),
        rimNeutral: Color.black.opacity(0.22),
        rimSubtle: Color.black.opacity(0.10),
        divider: Color.black.opacity(0.12),
        textPrimary: Color.black.opacity(0.92),
        textSecondary: Color.black.opacity(0.70),
        textMuted: Color.black.opacity(0.56),
        accentSystem: Color(red: 0.0, green: 0.48, blue: 0.84),
        accentSystemLight: Color(red: 0.06, green: 0.56, blue: 0.90),
        accentThinking: Color(red: 0.32, green: 0.35, blue: 0.84),
        accentVoice: Color(red: 0.82, green: 0.48, blue: 0.0),
        accentError: Color(red: 0.82, green: 0.14, blue: 0.22),
        accentErrorLight: Color(red: 0.86, green: 0.18, blue: 0.26),
        accentConnect: Color(red: 0.14, green: 0.46, blue: 0.78),
        accentNudge: Color(red: 0.92, green: 0.42, blue: 0.05),
        accentSuccess: Color(red: 0.10, green: 0.58, blue: 0.28),
        accentMuted: Color.black.opacity(0.45),
        spinnerTrack: Color.black.opacity(0.14),
        nudgeStroke: Color.white.opacity(0.85)
    )

    static func resolve(colorScheme: ColorScheme, glassActive: Bool) -> IslandPalette {
        (glassActive && colorScheme == .light) ? .light : .dark
    }

    func accent(for phase: AgentPhase, micClosed: Bool = false) -> Color {
        switch phase {
        case .idle: return .clear
        case .connecting: return accentConnect
        case .listening: return micClosed ? accentMuted : accentSystem
        case .thinking: return accentThinking
        case .speaking: return accentVoice
        case .acting: return accentSystem
        case .error: return accentError
        }
    }
}

enum IslandTheme {
    enum Colors {
        static let surface = Color.black
        static let surfaceRow = Color.white.opacity(0.05)
        static let surfaceRowHover = Color.white.opacity(0.11)
        static let surfaceRowDone = Color.white.opacity(0.025)
        static let surfaceButton = Color.white.opacity(0.14)
        static let surfaceButtonHover = Color.white.opacity(0.22)

        static let rimNeutral = Color.white.opacity(0.16)
        static let rimSubtle = Color.white.opacity(0.08)
        static let divider = Color.white.opacity(0.09)

        static let textPrimary = Color.white.opacity(0.96)
        static let textSecondary = Color.white.opacity(0.68)
        static let textMuted = Color.white.opacity(0.46)

        static let accentSystem = Color(red: 0.22, green: 0.74, blue: 0.97)
        static let accentSystemLight = Color(red: 0.56, green: 0.87, blue: 1.0)
        static let accentThinking = Color(red: 0.51, green: 0.55, blue: 0.98)
        static let accentVoice = Color(red: 0.98, green: 0.75, blue: 0.19)
        static let accentError = Color(red: 0.96, green: 0.28, blue: 0.36)
        static let accentErrorLight = Color(red: 1.0, green: 0.56, blue: 0.60)
        static let accentConnect = Color(red: 0.70, green: 0.88, blue: 1.0)
        static let accentNudge = Color(red: 1.0, green: 0.54, blue: 0.16)
        static let accentSuccess = Color(red: 0.25, green: 0.84, blue: 0.48)
        static let accentMuted = Color.white.opacity(0.52)

        static let hoverIcon = Color.white.opacity(0.88)
        static let hoverIconFill = Color.white.opacity(0.16)
        static let tooltipFill = Color(red: 0x18 / 255.0, green: 0x18 / 255.0, blue: 0x1a / 255.0).opacity(0.94)
        static let tooltipBorder = Color.white.opacity(0.14)
        static let tooltipText = Color.white.opacity(0.94)

        static let composerPlaceholder = Color.white.opacity(0.42)
        static let composerActionIcon = Color.white.opacity(0.50)
        static let composerActionHoverFill = Color.white.opacity(0.12)
        static let composerSendIdleFill = Color.white.opacity(0.14)
        static let composerSendReadyInk = Color.black

        static let bubbleGlassDarkSolid = Color(red: 0x28 / 255.0, green: 0x28 / 255.0, blue: 0x2c / 255.0)
        static let bubbleGlassDarkText = Color.white.opacity(0.95)
        static let bubbleGlassDarkRim = Color.white.opacity(0.28)
        static let bubbleGlassLightSolid = Color(red: 0xfa / 255.0, green: 0xfa / 255.0, blue: 0xfc / 255.0)
        static let bubbleGlassLightText = Color(red: 0x12 / 255.0, green: 0x12 / 255.0, blue: 0x14 / 255.0)
        static let bubbleGlassLightRim = Color.white.opacity(0.85)
        static let bubbleUserDarkInk = Color(red: 0.03, green: 0.10, blue: 0.16)
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let tooltipV: CGFloat = 3
        static let tooltipH: CGFloat = 8
        static let chatRowGap: CGFloat = 14
        static let bubbleStackOffset: CGFloat = 10
    }

    enum Radius {
        static let row: CGFloat = 10
        static let button: CGFloat = 8
        static let tooltip: CGFloat = 6
        static let composer: CGFloat = 22
        static let bubble: CGFloat = 19
        static let bubbleTail: CGFloat = 7
        static let chatSheet: CGFloat = 22
    }

    enum Size {
        static let hoverButton: CGFloat = 24
        static let hoverIconGlyph: CGFloat = 15
        static let hoverIconStep: CGFloat = 26
        static let hoverWingWidth: CGFloat = 76
        static let composerMinHeight: CGFloat = 48
        static let composerButton: CGFloat = 28
        static let nudgeDot: CGFloat = 8
        static let agentHomeMinWidth: CGFloat = 340
        static let agentHomePreferredWidth: CGFloat = 416
        static let agentHomeMinBodyHeight: CGFloat = 156
        static let agentHomeMaxBodyHeight: CGFloat = 488
    }

    enum Typography {
        static let wingLabel = Font.system(size: 10.5, weight: .semibold, design: .rounded)
        static let tooltip = Font.system(size: 11, weight: .regular)
        static let composerInput = Font.system(size: 14, weight: .regular)
        static let bubbleText = Font.system(size: 13, weight: .regular)
        static let panelTitle = Font.system(size: 13, weight: .semibold, design: .rounded)
        static let rowTitle = Font.system(size: 12.5, weight: .semibold, design: .rounded)
        static let rowDetail = Font.system(size: 11, weight: .regular, design: .default)
        static let actionButton = Font.system(size: 11, weight: .semibold, design: .rounded)
        static let badge = Font.system(size: 10, weight: .bold, design: .rounded).monospacedDigit()
    }

    enum Motion {
        static let hoverOpenDelay: TimeInterval = 0.35
        static let hoverCloseDelay: TimeInterval = 0.26
        static let tooltipDelay: TimeInterval = 0.45
        static let hoverIconFadeInDelay: TimeInterval = 0.09
        static let hoverIconFadeIn: TimeInterval = 0.22
        static let hoverIconFadeOut: TimeInterval = 0.14
        static let contentRevealDelay: TimeInterval = 0.09
        static let contentFadeIn: TimeInterval = 0.26
        static let contentBlurIn: TimeInterval = 0.32
        static let contentExit: TimeInterval = 0.11
        static let bubbleEnterStagger: TimeInterval = 0.028
        static let bubbleExitStagger: TimeInterval = 0.032

        static let hoverSpring = Animation.spring(duration: 0.5, bounce: 0.15)
        static let composeOpenSpring = Animation.spring(duration: 0.5, bounce: 0.18)
        static let composeCloseSpring = Animation.spring(duration: 0.42, bounce: 0.0)
        static let bubbleMoveSpring = Animation.spring(duration: 0.5, bounce: 0.12)
        static let bubbleExitCurve = Animation.timingCurve(0.32, 0.0, 0.67, 0.0, duration: 0.34)
        static let reducedMotion = Animation.spring(duration: 0.22, bounce: 0.0)
    }
}

public enum FridayChatColors {
    public static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? IslandTheme.Colors.accentSystem : IslandPalette.light.accentSystem
    }

    public static func userInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? IslandTheme.Colors.bubbleUserDarkInk : .white
    }
}
