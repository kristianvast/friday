import AppKit
import FridayChat
import SwiftUI

public enum CursorHalo {
    nonisolated(unsafe) public static var speed = 1.0

    public static func show(at point: CGPoint) {
        DispatchQueue.main.async { MainActor.assumeIsolated { HaloOverlay.shared.move(to: point) } }
    }

    public static func press(at point: CGPoint) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                HaloOverlay.shared.move(to: point)
                HaloOverlay.shared.pulse()
            }
        }
    }

    public static func glide(from: CGPoint, to target: CGPoint, move: (CGPoint) -> Void) {
        let distance = hypot(target.x - from.x, target.y - from.y)
        show(at: from)
        if distance > 2 {
            let duration = min(0.3, 0.12 + Double(distance) / 5000) / speed
            let steps = max(2, Int(duration * 120))
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                let eased = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
                let point = CGPoint(x: from.x + (target.x - from.x) * eased, y: from.y + (target.y - from.y) * eased)
                move(point)
                show(at: point)
                usleep(useconds_t(duration / Double(steps) * 1_000_000))
            }
        }
        move(target)
        show(at: target)
    }
}

@MainActor
private final class HaloModel: ObservableObject {
    @Published var visible = false
    var point = CGPoint.zero
    var samples: [(point: CGPoint, time: TimeInterval)] = []
    var pressed: TimeInterval = -10

    func velocity(at t: TimeInterval) -> CGVector {
        guard let last = samples.last else { return .zero }
        guard let first = samples.first(where: { last.time - $0.time < 0.08 }), last.time - first.time > 0.005 else { return .zero }
        let fade = max(0, 1 - (t - last.time) / 0.12)
        let dt = last.time - first.time
        return CGVector(dx: (last.point.x - first.point.x) / dt * fade, dy: (last.point.y - first.point.y) / dt * fade)
    }
}

@MainActor
private final class HaloOverlay {
    static let shared = HaloOverlay()

    private let size: CGFloat = 240
    private let panel: NSPanel
    private let model = HaloModel()
    private var hideToken = 0

    init() {
        panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: size, height: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityElement(false)
        let host = NSHostingView(rootView: HaloView(model: model, size: size))
        host.frame = CGRect(x: 0, y: 0, width: size, height: size)
        panel.contentView = host
    }

    func move(to point: CGPoint) {
        let now = Date.timeIntervalSinceReferenceDate
        model.point = point
        model.samples.append((point, now))
        model.samples.removeAll { now - $0.time > 0.4 }
        let height = NSScreen.screens.first?.frame.height ?? 0
        panel.setFrameOrigin(CGPoint(x: point.x - size / 2, y: height - point.y - size / 2))
        panel.alphaValue = 1
        if !model.visible { model.visible = true }
        if !panel.isVisible { panel.orderFrontRegardless() }
        hideToken += 1
        let token = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hideToken == token else { return }
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.3
                    self.panel.animator().alphaValue = 0
                }, completionHandler: {
                    MainActor.assumeIsolated {
                        guard self.hideToken == token else { return }
                        self.panel.orderOut(nil)
                        self.model.visible = false
                    }
                })
            }
        }
    }

    func pulse() {
        model.pressed = Date.timeIntervalSinceReferenceDate
    }
}

private struct HaloView: View {
    @ObservedObject var model: HaloModel
    let size: CGFloat
    @AppStorage(FaceSettings.colorKey) private var colorRaw = EyeColor.white.rawValue
    private let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    var body: some View {
        let tint = (EyeColor(rawValue: colorRaw) ?? .white).color
        TimelineView(.animation(paused: !model.visible)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let v = reduceMotion ? .zero : model.velocity(at: t)
            let speed = hypot(v.dx, v.dy)
            let travel = speed > 60 ? CGPoint(x: v.dx / speed, y: v.dy / speed) : nil
            let lag = min(18, speed * 0.012)
            let away = speed > 0 ? CGPoint(x: -v.dx / speed * lag, y: -v.dy / speed * lag) : .zero
            ZStack {
                Canvas { context, _ in
                    if !reduceMotion { drawTrail(in: &context, at: t, tint: tint) }
                    drawRing(in: &context, at: t, tint: tint)
                }
                FridayFace(inputs: FaceInputs(phase: .acting, travel: travel), isLight: false, reduceMotion: reduceMotion)
                    .frame(width: 42, height: 26)
                    .background(Capsule().fill(Color.black.opacity(0.88)))
                    .overlay(Capsule().strokeBorder(tint.opacity(0.5), lineWidth: 1))
                    .shadow(color: tint.opacity(0.4), radius: 6)
                    .scaleEffect(x: 1 + min(0.14, speed / 10000), y: 1 - min(0.07, speed / 20000))
                    .rotationEffect(.degrees(max(-16, min(16, v.dx / 110))))
                    .position(x: size / 2 + 34 + away.x, y: size / 2 + 30 + away.y)
            }
        }
        .frame(width: size, height: size)
    }

    private func local(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - model.point.x + size / 2, y: point.y - model.point.y + size / 2)
    }

    private func drawTrail(in context: inout GraphicsContext, at t: TimeInterval, tint: Color) {
        let points = model.samples.filter { t - $0.time < 0.28 }
        guard points.count > 1 else { return }
        var glow = context
        glow.addFilter(.blur(radius: 4))
        for i in 1..<points.count {
            let reach = hypot(points[i].point.x - model.point.x, points[i].point.y - model.point.y)
            let life = (1 - (t - points[i].time) / 0.28) * max(0, 1 - reach / 100)
            guard life > 0 else { continue }
            var segment = Path()
            segment.move(to: local(points[i - 1].point))
            segment.addLine(to: local(points[i].point))
            glow.stroke(segment, with: .color(tint.opacity(0.5 * life)), lineWidth: 1 + 6 * life)
            context.stroke(segment, with: .color(tint.opacity(0.75 * life)), lineWidth: 0.5 + 3 * life)
        }
    }

    private func drawRing(in context: inout GraphicsContext, at t: TimeInterval, tint: Color) {
        let center = CGPoint(x: size / 2, y: size / 2)
        let elapsed = t - model.pressed
        let squeeze = elapsed < 0.22 ? 1 - 0.28 * sin(elapsed / 0.22 * .pi) : 1
        let r = 13 * squeeze
        let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        context.stroke(ring, with: .color(.black.opacity(0.3)), lineWidth: 4.5)
        var lit = context
        lit.addFilter(.shadow(color: tint.opacity(0.9), radius: 6))
        lit.fill(ring, with: .color(tint.opacity(0.18)))
        lit.stroke(ring, with: .color(tint), lineWidth: 2.5)
        if elapsed < 0.45 {
            let p = elapsed / 0.45
            let eased = 1 - pow(1 - p, 2)
            let rr = 13 * (1 + 1.3 * eased)
            let ripple = Path(ellipseIn: CGRect(x: center.x - rr, y: center.y - rr, width: rr * 2, height: rr * 2))
            context.stroke(ripple, with: .color(tint.opacity(1 - p)), lineWidth: 2)
        }
    }
}
