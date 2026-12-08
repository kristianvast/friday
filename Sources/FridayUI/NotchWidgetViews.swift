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

    var body: some View {
        let primary = Color(notchWidgetHex: media.artworkColorHex)
        let secondary = Color(notchWidgetHex: media.artworkSecondaryHex)
        ZStack {
            if showGlow {
                RoundedRectangle(cornerRadius: cornerRadius + 2, style: .continuous)
                    .fill(primary.opacity(media.isPlaying ? 0.34 : 0.18))
                    .frame(width: size + 6, height: size + 6)
                    .blur(radius: 10)
            }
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
                            colors: [primary.opacity(0.92), secondary.opacity(0.85)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: size, height: size)
                    .overlay(
                        Image(systemName: media.active ? "music.note" : "waveform")
                            .font(.system(size: size * 0.42, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.92))
                    )
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                .frame(width: size, height: size)
        )
        .scaleEffect(media.isPlaying ? 1.0 : 0.94)
        .animation(.spring(duration: 0.32, bounce: 0.25), value: media.isPlaying)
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
                let clamped = playing ? max(0.18, min(1.0, level)) : 0.20
                let barH = max(barWidth, height * clamped)
                Capsule(style: .continuous)
                    .fill(barFill(index: idx, primary: primary, secondary: secondary))
                    .frame(width: barWidth, height: barH)
                    .animation(reduceMotion ? .linear(duration: 0.08) : .spring(duration: 0.22, bounce: 0.18), value: clamped)
            }
        }
        .frame(height: height)
    }

    private func barFill(index: Int, primary: Color, secondary: Color) -> AnyShapeStyle {
        switch style {
        case "mono":
            return AnyShapeStyle(Color.white.opacity(playing ? 0.90 : 0.45))
        case "color":
            return AnyShapeStyle(Color(red: 0.18, green: 0.83, blue: 0.75))
        case "gradient":
            return AnyShapeStyle(
                LinearGradient(
                    colors: [primary, secondary],
                    startPoint: .bottom,
                    endPoint: .top
                )
            )
        default:
            return AnyShapeStyle(index.isMultiple(of: 2) ? primary : primary.opacity(0.82))
        }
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
                    }
                    .padding(.horizontal, 6)
                }
                .clipped()

            Color.clear.frame(width: min(notchWidth, bodyW))

            Color.clear
                .frame(width: wingW, height: notchHeight)
                .overlay {
                    HStack(spacing: 6) {
                        progressBar(hud: hud)
                        if notchWidget.hudShowPercentage {
                            Text(hud.muted ? "Off" : "\(pct)%")
                                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.76))
                                .frame(width: 26, alignment: .trailing)
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .clipped()
        }
        .padding(.horizontal, earRadius)
        .frame(height: notchHeight)
    }

    @ViewBuilder
    private func progressBar(hud: NotchWidgetHUDState) -> some View {
        let fillFraction = hud.muted ? 0 : min(1, max(0, hud.value))
        if notchWidget.hudProgressStyle == "decibel" {
            HStack(spacing: 2) {
                ForEach(0..<10, id: \.self) { idx in
                    let threshold = Double(idx + 1) / 10.0
                    let lit = fillFraction >= threshold - 0.04
                    Capsule(style: .continuous)
                        .fill(lit ? hudAccent(hud) : Color.white.opacity(0.16))
                        .frame(height: idx >= 7 ? 7 : 5)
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
                        .frame(width: max(fillFraction > 0.01 ? 5 : 0, geo.size.width * fillFraction))
                        .animation(reduceMotion ? .linear(duration: 0.06) : .spring(duration: 0.22, bounce: 0.08), value: fillFraction)
                }
            }
            .frame(height: 5.5)
        }
    }

    private func hudAccent(_ hud: NotchWidgetHUDState) -> Color {
        if hud.muted { return Color.white.opacity(0.48) }
        switch hud.kind {
        case "brightness": return Color(red: 0.99, green: 0.82, blue: 0.30)
        case "keyboard": return Color(red: 0.56, green: 0.80, blue: 1.0)
        default: return Color(red: 0.20, green: 0.86, blue: 0.76)
        }
    }

    private func hudBarFill(_ hud: NotchWidgetHUDState) -> AnyShapeStyle {
        switch notchWidget.hudProgressStyle {
        case "white":
            return AnyShapeStyle(Color.white.opacity(0.92))
        case "accent":
            return AnyShapeStyle(hudAccent(hud))
        default:
            return AnyShapeStyle(
                LinearGradient(
                    colors: [Color.white.opacity(0.92), hudAccent(hud)],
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
                        if showsFridayEyes {
                            faceView()
                                .frame(width: 34, height: notchHeight - 4)
                        } else {
                            Image(systemName: peek.icon)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(accent)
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
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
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
                if peek.kind == "media" && notchWidget.media.active {
                    NotchWidgetArtworkView(media: notchWidget.media, size: 30, cornerRadius: 7, showGlow: false)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accent.opacity(0.18))
                            .frame(width: 30, height: 30)
                        Image(systemName: peek.icon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(peek.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.95))
                        .lineLimit(1)
                    if !peek.subtitle.isEmpty {
                        Text(peek.subtitle)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.58))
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
                    .stroke(Color.white.opacity(0.18), lineWidth: 2.2)
                Circle()
                    .trim(from: 0, to: CGFloat(min(100, max(0, percent))) / 100.0)
                    .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 14, height: 14)

            Text("\(percent)%")
                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.86))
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

    var body: some View {
        let bodyW = max(0, dropWidth - earRadius * 2)
        let wingW = max(0, (bodyW - notchWidth) * 0.5)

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
                                Image(systemName: notchWidget.focus.symbol)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color(notchWidgetHex: notchWidget.focus.colorHex))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color(notchWidgetHex: notchWidget.focus.colorHex).opacity(0.18), in: Capsule())
                            } else if notchWidget.battery.hasBattery && notchWidget.battery.isCharging {
                                HStack(spacing: 2) {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 9, weight: .bold))
                                    Text("\(notchWidget.battery.percentage)%")
                                        .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                                }
                                .foregroundStyle(Color(red: 0.25, green: 0.88, blue: 0.56))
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
                            ForEach(NotchWidgetExpandedMode.allCases, id: \.self) { mode in
                                let selected = notchWidget.expandedMode == mode
                                Button {
                                    onSwitchMode(mode)
                                } label: {
                                    Image(systemName: mode.symbol)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(selected ? Color.white : Color.white.opacity(0.45))
                                        .frame(width: 20, height: 20)
                                        .background(selected ? Color.white.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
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
                .padding(.horizontal, earRadius + 14)
                .padding(.top, 8)
                .padding(.bottom, 14)
                .opacity(contentShown ? 1 : 0)
                .blur(radius: (reduceMotion || contentShown) ? 0 : 4)
                .animation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.2), value: contentShown)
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
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 1)
                    .padding(.vertical, 4)
                calendarPane(compact: true)
                    .frame(width: 196)
            }
        }
    }

    private func nowPlayingPane(compact: Bool) -> some View {
        let media = notchWidget.media
        let accent = Color(notchWidgetHex: media.artworkColorHex)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                NotchWidgetArtworkView(media: media, size: compact ? 52 : 58, cornerRadius: 12, showGlow: media.active)
                    .onTapGesture {
                        if media.active { onAction("media_open", [:]) }
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(media.active && !media.title.isEmpty ? media.title : "Not Playing")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(media.active ? 0.96 : 0.55))
                        .lineLimit(1)
                    Text(media.active && !media.artist.isEmpty ? media.artist : "Play music in Spotify or Apple Music")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.56))
                        .lineLimit(1)
                    if media.active && !media.appName.isEmpty {
                        Text(media.appName)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(accent.opacity(0.92))
                            .lineLimit(1)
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
                        height: 18,
                        barWidth: 2.8,
                        spacing: 2.2,
                        reduceMotion: reduceMotion
                    )
                }
            }

            VStack(spacing: 4) {
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.14))
                            .frame(height: 4.5)
                        Capsule(style: .continuous)
                            .fill(media.active ? accent : Color.white.opacity(0.28))
                            .frame(width: w * media.progress, height: 4.5)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { value in
                                guard media.active && media.duration > 0 else { return }
                                let frac = min(1, max(0, value.location.x / w))
                                onAction("media_seek", ["position": media.duration * frac])
                            }
                    )
                }
                .frame(height: 10)

                HStack {
                    Text(Self.formatTime(media.active ? media.elapsed : 0))
                    Spacer()
                    Text(media.active && media.duration > 0 ? "-\(Self.formatTime(max(0, media.duration - media.elapsed)))" : "0:00")
                }
                .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.42))
            }

            HStack(spacing: compact ? 14 : 20) {
                if !compact {
                    transportButton("shuffle", size: 12, active: media.isShuffling, accent: accent) {
                        onAction("media_shuffle", [:])
                    }
                }
                transportButton("backward.fill", size: 14, active: false, accent: accent) {
                    onAction("media_previous", [:])
                }
                Button {
                    onAction("media_toggle", [:])
                } label: {
                    Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.black)
                        .frame(width: 32, height: 32)
                        .background(Color.white, in: Circle())
                }
                .buttonStyle(.plain)
                transportButton("forward.fill", size: 14, active: false, accent: accent) {
                    onAction("media_next", [:])
                }
                if !compact {
                    let repeatIcon = media.repeatMode == "one" ? "repeat.1" : "repeat"
                    transportButton(repeatIcon, size: 12, active: media.repeatMode != "off", accent: accent) {
                        onAction("media_repeat", [:])
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func transportButton(_ symbol: String, size: CGFloat, active: Bool, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(active ? accent : Color.white.opacity(0.84))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func calendarPane(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(Self.todayHeader)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.86))
                Spacer()
                if !notchWidget.events.isEmpty {
                    Text("\(notchWidget.events.count)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.55))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.white.opacity(0.10), in: Capsule())
                }
            }

            if !notchWidget.calendarAuthorized && notchWidget.events.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Connect Calendar to see upcoming events and join links.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.54))
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        onAction("request_calendar", [:])
                    } label: {
                        Text("Allow Calendar")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.92), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 8)
            } else if notchWidget.events.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your day is clear")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.76))
                    Text("No more events today")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.44))
                }
                .padding(.top, 14)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(notchWidget.events.prefix(compact ? 3 : 4)) { ev in
                        calendarRow(ev)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func calendarRow(_ ev: NotchWidgetCalendarEvent) -> some View {
        let color = Color(notchWidgetHex: ev.colorHex)
        return HStack(spacing: 8) {
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(ev.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)
                Text(Self.eventTimeRange(ev))
                    .font(.system(size: 10, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.50))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if !ev.meetingURL.isEmpty {
                Button {
                    onAction("open_url", ["url": ev.meetingURL])
                } label: {
                    Text("Join")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(color, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private static var todayHeader: String {
        let f = DateFormatter()
        f.dateFormat = "EEE, MMM d"
        return f.string(from: Date())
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
