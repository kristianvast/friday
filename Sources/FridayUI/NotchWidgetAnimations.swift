import AppKit
import AVFoundation
import SwiftUI

struct NotchWidgetArtworkCutoutBackdrop: View {
    let media: NotchWidgetMediaState
    let reduceMotion: Bool

    var body: some View {
        let primary = Color(notchWidgetHex: media.artworkColorHex)
        let secondary = Color(notchWidgetHex: media.artworkSecondaryHex)
        ZStack {
            if let nsImage = NotchWidgetArtworkCache.shared.image(for: media.artworkBase64) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.low)
                    .aspectRatio(contentMode: .fill)
                    .blur(radius: 34)
                    .saturation(1.65)
                    .opacity(media.isPlaying ? 0.34 : 0.16)
                    .scaleEffect(1.25)
            } else {
                RadialGradient(
                    colors: [
                        primary.opacity(media.isPlaying ? 0.32 : 0.14),
                        secondary.opacity(media.isPlaying ? 0.16 : 0.06),
                        Color.clear,
                    ],
                    center: UnitPoint(x: 0.22, y: 0.45),
                    startRadius: 8,
                    endRadius: 210
                )
            }

            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.75), location: 0.0),
                    .init(color: Color.black.opacity(0.32), location: 0.28),
                    .init(color: Color.black.opacity(0.55), location: 0.72),
                    .init(color: Color.black.opacity(0.88), location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .allowsHitTesting(false)
        .animation(reduceMotion ? .linear(duration: 0.1) : .easeInOut(duration: 0.55), value: media.artworkColorHex)
    }
}

struct NotchWidgetMarqueeText: View {
    let text: String
    let font: Font
    let color: Color
    let reduceMotion: Bool
    var speed: CGFloat = 30
    var gap: CGFloat = 28

    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0

    var body: some View {
        let needsScroll = !reduceMotion && textWidth > containerWidth + 2 && containerWidth > 10
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                if needsScroll {
                    let cycle = textWidth + gap
                    let duration = Double(cycle / max(10, speed))
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: false)) { timeline in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        let phase = t.truncatingRemainder(dividingBy: max(1, duration + 1.4))
                        let scrollT = max(0, phase - 1.4)
                        let offset = -CGFloat(scrollT / max(0.2, duration)) * cycle
                        HStack(spacing: gap) {
                            singleLabel
                            singleLabel
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .offset(x: offset)
                    }
                } else {
                    singleLabel
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(width: w, alignment: .leading)
            .clipped()
            .mask(
                Group {
                    if needsScroll {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.07),
                                .init(color: .black, location: 0.91),
                                .init(color: .clear, location: 1.0),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    } else {
                        Rectangle()
                    }
                }
            )
            .onAppear { containerWidth = w }
            .onChange(of: w) { _, next in containerWidth = next }
        }
        .background(
            singleLabel
                .fixedSize(horizontal: true, vertical: false)
                .hidden()
                .background(
                    GeometryReader { g in
                        Color.clear
                            .onAppear { textWidth = g.size.width }
                            .onChange(of: text) { _, _ in textWidth = g.size.width }
                    }
                )
        )
        .frame(height: 17)
    }

    private var singleLabel: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .fixedSize(horizontal: true, vertical: false)
    }
}

struct NotchWidgetLockIcon: View {
    let unlocked: Bool
    let size: CGFloat
    let color: Color

    var body: some View {
        ZStack {
            NotchWidgetLockShackleShape()
                .fill(color)
                .scaleEffect(x: unlocked ? -1 : 1, y: 1, anchor: UnitPoint(x: 0.56, y: 0.50))
                .animation(.spring(duration: 0.34, bounce: 0.25), value: unlocked)

            NotchWidgetLockBodyShape()
                .fill(color)
                .offset(x: unlocked ? -1 : 0)
                .animation(.spring(duration: 0.34, bounce: 0.2), value: unlocked)
        }
        .frame(width: size, height: size)
    }
}

private struct NotchWidgetLockShackleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 16.0
        let sy = rect.height / 16.0
        var p = Path()
        p.move(to: CGPoint(x: 4.22 * sx, y: 6.86 * sy))
        p.addLine(to: CGPoint(x: 5.47 * sx, y: 6.86 * sy))
        p.addLine(to: CGPoint(x: 5.47 * sx, y: 4.61 * sy))
        p.addCurve(to: CGPoint(x: 7.66 * sx, y: 2.19 * sy), control1: CGPoint(x: 5.47 * sx, y: 3.05 * sy), control2: CGPoint(x: 6.47 * sx, y: 2.19 * sy))
        p.addCurve(to: CGPoint(x: 9.87 * sx, y: 4.61 * sy), control1: CGPoint(x: 8.85 * sx, y: 2.19 * sy), control2: CGPoint(x: 9.87 * sx, y: 3.05 * sy))
        p.addLine(to: CGPoint(x: 9.87 * sx, y: 6.86 * sy))
        p.addLine(to: CGPoint(x: 11.11 * sx, y: 6.86 * sy))
        p.addLine(to: CGPoint(x: 11.11 * sx, y: 4.73 * sy))
        p.addCurve(to: CGPoint(x: 7.66 * sx, y: 1.0 * sy), control1: CGPoint(x: 11.11 * sx, y: 2.27 * sy), control2: CGPoint(x: 9.48 * sx, y: 1.0 * sy))
        p.addCurve(to: CGPoint(x: 4.22 * sx, y: 4.73 * sy), control1: CGPoint(x: 5.85 * sx, y: 1.0 * sy), control2: CGPoint(x: 4.22 * sx, y: 2.27 * sy))
        p.closeSubpath()
        return p
    }
}

private struct NotchWidgetLockBodyShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 16.0
        let sy = rect.height / 16.0
        let bodyRect = CGRect(x: 3.0 * sx, y: 6.3 * sy, width: 9.33 * sx, height: 7.98 * sy)
        return Path(roundedRect: bodyRect, cornerRadius: 1.8 * sx, style: .continuous)
    }
}

struct NotchWidgetAirPodsView: View {
    let videoPath: String
    let fallbackSymbol: String
    let accentColor: Color
    let size: CGFloat
    let reduceMotion: Bool

    var body: some View {
        if !videoPath.isEmpty && FileManager.default.fileExists(atPath: videoPath) {
            ZStack {
                if let poster = NotchWidgetVideoPosterCache.shared.poster(for: videoPath) {
                    Image(nsImage: poster)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: size, height: size)
                }
                NotchWidgetLoopingVideoRepresentable(url: URL(fileURLWithPath: videoPath))
                    .frame(width: size, height: size)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .blendMode(.screen)
        } else {
            TimelineView(.animation(minimumInterval: reduceMotion ? 1.0 : 1.0 / 30.0, paused: reduceMotion)) { timeline in
                let angle = reduceMotion ? 0 : sin(timeline.date.timeIntervalSinceReferenceDate * 2.2) * 24
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accentColor.opacity(0.16))
                        .frame(width: size, height: size)
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: size * 0.48, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.94))
                        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0))
                }
            }
        }
    }
}

private final class NotchWidgetVideoPosterCache {
    static let shared = NotchWidgetVideoPosterCache()
    private let lock = NSLock()
    private var cache: [String: NSImage] = [:]

    func poster(for path: String) -> NSImage? {
        lock.lock()
        if let hit = cache[path] { lock.unlock(); return hit }
        lock.unlock()
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        guard let cg = try? gen.copyCGImage(at: CMTime(seconds: 0.4, preferredTimescale: 600), actualTime: nil) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        lock.lock()
        cache[path] = img
        lock.unlock()
        return img
    }
}

private struct NotchWidgetLoopingVideoRepresentable: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NotchWidgetLoopingPlayerNSView {
        let view = NotchWidgetLoopingPlayerNSView()
        view.load(url: url)
        return view
    }

    func updateNSView(_ nsView: NotchWidgetLoopingPlayerNSView, context: Context) {
        nsView.load(url: url)
    }
}

private final class NotchWidgetLoopingPlayerNSView: NSView {
    private var currentURL: URL?
    private var queuePlayer: AVQueuePlayer?
    private var looper: AVPlayerLayer?
    private var playerLooper: AVPlayerLooper?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) { nil }

    func load(url: URL) {
        guard currentURL != url else { return }
        currentURL = url
        looper?.removeFromSuperlayer()
        queuePlayer?.pause()

        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .none
        let loop = AVPlayerLooper(player: player, templateItem: item)

        let pLayer = AVPlayerLayer(player: player)
        pLayer.videoGravity = .resizeAspect
        pLayer.backgroundColor = NSColor.clear.cgColor
        pLayer.frame = bounds
        layer?.addSublayer(pLayer)

        queuePlayer = player
        playerLooper = loop
        looper = pLayer
        player.play()
    }

    override func layout() {
        super.layout()
        looper?.frame = bounds
    }

    deinit {
        queuePlayer?.pause()
    }
}

struct NotchWidgetMediaScrubber: View {
    let progress: Double
    let duration: Double
    let active: Bool
    let accent: Color
    let reduceMotion: Bool
    let onSeek: (Double) -> Void

    @State private var isHovering = false
    @State private var dragFraction: Double? = nil

    var body: some View {
        let shown = dragFraction ?? progress
        let barH: CGFloat = (isHovering || dragFraction != nil) ? 7.5 : 4.2
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.14))
                    .frame(height: barH)
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: active ? [accent.opacity(0.90), Color.white.opacity(0.95)] : [Color.white.opacity(0.26), Color.white.opacity(0.26)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(barH, w * min(1, max(0, shown))), height: barH)
                    .shadow(color: (isHovering || dragFraction != nil) ? accent.opacity(0.55) : .clear, radius: 6, x: 0, y: 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in
                withAnimation(reduceMotion ? .linear(duration: 0.08) : .spring(duration: 0.24, bounce: 0.25)) {
                    isHovering = inside
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard active && duration > 0 else { return }
                        dragFraction = min(1, max(0, Double(value.location.x / w)))
                    }
                    .onEnded { value in
                        guard active && duration > 0 else { dragFraction = nil; return }
                        let frac = min(1, max(0, Double(value.location.x / w)))
                        dragFraction = nil
                        onSeek(duration * frac)
                    }
            )
        }
        .frame(height: 13)
    }
}

final class NotchWidgetAppIconCache {
    static let shared = NotchWidgetAppIconCache()
    private let lock = NSLock()
    private var cache: [String: NSImage] = [:]

    func icon(for bundleID: String) -> NSImage? {
        guard !bundleID.isEmpty else { return nil }
        lock.lock()
        if let hit = cache[bundleID] { lock.unlock(); return hit }
        lock.unlock()
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let img = NSWorkspace.shared.icon(forFile: url.path)
        lock.lock()
        cache[bundleID] = img
        lock.unlock()
        return img
    }
}

struct NotchWidgetAppBadge: View {
    let bundleID: String
    let size: CGFloat

    var body: some View {
        if let img = NotchWidgetAppIconCache.shared.icon(for: bundleID) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
                .shadow(color: Color.black.opacity(0.5), radius: 2, x: 0, y: 1)
        }
    }
}
