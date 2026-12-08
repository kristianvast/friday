import AppKit
import FridayChat
import SwiftUI

final class NotchWidgetArtworkCache {
    static let shared = NotchWidgetArtworkCache()
    private let lock = NSLock()
    private var lastKey: String = ""
    private var lastImage: NSImage?

    func image(for base64: String) -> NSImage? {
        guard !base64.isEmpty else { return nil }
        lock.lock()
        if base64 == lastKey, let cached = lastImage {
            lock.unlock()
            return cached
        }
        lock.unlock()
        guard let data = Data(base64Encoded: base64), let img = NSImage(data: data) else { return nil }
        lock.lock()
        lastKey = base64
        lastImage = img
        lock.unlock()
        return img
    }
}

struct NotchWidgetArtworkView: View {
    let media: NotchWidgetMediaState
    let size: CGFloat
    let cornerRadius: CGFloat
    let showGlow: Bool
    var showAppBadge: Bool = false
    var allowFlip: Bool = true
    var reduceMotion: Bool = false

    @State private var flipAngle: Double = 0

    var body: some View {
        let primary = Color(notchWidgetHex: media.artworkColorHex)
        let secondary = Color(notchWidgetHex: media.artworkSecondaryHex)
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let nsImage = NotchWidgetArtworkCache.shared.image(for: media.artworkBase64) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [primary.opacity(0.95), secondary.opacity(0.86)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: size, height: size)
                        .overlay(
                            Image(systemName: media.active ? "music.note" : "waveform")
                                .font(.system(size: size * 0.40, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.94))
                        )
                }
            }
            .background {
                if showGlow {
                    RoundedRectangle(cornerRadius: cornerRadius + 2, style: .continuous)
                        .fill(primary.opacity(media.isPlaying ? 0.46 : 0.18))
                        .frame(width: size + 6, height: size + 6)
                        .blur(radius: 11)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
                    .frame(width: size, height: size)
            )
            .rotation3DEffect(.degrees(flipAngle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)

            if showAppBadge && !media.bundleID.isEmpty {
                NotchWidgetAppBadge(bundleID: media.bundleID, size: max(16, size * 0.30))
                    .offset(x: 4, y: 4)
            }
        }
        .scaleEffect(media.isPlaying ? 1.0 : 0.88)
        .opacity(media.isPlaying ? 1.0 : 0.72)
        .animation(reduceMotion ? .linear(duration: 0.1) : .spring(duration: 0.42, bounce: 0.22), value: media.isPlaying)
        .onChange(of: media.artworkFlipCount) { _, _ in
            guard allowFlip && !reduceMotion else { return }
            withAnimation(.spring(duration: 0.48, bounce: 0.24)) {
                flipAngle += 360
            }
        }
    }
}

struct NotchWidgetWaveformView: View {
    let levels: [Double]
    let playing: Bool
    let style: String
    let primaryHex: String
    let secondaryHex: String
    let height: CGFloat
    let barWidth: CGFloat
    let spacing: CGFloat
    let reduceMotion: Bool

    var body: some View {
        let primary = Color(notchWidgetHex: primaryHex)
        let secondary = Color(notchWidgetHex: secondaryHex)
        HStack(alignment: .center, spacing: spacing) {
            ForEach(Array(levels.prefix(5).enumerated()), id: \.offset) { idx, level in
                let clamped = playing ? max(0.18, min(1.0, level)) : 0.16
                let barH = max(barWidth, height * clamped)
                Capsule(style: .continuous)
                    .fill(barFill(index: idx, primary: primary, secondary: secondary))
                    .frame(width: barWidth, height: barH)
                    .animation(reduceMotion ? .linear(duration: 0.08) : .spring(duration: 0.20, bounce: 0.18), value: clamped)
            }
        }
        .frame(height: height)
    }

    private func barFill(index: Int, primary: Color, secondary: Color) -> AnyShapeStyle {
        switch style {
        case "mono":
            return AnyShapeStyle(Color.white.opacity(playing ? 0.90 : 0.42))
        case "color":
            return AnyShapeStyle(NotchWidgetPalette.teal)
        case "gradient":
            return AnyShapeStyle(
                LinearGradient(colors: [primary, secondary], startPoint: .bottom, endPoint: .top)
            )
        default:
            return AnyShapeStyle(index.isMultiple(of: 2) ? primary : primary.opacity(0.82))
        }
    }
}

struct NotchWidgetInteractiveCompactWaveform: View {
    let notchWidget: NotchWidgetState
    let reduceMotion: Bool
    let onTogglePlay: () -> Void

    @State private var hovering = false

    var body: some View {
        ZStack {
            NotchWidgetWaveformView(
                levels: notchWidget.media.waveform,
                playing: notchWidget.media.isPlaying,
                style: notchWidget.waveformStyle,
                primaryHex: notchWidget.media.artworkColorHex,
                secondaryHex: notchWidget.media.artworkSecondaryHex,
                height: 14,
                barWidth: 2.3,
                spacing: 1.8,
                reduceMotion: reduceMotion
            )
            .scaleEffect(hovering ? 1.25 : 1.0)
            .blur(radius: hovering ? 3.2 : 0)
            .saturation(hovering ? 1.5 : 1.0)
            .brightness(hovering ? 0.12 : 0)

            Image(systemName: notchWidget.media.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(NotchWidgetPalette.stoneBrighter)
                .scaleEffect(hovering ? 1.0 : 0.3)
                .blur(radius: hovering ? 0 : 3)
                .opacity(hovering ? 1 : 0)
        }
        .frame(width: 26, height: 22)
        .contentShape(Rectangle())
        .animation(reduceMotion ? .linear(duration: 0.08) : .spring(duration: 0.28, bounce: 0.2), value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture { onTogglePlay() }
    }
}

struct NotchWidgetHUDContent<FaceContent: View>: View {
    let notchWidget: NotchWidgetState
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let earRadius: CGFloat
    let dropWidth: CGFloat
    let showsFridayEyes: Bool
    let reduceMotion: Bool
    let faceView: () -> FaceContent

    var body: some View {
        let hud = notchWidget.hud
        let bodyW = max(0, dropWidth - earRadius * 2)
        let wingW = max(0, (bodyW - notchWidth) * 0.5)
        let pct = Int((hud.muted ? 0 : hud.value * 100).rounded())
        let stretchShift: CGFloat = (notchWidget.hudEdgeStretch && !reduceMotion) ? CGFloat(hud.edgeDirection) * CGFloat(hud.edgeStretch) * 5.0 : 0
        let barAnim: Animation = {
            if reduceMotion || notchWidget.hudSpeed == "instant" { return .linear(duration: 0.04) }
            if notchWidget.hudSpeed == "fast" { return .spring(duration: 0.14, bounce: 0.05) }
            return .spring(duration: 0.26, bounce: 0.10)
        }()

        HStack(spacing: 0) {
            Color.clear
                .frame(width: wingW, height: notchHeight)
                .overlay {
                    HStack(spacing: 6) {
                        if showsFridayEyes {
                            faceView()
                                .frame(width: 28, height: notchHeight - 4)
                        }
                        Image(systemName: hud.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(hudAccent(hud))
                            .symbolEffect(.bounce, value: hud.sequence)
                            .frame(width: 18)
                        if !notchWidget.hudHideLabel && wingW > 118 {
                            Text(hud.label)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(NotchWidgetPalette.stoneMuted.opacity(0.85))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .clipped()

            Color.clear.frame(width: min(notchWidth, bodyW))

            Color.clear
                .frame(width: wingW, height: notchHeight)
                .overlay {
                    HStack(spacing: 6) {
                        progressBar(hud: hud, anim: barAnim)
                        if notchWidget.hudShowPercentage {
                            Text(hud.muted ? "Off" : "\(pct)%")
                                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(NotchWidgetPalette.stoneBrighter.opacity(0.80))
                                .frame(width: 26, alignment: .trailing)
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .clipped()
        }
        .padding(.horizontal, earRadius)
        .frame(height: notchHeight)
        .offset(x: stretchShift)
        .animation(.spring(duration: 0.22, bounce: 0.35), value: stretchShift)
    }

    @ViewBuilder
    private func progressBar(hud: NotchWidgetHUDState, anim: Animation) -> some View {
        let fillFraction = hud.muted ? 0 : min(1, max(0, hud.value))
        if notchWidget.hudProgressStyle == "decibel" {
            HStack(spacing: 2) {
                ForEach(0..<10, id: \.self) { idx in
                    let threshold = Double(idx + 1) / 10.0
                    let lit = fillFraction >= threshold - 0.04
                    Capsule(style: .continuous)
                        .fill(lit ? hudAccent(hud) : Color.white.opacity(0.16))
                        .frame(height: idx >= 7 ? 7.5 : 5)
                }
            }
            .frame(maxWidth: .infinity)
        } else {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.16))
                    Capsule(style: .continuous)
                        .fill(hudBarFill(hud))
                        .frame(width: max(fillFraction > 0.01 ? 5.5 : 0, geo.size.width * fillFraction))
                        .shadow(color: notchWidget.hudProgressStyle == "glow" ? hudAccent(hud).opacity(0.75) : .clear, radius: 6, x: 0, y: 0)
                        .animation(anim, value: fillFraction)
                }
            }
            .frame(height: 5.5)
        }
    }

    private func hudAccent(_ hud: NotchWidgetHUDState) -> Color {
        if hud.muted { return Color.white.opacity(0.45) }
        switch hud.kind {
        case "brightness": return NotchWidgetPalette.amberBrighter
        case "keyboard": return NotchWidgetPalette.skyBright
        default: return NotchWidgetPalette.teal
        }
    }

    private func hudBarFill(_ hud: NotchWidgetHUDState) -> AnyShapeStyle {
        switch notchWidget.hudProgressStyle {
        case "white":
            return AnyShapeStyle(NotchWidgetPalette.stoneBrighter)
        case "accent", "glow":
            return AnyShapeStyle(hudAccent(hud))
        default:
            return AnyShapeStyle(
                LinearGradient(
                    colors: [NotchWidgetPalette.stoneBrighter, hudAccent(hud)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
        }
    }
}

struct NotchWidgetPeekContent<FaceContent: View>: View {
    let notchWidget: NotchWidgetState
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let earRadius: CGFloat
    let dropWidth: CGFloat
    let showsFridayEyes: Bool
    let reduceMotion: Bool
    let onTapBody: () -> Void
    let onDismiss: () -> Void
    let onAction: (String, [String: Any]) -> Void
    let faceView: () -> FaceContent

    var body: some View {
        let peek = notchWidget.peek
        let accent = Color(notchWidgetHex: peek.colorHex)
        let bodyW = max(0, dropWidth - earRadius * 2)
        let wingW = max(0, (bodyW - notchWidth) * 0.5)

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: wingW, height: notchHeight)
                    .overlay {
                        HStack(spacing: 5) {
                            if showsFridayEyes {
                                faceView()
                                    .frame(width: 32, height: notchHeight - 4)
                            }
                            if peek.kind == "lock" {
                                NotchWidgetLockIcon(unlocked: peek.isUnlocking, size: 15, color: NotchWidgetPalette.stoneBrighter)
                            } else if !showsFridayEyes {
                                Image(systemName: peek.icon)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(accent)
                            }
                        }
                    }
                    .clipped()

                Color.clear.frame(width: min(notchWidth, bodyW))

                Color.clear
                    .frame(width: wingW, height: notchHeight)
                    .overlay {
                        HStack(spacing: 5) {
                            if let pct = peek.batteryPercent {
                                NotchWidgetBatteryRing(percent: pct, color: accent)
                            } else if !peek.badgeText.isEmpty {
                                Text(peek.badgeText)
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(accent)
                                    .lineLimit(1)
                            } else {
                                Image(systemName: peek.icon)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(accent)
                            }
                        }
                        .padding(.horizontal, 6)
                    }
                    .clipped()
            }
            .padding(.horizontal, earRadius)
            .frame(height: notchHeight)

            HStack(spacing: 10) {
                if peek.kind == "bluetooth" {
                    NotchWidgetAirPodsView(
                        videoPath: notchWidget.bluetooth3DModels ? peek.videoPath : "",
                        fallbackSymbol: peek.icon,
                        accentColor: accent,
                        size: 36,
                        reduceMotion: reduceMotion
                    )
                } else if peek.kind == "lock" {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(accent.opacity(0.16))
                            .frame(width: 32, height: 32)
                        NotchWidgetLockIcon(unlocked: peek.isUnlocking, size: 17, color: accent)
                    }
                } else if peek.kind == "media" && notchWidget.media.active {
                    NotchWidgetArtworkView(
                        media: notchWidget.media,
                        size: 32,
                        cornerRadius: 8,
                        showGlow: false,
                        allowFlip: !notchWidget.disableArtworkFlip,
                        reduceMotion: reduceMotion
                    )
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(accent.opacity(0.16))
                            .frame(width: 32, height: 32)
                        Image(systemName: peek.icon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                }

                VStack(alignment: .leading, spacing: 1) {
                    NotchWidgetMarqueeText(
                        text: peek.title,
                        font: .system(size: 12.5, weight: .semibold),
                        color: NotchWidgetPalette.stoneBrighter,
                        reduceMotion: reduceMotion
                    )
                    if !peek.subtitle.isEmpty {
                        Text(peek.subtitle)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(NotchWidgetPalette.stoneMuted.opacity(0.68))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if !peek.actionLabel.isEmpty && !peek.actionURL.isEmpty {
                    Button {
                        onAction("open_url", ["url": peek.actionURL])
                        onDismiss()
                    } label: {
                        Text(peek.actionLabel)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else if peek.kind == "media" && notchWidget.media.active {
                    NotchWidgetWaveformView(
                        levels: notchWidget.media.waveform,
                        playing: notchWidget.media.isPlaying,
                        style: notchWidget.waveformStyle,
                        primaryHex: notchWidget.media.artworkColorHex,
                        secondaryHex: notchWidget.media.artworkSecondaryHex,
                        height: 15,
                        barWidth: 2.5,
                        spacing: 2,
                        reduceMotion: reduceMotion
                    )
                }
            }
            .padding(.horizontal, earRadius + 14)
            .padding(.bottom, 10)
            .padding(.top, 2)
            .contentShape(Rectangle())
            .onTapGesture { onTapBody() }
        }
    }
}

struct NotchWidgetBatteryRing: View {
    let percent: Int
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.28), lineWidth: 2.2)
                Circle()
                    .trim(from: 0, to: CGFloat(min(100, max(0, percent))) / 100.0)
                    .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 14, height: 14)

            Text("\(percent)%")
                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(NotchWidgetPalette.stoneBrighter.opacity(0.88))
        }
    }
}

struct NotchWidgetExpandedContent<FaceContent: View>: View {
    let notchWidget: NotchWidgetState
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let earRadius: CGFloat
    let dropWidth: CGFloat
    let showsFridayEyes: Bool
    let contentShown: Bool
    let reduceMotion: Bool
    let onFaceClick: () -> Void
    let onClose: () -> Void
    let onSwitchMode: (NotchWidgetExpandedMode) -> Void
    let onAction: (String, [String: Any]) -> Void
    let faceView: () -> FaceContent

    @State private var selectedDayKey: String = Self.todayKey()

    var body: some View {
        let bodyW = max(0, dropWidth - earRadius * 2)
        let wingW = max(0, (bodyW - notchWidth) * 0.5)

        ZStack(alignment: .top) {
            if (notchWidget.expandedMode == .nowPlaying || notchWidget.expandedMode == .duo) && notchWidget.media.active {
                NotchWidgetArtworkCutoutBackdrop(media: notchWidget.media, reduceMotion: reduceMotion)
            }

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Color.clear
                        .frame(width: wingW, height: notchHeight)
                        .overlay {
                            HStack(spacing: 6) {
                                if showsFridayEyes {
                                    faceView()
                                        .frame(width: 34, height: notchHeight - 4)
                                        .contentShape(Rectangle())
                                        .onTapGesture { onFaceClick() }
                                        .help("Chat with Friday")
                                }
                                if notchWidget.focusEnabled && notchWidget.focus.active {
                                    HStack(spacing: 3) {
                                        Image(systemName: notchWidget.focus.symbol)
                                            .font(.system(size: 9.5, weight: .semibold))
                                        if wingW > 135 {
                                            Text(notchWidget.focus.name)
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .lineLimit(1)
                                        }
                                    }
                                    .foregroundStyle(Color(notchWidgetHex: notchWidget.focus.colorHex))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2.5)
                                    .background(Color(notchWidgetHex: notchWidget.focus.colorHex).opacity(0.18), in: Capsule())
                                } else if notchWidget.battery.hasBattery && (notchWidget.battery.isCharging || notchWidget.battery.percentage <= 20) {
                                    let isLow = !notchWidget.battery.isCharging && notchWidget.battery.percentage <= 20
                                    HStack(spacing: 2) {
                                        Image(systemName: notchWidget.battery.isCharging ? "bolt.fill" : "battery.25")
                                            .font(.system(size: 9, weight: .bold))
                                        Text("\(notchWidget.battery.percentage)%")
                                            .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                                    }
                                    .foregroundStyle(isLow ? NotchWidgetPalette.lowBattery : NotchWidgetPalette.charging)
                                }
                            }
                            .padding(.leading, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .clipped()

                    Color.clear.frame(width: min(notchWidth, bodyW))

                    Color.clear
                        .frame(width: wingW, height: notchHeight)
                        .overlay {
                            HStack(spacing: 2) {
                                Button {
                                    onAction("toggle_keep_awake", [:])
                                } label: {
                                    Image(systemName: notchWidget.keepAwake ? "cup.and.saucer.fill" : "cup.and.saucer")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(notchWidget.keepAwake ? NotchWidgetPalette.amberBrighter : Color.white.opacity(0.38))
                                        .frame(width: 20, height: 20)
                                        .background(notchWidget.keepAwake ? NotchWidgetPalette.amberBrighter.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .help(notchWidget.keepAwake ? "Keep Awake On" : "Keep Awake Off")

                                ForEach(NotchWidgetExpandedMode.allCases, id: \.self) { mode in
                                    let selected = notchWidget.expandedMode == mode
                                    Button {
                                        onSwitchMode(mode)
                                    } label: {
                                        Image(systemName: mode.symbol)
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(selected ? NotchWidgetPalette.stoneBrighter : Color.white.opacity(0.42))
                                            .frame(width: 20, height: 20)
                                            .background(selected ? NotchWidgetPalette.buttonFocusFill : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .help(mode.label)
                                }
                                Button {
                                    onClose()
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(Color.white.opacity(0.55))
                                        .frame(width: 18, height: 20)
                                }
                                .buttonStyle(.plain)
                                .help("Collapse Notch")
                            }
                            .padding(.trailing, 6)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .clipped()
                }
                .padding(.horizontal, earRadius)
                .frame(height: notchHeight)

                expandedBody
                    .padding(.horizontal, earRadius + 15)
                    .padding(.top, 8)
                    .padding(.bottom, 14)
                    .opacity(contentShown ? 1 : 0)
                    .blur(radius: (reduceMotion || contentShown) ? 0 : 5)
                    .animation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.22), value: contentShown)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var expandedBody: some View {
        switch notchWidget.expandedMode {
        case .nowPlaying:
            nowPlayingPane(compact: false)
        case .calendar:
            calendarPane(compact: false)
        case .duo:
            HStack(alignment: .top, spacing: 14) {
                nowPlayingPane(compact: true)
                    .frame(maxWidth: .infinity)
                Rectangle()
                    .fill(Color.white.opacity(0.09))
                    .frame(width: 1)
                    .padding(.vertical, 4)
                calendarPane(compact: true)
                    .frame(width: 218)
            }
        }
    }

    private func nowPlayingPane(compact: Bool) -> some View {
        let media = notchWidget.media
        let accent = Color(notchWidgetHex: media.artworkColorHex)
        let shownTitle = notchWidget.hideMediaTitleExtras ? media.cleanTitle : media.title

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                NotchWidgetArtworkView(
                    media: media,
                    size: compact ? 56 : 64,
                    cornerRadius: 14,
                    showGlow: media.active,
                    showAppBadge: media.active,
                    allowFlip: !notchWidget.disableArtworkFlip,
                    reduceMotion: reduceMotion
                )
                .onTapGesture {
                    if media.active { onAction("media_open", [:]) }
                }
                .help(media.active && !media.appName.isEmpty ? "Show in \(media.appName)" : "Now Playing")

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        NotchWidgetMarqueeText(
                            text: media.active && !shownTitle.isEmpty ? shownTitle : "Not Playing",
                            font: .system(size: 14, weight: .semibold),
                            color: media.active ? NotchWidgetPalette.stoneBrighter : Color.white.opacity(0.50),
                            reduceMotion: reduceMotion
                        )
                        if media.active && media.isExplicit && notchWidget.titleBadge == "explicit" {
                            Text("E")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(Color.black.opacity(0.85))
                                .padding(.horizontal, 3.5)
                                .padding(.vertical, 1)
                                .background(NotchWidgetPalette.stoneMuted.opacity(0.85), in: RoundedRectangle(cornerRadius: 3))
                        }
                    }

                    NotchWidgetMarqueeText(
                        text: media.active && !media.artist.isEmpty ? media.artist : "Play music in Spotify, Music, or any browser",
                        font: .system(size: 11.5, weight: .regular),
                        color: NotchWidgetPalette.stoneMuted.opacity(0.68),
                        reduceMotion: reduceMotion
                    )

                    if media.active && !media.appName.isEmpty {
                        HStack(spacing: 6) {
                            Text(media.appName)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(accent)
                            if abs(media.playbackRate - 1.0) > 0.05 {
                                Text("\(String(format: "%.2gx", media.playbackRate))")
                                    .font(.system(size: 9, weight: .bold, design: .rounded))
                                    .foregroundStyle(NotchWidgetPalette.stoneBrighter)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(NotchWidgetPalette.buttonFocusFill, in: Capsule())
                            }
                        }
                    }
                }

                Spacer(minLength: 4)

                if notchWidget.liveWaveform && media.active {
                    NotchWidgetWaveformView(
                        levels: media.waveform,
                        playing: media.isPlaying,
                        style: notchWidget.waveformStyle,
                        primaryHex: media.artworkColorHex,
                        secondaryHex: media.artworkSecondaryHex,
                        height: 20,
                        barWidth: 2.8,
                        spacing: 2.2,
                        reduceMotion: reduceMotion
                    )
                }
            }

            VStack(spacing: 3) {
                NotchWidgetMediaScrubber(
                    progress: media.progress,
                    duration: media.duration,
                    active: media.active,
                    accent: accent,
                    reduceMotion: reduceMotion
                ) { pos in
                    onAction("media_seek", ["position": pos])
                }

                HStack {
                    Text(Self.formatTime(media.active ? media.elapsed : 0))
                    Spacer()
                    Text(media.active && media.duration > 0 ? "-\(Self.formatTime(max(0, media.duration - media.elapsed)))" : "0:00")
                }
                .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(NotchWidgetPalette.stoneMuted.opacity(0.50))
            }

            HStack(spacing: compact ? 10 : 14) {
                transportButton(
                    media.isFavorited ? "heart.fill" : "heart",
                    size: 12,
                    active: media.isFavorited,
                    accent: NotchWidgetPalette.roseBright,
                    helpText: "Favorite"
                ) {
                    onAction("media_favorite", [:])
                }

                if !compact {
                    transportButton("shuffle", size: 12, active: media.isShuffling, accent: accent, helpText: "Shuffle") {
                        onAction("media_shuffle", [:])
                    }
                }

                transportButton("backward.fill", size: 14, active: false, accent: accent, helpText: "Previous") {
                    onAction("media_previous", [:])
                }

                Button {
                    onAction("media_toggle", [:])
                } label: {
                    Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(Color.black)
                        .frame(width: 34, height: 34)
                        .background(NotchWidgetPalette.stoneBrighter, in: Circle())
                        .shadow(color: Color.black.opacity(0.35), radius: 6, x: 0, y: 2)
                }
                .buttonStyle(.plain)

                transportButton("forward.fill", size: 14, active: false, accent: accent, helpText: "Next") {
                    onAction("media_next", [:])
                }

                if !compact {
                    let repeatIcon = media.repeatMode == "one" ? "repeat.1" : "repeat"
                    transportButton(repeatIcon, size: 12, active: media.repeatMode != "off", accent: accent, helpText: "Repeat") {
                        onAction("media_repeat", [:])
                    }
                }

                transportButton(
                    media.recentlyCopied ? "checkmark" : "link",
                    size: 11.5,
                    active: media.recentlyCopied,
                    accent: NotchWidgetPalette.charging,
                    helpText: "Copy Link"
                ) {
                    onAction("media_copy_link", [:])
                }

                if !compact {
                    Button {
                        onAction("media_speed", [:])
                    } label: {
                        Text("\(String(format: "%.2gx", max(0.5, media.playbackRate)))")
                            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(abs(media.playbackRate - 1.0) > 0.05 ? accent : Color.white.opacity(0.65))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(NotchWidgetPalette.buttonFill, in: Capsule())
                            .overlay(Capsule().strokeBorder(NotchWidgetPalette.buttonBorder, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .help("Playback Speed")
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func transportButton(_ symbol: String, size: CGFloat, active: Bool, accent: Color, helpText: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(active ? accent : NotchWidgetPalette.stoneBrighter.opacity(0.84))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private func calendarPane(compact: Bool) -> some View {
        let dayEvents = filteredEvents(for: selectedDayKey)
        return HStack(alignment: .top, spacing: 12) {
            if !compact && notchWidget.alwaysShowMonthView {
                monthCalendarGrid
                    .frame(width: 174)
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 1)
                    .padding(.vertical, 2)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(Self.dayHeader(for: selectedDayKey))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NotchWidgetPalette.stoneBrighter.opacity(0.90))
                    Spacer()
                    if !dayEvents.isEmpty {
                        Text("\(dayEvents.count)")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(NotchWidgetPalette.stoneMuted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(NotchWidgetPalette.buttonFill, in: Capsule())
                    }
                    Button {
                        onAction("calendar_open_app", [:])
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(NotchWidgetPalette.stoneMuted.opacity(0.65))
                    }
                    .buttonStyle(.plain)
                    .help("Open Calendar")
                }

                if compact && notchWidget.alwaysShowMonthView {
                    compactWeekStrip
                }

                if !notchWidget.calendarAuthorized && notchWidget.events.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Connect Calendar for upcoming events and one-click Join links.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(NotchWidgetPalette.stoneMuted.opacity(0.62))
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            onAction("request_calendar", [:])
                        } label: {
                            Text("Allow Calendar")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.black)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(NotchWidgetPalette.stoneBrighter, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 6)
                } else if dayEvents.isEmpty {
                    if notchWidget.showWeatherOnEmptyDay && notchWidget.weather.available {
                        weatherEmptyDayCard
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Your day is clear")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(NotchWidgetPalette.stoneBrighter.opacity(0.78))
                            Text("No events scheduled")
                                .font(.system(size: 10.5))
                                .foregroundStyle(NotchWidgetPalette.stoneMuted.opacity(0.48))
                        }
                        .padding(.top, 10)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 5.5) {
                        ForEach(dayEvents.prefix(compact ? 3 : 4)) { ev in
                            calendarRow(ev)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var monthCalendarGrid: some View {
        let cal = Calendar.current
        let today = Date()
        let monthTitle = Self.monthTitle(for: today)
        let days = Self.monthDays(for: today)
        let todayKey = Self.todayKey()
        let weekdays = ["M", "T", "W", "T", "F", "S", "S"]

        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(monthTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NotchWidgetPalette.stoneBrighter)
                Spacer()
                if selectedDayKey != todayKey {
                    Button("Today") { selectedDayKey = todayKey }
                        .buttonStyle(.plain)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(NotchWidgetPalette.teal)
                }
            }

            HStack(spacing: 0) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { _, wd in
                    Text(wd)
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(NotchWidgetPalette.stoneMuted.opacity(0.45))
                        .frame(maxWidth: .infinity)
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 7), spacing: 2) {
                ForEach(days, id: \.id) { cell in
                    if let dayNum = cell.dayNumber, let key = cell.key {
                        let isToday = key == todayKey
                        let isSelected = key == selectedDayKey
                        let dots = notchWidget.monthIndicators[key] ?? []
                        Button {
                            selectedDayKey = key
                        } label: {
                            VStack(spacing: 1) {
                                Text("\(dayNum)")
                                    .font(.system(size: 9.5, weight: isToday || isSelected ? .bold : .medium, design: .rounded).monospacedDigit())
                                    .foregroundStyle(isToday ? Color.black : (isSelected ? NotchWidgetPalette.stoneBrighter : NotchWidgetPalette.stoneMuted.opacity(0.78)))
                                    .frame(width: 17, height: 15)
                                    .background(
                                        isToday ? NotchWidgetPalette.teal : (isSelected ? NotchWidgetPalette.buttonFocusFill : Color.clear),
                                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    )
                                HStack(spacing: 1.5) {
                                    if notchWidget.useEventIndicators {
                                        ForEach(Array(dots.prefix(3).enumerated()), id: \.offset) { _, hex in
                                            Circle()
                                                .fill(notchWidget.useColoredCalendarIndicator ? Color(notchWidgetHex: hex) : NotchWidgetPalette.stoneMuted)
                                                .frame(width: 2.5, height: 2.5)
                                        }
                                    }
                                }
                                .frame(height: 3)
                            }
                        }
                        .buttonStyle(.plain)
                    } else {
                        Color.clear.frame(height: 19)
                    }
                }
            }
        }
    }

    private var compactWeekStrip: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let todayKey = Self.todayKey()
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "yyyy-MM-dd"
        let wdFmt = DateFormatter()
        wdFmt.dateFormat = "EEEEE"

        return HStack(spacing: 3) {
            ForEach(0..<7, id: \.self) { offset in
                let d = cal.date(byAdding: .day, value: offset, to: today) ?? today
                let key = dayFmt.string(from: d)
                let num = cal.component(.day, from: d)
                let isSelected = key == selectedDayKey
                let isToday = key == todayKey
                let dots = notchWidget.monthIndicators[key] ?? []

                Button {
                    selectedDayKey = key
                } label: {
                    VStack(spacing: 1.5) {
                        Text(wdFmt.string(from: d))
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(NotchWidgetPalette.stoneMuted.opacity(0.50))
                        Text("\(num)")
                            .font(.system(size: 10, weight: isSelected || isToday ? .bold : .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(isToday ? Color.black : NotchWidgetPalette.stoneBrighter)
                            .frame(width: 20, height: 17)
                            .background(
                                isToday ? NotchWidgetPalette.teal : (isSelected ? NotchWidgetPalette.buttonFocusFill : Color.clear),
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                            )
                        HStack(spacing: 1.5) {
                            ForEach(Array(dots.prefix(2).enumerated()), id: \.offset) { _, hex in
                                Circle()
                                    .fill(Color(notchWidgetHex: hex))
                                    .frame(width: 2.5, height: 2.5)
                            }
                        }
                        .frame(height: 3)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var weatherEmptyDayCard: some View {
        let w = notchWidget.weather
        return HStack(spacing: 10) {
            Image(systemName: w.symbol)
                .font(.system(size: 22, weight: .medium))
                .symbolRenderingMode(.multicolor)
                .foregroundStyle(NotchWidgetPalette.amberBrighter)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(Int(w.temperatureC.rounded()))°")
                        .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(NotchWidgetPalette.stoneBrighter)
                    Text(w.condition)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(NotchWidgetPalette.stoneMuted.opacity(0.80))
                }
                Text(w.locationName.isEmpty ? "Your day is clear" : "\(w.locationName) · Clear schedule")
                    .font(.system(size: 10))
                    .foregroundStyle(NotchWidgetPalette.stoneMuted.opacity(0.54))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(NotchWidgetPalette.containerFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(NotchWidgetPalette.containerBorder, lineWidth: 0.6))
        .padding(.top, 4)
    }

    private func calendarRow(_ ev: NotchWidgetCalendarEvent) -> some View {
        let color = notchWidget.useCalendarColor ? Color(notchWidgetHex: ev.colorHex) : NotchWidgetPalette.skyBright
        return HStack(spacing: 8) {
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(ev.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(NotchWidgetPalette.stoneBrighter.opacity(0.94))
                    .lineLimit(1)
                Text(Self.eventTimeRange(ev))
                    .font(.system(size: 9.5, design: .rounded).monospacedDigit())
                    .foregroundStyle(NotchWidgetPalette.stoneMuted.opacity(0.56))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if !ev.meetingURL.isEmpty {
                Button {
                    onAction("open_url", ["url": ev.meetingURL])
                } label: {
                    Text(ev.meetingLabel.isEmpty ? "Join" : ev.meetingLabel)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(color, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onAction("calendar_open_app", ["date": ev.startTime])
        }
    }

    private func filteredEvents(for dayKey: String) -> [NotchWidgetCalendarEvent] {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let matched = notchWidget.events.filter { fmt.string(from: Date(timeIntervalSince1970: $0.startTime)) == dayKey }
        if dayKey == Self.todayKey() && matched.isEmpty && !notchWidget.events.isEmpty {
            return Array(notchWidget.events.prefix(3))
        }
        return matched
    }

    private struct MonthDayCell: Identifiable {
        let id: String
        let dayNumber: Int?
        let key: String?
    }

    private static func monthTitle(for date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMMM yyyy"
        return f.string(from: date)
    }

    private static func todayKey() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    private static func dayHeader(for key: String) -> String {
        if key == todayKey() {
            let f = DateFormatter()
            f.dateFormat = "EEE, MMM d"
            return f.string(from: Date())
        }
        let inFmt = DateFormatter()
        inFmt.dateFormat = "yyyy-MM-dd"
        if let d = inFmt.date(from: key) {
            let outFmt = DateFormatter()
            outFmt.dateFormat = "EEE, MMM d"
            return outFmt.string(from: d)
        }
        return key
    }

    private static func monthDays(for date: Date) -> [MonthDayCell] {
        var cal = Calendar.current
        cal.firstWeekday = 2
        guard let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: date)),
              let range = cal.range(of: .day, in: .month, for: monthStart)
        else { return [] }
        let firstWeekday = (cal.component(.weekday, from: monthStart) + 5) % 7
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        var cells: [MonthDayCell] = (0..<firstWeekday).map { MonthDayCell(id: "pad-\($0)", dayNumber: nil, key: nil) }
        for day in range {
            if let d = cal.date(byAdding: .day, value: day - 1, to: monthStart) {
                let k = fmt.string(from: d)
                cells.append(MonthDayCell(id: k, dayNumber: day, key: k))
            }
        }
        return cells
    }

    private static func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    private static func eventTimeRange(_ ev: NotchWidgetCalendarEvent) -> String {
        if ev.isAllDay { return "All day" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        let start = Date(timeIntervalSince1970: ev.startTime)
        let end = Date(timeIntervalSince1970: ev.endTime)
        let prefix = Calendar.current.isDateInTomorrow(start) ? "TMRW " : ""
        return "\(prefix)\(f.string(from: start))–\(f.string(from: end))"
    }
}
