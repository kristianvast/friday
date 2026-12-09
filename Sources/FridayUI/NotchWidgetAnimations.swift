import AppKit
import AVFoundation
import SwiftUI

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
        let engaged = isHovering || dragFraction != nil
        let barH: CGFloat = engaged ? 8 : 5
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.22))
                    .frame(height: barH)
                Capsule(style: .continuous)
                    .fill(active ? (engaged ? Color.white : accent) : Color.white.opacity(0.26))
                    .frame(width: max(barH, w * min(1, max(0, shown))), height: barH)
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

@MainActor
final class NotchWidgetBackdrop {
    static let shared = NotchWidgetBackdrop()

    private var panel: NSPanel?
    private let blur = NSVisualEffectView()
    private let tint = NSView()
    private let tintMask = CAGradientLayer()
    private var hiding = false

    func show(around drop: CGRect, below level: NSWindow.Level, screen: CGRect) {
        let frame = CGRect(x: drop.minX - 90, y: drop.minY - 110, width: drop.width + 180, height: drop.height + 110).intersection(screen)
        guard !frame.isEmpty else { return hide() }
        let panel = self.panel ?? makePanel()
        panel.level = NSWindow.Level(rawValue: level.rawValue - 1)
        if panel.frame.size != frame.size {
            blur.maskImage = Self.fadeImage(size: frame.size)
        }
        panel.setFrame(frame, display: true)
        tintMask.frame = CGRect(origin: .zero, size: frame.size)
        hiding = false
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            panel.animator().alphaValue = 1
        }
    }

    func hide() {
        guard let panel, panel.isVisible, !hiding else { return }
        hiding = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hiding else { return }
                self.panel?.orderOut(nil)
                self.hiding = false
            }
        })
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let container = NSView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.3).cgColor
        tintMask.type = .radial
        tintMask.colors = [NSColor.black.cgColor, NSColor.black.withAlphaComponent(0.5).cgColor, NSColor.clear.cgColor]
        tintMask.locations = [0, 0.5, 1]
        tintMask.startPoint = CGPoint(x: 0.5, y: 1)
        tintMask.endPoint = CGPoint(x: 1, y: 0)
        tint.layer?.mask = tintMask
        tint.autoresizingMask = [.width, .height]
        container.addSubview(blur)
        container.addSubview(tint)
        panel.contentView = container
        self.panel = panel
        return panel
    }

    private static func fadeImage(size: CGSize) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            let gradient = NSGradient(colors: [.black, NSColor.black.withAlphaComponent(0.5), .clear], atLocations: [0, 0.5, 1], colorSpace: .deviceRGB)
            let center = NSPoint(x: rect.midX, y: rect.maxY)
            gradient?.draw(fromCenter: center, radius: 0, toCenter: center, radius: max(rect.width / 2, rect.height), options: [])
            return true
        }
    }
}
