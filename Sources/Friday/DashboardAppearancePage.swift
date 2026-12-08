import AppKit
import FridayUI
import SwiftUI

struct AppearancePage: View {
    @AppStorage(GlassSettings.styleKey) private var styleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var clarity = GlassSettings.defaultClarity
    @AppStorage(FaceSettings.avatarKey) private var avatarRaw = EyeAvatar.classic.rawValue
    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @AppStorage(FaceSettings.moodKey) private var moodRaw = FaceMood.happy.rawValue
    @AppStorage(FaceSettings.hideDuringVideoKey) private var hideDuringVideo = true
    @AppStorage(FieldFace.enabledKey) private var besideFields = true
    @AppStorage(AgentZooLayout.followsScreenKey) private var agentsFollowScreen = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var eyeColor: EyeColor {
        EyeColor(rawValue: eyeColorRaw) ?? .white
    }

    private var mood: FaceMood {
        FaceMood(rawValue: moodRaw) ?? .happy
    }

    private var moodBinding: Binding<FaceMood> {
        Binding(
            get: { mood },
            set: {
                moodRaw = $0.rawValue
                FaceSettings.recordLocalChange(mood: $0)
                CloudContext.shared.pushPreferencesSoon()
            }
        )
    }

    private var selectedStyle: GlassStyle {
        GlassStyle(rawValue: styleRaw) ?? GlassSettings.defaultStyle
    }

    private var reduceTransparencyOn: Bool {
        reduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    private var effectiveStyle: GlassStyle {
        GlassSettings.effectiveStyle(selectedStyle, reduceTransparency: reduceTransparency)
    }

    private var styleBinding: Binding<GlassStyle> {
        Binding(
            get: { selectedStyle },
            set: { styleRaw = $0.rawValue }
        )
    }

    private var choices: [String] { [avatarRaw, eyeColorRaw, moodRaw, styleRaw, String(clarity)] }

    var body: some View {
        DashboardScroll {
            DashboardSection("Face") {
                HStack(spacing: FridayStyle.Space.sm) {
                    ForEach(EyeAvatar.allCases) { avatar in
                        avatarTile(avatar)
                    }
                }

                DashboardDivider()

                HStack {
                    Text("Eye color")
                        .font(.body)
                    Spacer()
                    HStack(spacing: 10) {
                        ForEach(EyeColor.allCases) { color in
                            colorSwatch(color)
                        }
                    }
                }

                DashboardDivider()

                HStack {
                    Text("Mood")
                        .font(.body)
                    Spacer()
                    Picker("Mood", selection: moodBinding) {
                        ForEach(FaceMood.allCases) { mood in
                            Text(mood.label).tag(mood)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)
                }

                DashboardDivider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hide during full-screen video")
                            .font(.body)
                        Text("While Friday is idle. Point at an edge or notch to bring the eyes back.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $hideDuringVideo).labelsHidden().toggleStyle(.switch)
                }

                DashboardDivider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Eyes beside chat fields")
                            .font(.body)
                        Text("Friday watches from the left of chat and email inputs and reacts to typing, editing and talking.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $besideFields).labelsHidden().toggleStyle(.switch)
                }

                DashboardDivider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sub-agents follow your screen")
                            .font(.body)
                        Text("The zoo and sub-agent heads move to the screen your pointer is on. Off: they stay on the screen you last dragged the zoo to.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $agentsFollowScreen).labelsHidden().toggleStyle(.switch)
                }
            }

            DashboardSection("Glass") {
                GlassPreviewSwatch(style: effectiveStyle, clarity: clarity, reduceTransparencyOn: reduceTransparencyOn)

                DashboardDivider()

                VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                    HStack {
                        Text("Style")
                            .font(.body)
                        Spacer()
                        Picker("Style", selection: styleBinding) {
                            ForEach(GlassStyle.allCases) { style in
                                Text(style.label).tag(style)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 260)
                    }

                    Text(selectedStyle.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                DashboardDivider()

                VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                    HStack {
                        Text("See-through")
                            .font(.body)
                        Spacer()
                        Text("\(Int(round(clarity * 100)))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: FridayStyle.Space.sm) {
                        Text("Opaque")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Slider(value: $clarity, in: 0...1)
                            .disabled(effectiveStyle == .solid)
                        Text("Clear")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .opacity(effectiveStyle == .solid ? 0.5 : 1)

                if reduceTransparencyOn {
                    DashboardDivider()
                    HStack(spacing: FridayStyle.Space.sm) {
                        Image(systemName: "accessibility")
                            .foregroundStyle(FridayStyle.statusWarn)
                        Text("Reduce Transparency is enabled in System Settings, so Friday uses Solid surfaces.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .onChange(of: choices) { _, _ in Onboarding.shared.noteGesture("appearance") }
    }
}

private extension AppearancePage {
    func avatarTile(_ avatar: EyeAvatar) -> some View {
        let selected = avatar.rawValue == avatarRaw
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            avatarRaw = avatar.rawValue
            FaceSettings.recordLocalChange(avatar: avatar)
            CloudContext.shared.pushPreferencesSoon()
        } label: {
            VStack(spacing: 6) {
                FridayFacePreview(avatar: avatar, color: eyeColor, mood: mood)
                    .frame(width: 64, height: 48)
                    .background(shape.fill(Color.black.opacity(0.88)))
                    .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.12), lineWidth: selected ? 2 : 1))
                Text(avatar.label)
                    .font(.caption)
                    .foregroundStyle(selected ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    func colorSwatch(_ color: EyeColor) -> some View {
        let selected = color == eyeColor
        return Button {
            eyeColorRaw = color.rawValue
            FaceSettings.recordLocalChange(color: color)
            CloudContext.shared.pushPreferencesSoon()
        } label: {
            Circle()
                .fill(color.color)
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .help(color.label)
    }
}

private struct GlassPreviewSwatch: View {
    let style: GlassStyle
    let clarity: Double
    let reduceTransparencyOn: Bool
    @AppStorage(FaceSettings.avatarKey) private var avatarRaw = EyeAvatar.classic.rawValue
    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @Environment(\.colorScheme) private var colorScheme

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(style, reduceTransparency: reduceTransparencyOn)
    }

    private var isLightGlass: Bool {
        isGlassActive && colorScheme == .light
    }

    private var primaryInk: Color {
        isLightGlass ? Color.black.opacity(0.90) : Color.white.opacity(0.95)
    }

    private var secondaryInk: Color {
        isLightGlass ? Color.black.opacity(0.62) : Color.white.opacity(0.68)
    }

    private var chipFill: Color {
        isLightGlass ? Color.black.opacity(0.08) : Color.white.opacity(0.11)
    }

    private var modeLabel: String {
        if reduceTransparencyOn {
            return "Solid · Reduce Transparency"
        }
        if style == .solid {
            return "Solid"
        }
        return "\(style.label) · \(Int(round(clarity * 100)))%"
    }

    var body: some View {
        ZStack {
            swatchBackdrop

            HStack(spacing: FridayStyle.Space.lg) {
                VStack(alignment: .leading, spacing: FridayStyle.Space.md) {
                    previewDrop
                    previewHoverBar
                }

                previewCard
            }
            .padding(FridayStyle.Space.lg)

            VStack {
                HStack {
                    Spacer()
                    Text(modeLabel)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.45)))
                }
                Spacer()
            }
            .padding(FridayStyle.Space.sm)
        }
        .frame(height: 174)
        .clipShape(RoundedRectangle(cornerRadius: FridayStyle.Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FridayStyle.Radius.lg, style: .continuous)
                .strokeBorder(FridayStyle.border, lineWidth: 1)
        )
    }

    private var swatchBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.14, green: 0.38, blue: 0.88),
                    Color(red: 0.62, green: 0.24, blue: 0.78),
                    Color(red: 0.96, green: 0.44, blue: 0.22),
                    Color(red: 0.98, green: 0.76, blue: 0.20),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(Color(red: 0.12, green: 0.84, blue: 0.66).opacity(0.75))
                .frame(width: 150, height: 150)
                .blur(radius: 16)
                .offset(x: -140, y: 55)

            Circle()
                .fill(Color(red: 1.0, green: 0.28, blue: 0.56).opacity(0.72))
                .frame(width: 140, height: 140)
                .blur(radius: 14)
                .offset(x: 130, y: -45)

            VStack(spacing: 14) {
                HStack(spacing: 18) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 96, height: 18)
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.yellow.opacity(0.42))
                        .frame(width: 68, height: 18)
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.cyan.opacity(0.45))
                        .frame(width: 112, height: 18)
                }
                HStack(spacing: 16) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.black.opacity(0.24))
                        .frame(width: 130, height: 16)
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(0.36))
                        .frame(width: 84, height: 16)
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.orange.opacity(0.48))
                        .frame(width: 72, height: 16)
                }
            }
            .rotationEffect(.degrees(-8))
        }
    }

    private var previewDrop: some View {
        let shape = Circle()
        return ZStack {
            FridayGlassSurface(
                shape: shape,
                style: style,
                clarity: clarity,
                fallbackFill: Color.black,
                fallbackBorder: Color.white.opacity(0.18),
                fallbackBorderWidth: 0.8
            )
            FridayFacePreview(
                avatar: EyeAvatar(rawValue: avatarRaw) ?? .classic,
                color: EyeColor(rawValue: eyeColorRaw) ?? .white
            )
        }
        .frame(width: 34, height: 34)
    }

    private var previewHoverBar: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let symbols = ["bubble.left.fill", "square.grid.2x2.fill"]
        return VStack(spacing: 3) {
            HStack(spacing: 5) {
                ForEach(symbols, id: \.self) { symbol in
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(chipFill)
                        .frame(width: 30, height: 26)
                        .overlay(
                            Image(systemName: symbol)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(symbol == "bubble.left.fill" ? FridayStyle.accent : primaryInk)
                        )
                }
            }
            Text("Chat")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(secondaryInk)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            FridayGlassSurface(
                shape: shape,
                style: style,
                clarity: clarity,
                fallbackFill: Color.black,
                fallbackBorder: Color.white.opacity(0.16),
                fallbackBorderWidth: 0.8
            )
        )
        .clipShape(shape)
    }

    private var previewCard: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(FridayStyle.accent)
                    .frame(width: 7, height: 7)
                Text("Friday")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryInk)
                Spacer()
                Text("2 left")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(secondaryInk)
            }

            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(chipFill)
                .frame(height: 24)
                .overlay(alignment: .leading) {
                    Text("Send the signed lease")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(primaryInk)
                        .padding(.horizontal, 8)
                        .lineLimit(1)
                }

            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(chipFill)
                .frame(height: 24)
                .overlay(alignment: .leading) {
                    Text("Review launch notes")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(secondaryInk)
                        .padding(.horizontal, 8)
                        .lineLimit(1)
                }
        }
        .padding(11)
        .frame(width: 196)
        .background(
            FridayGlassSurface(
                shape: shape,
                style: style,
                clarity: clarity,
                fallbackFill: Color(red: 0.06, green: 0.06, blue: 0.07),
                fallbackBorder: Color.white.opacity(0.16),
                fallbackBorderWidth: 0.85
            )
        )
        .clipShape(shape)
    }
}
