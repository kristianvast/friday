import CoreGraphics
import Foundation

struct HoopGeometry: Equatable {
    static let backboardWidth: CGFloat = 10
    static let backboardHeight: CGFloat = 112
    static let rimWidth: CGFloat = 82
    static let rimPostRadius: CGFloat = 4.5
    static let panelWidth: CGFloat = 124
    static let panelHeight: CGFloat = 236

    let screenID: String
    let edge: DropEdge
    let screenFrame: CGRect
    let visibleFrame: CGRect
    let backboardRect: CGRect
    let rimY: CGFloat
    let rimFrontX: CGFloat
    let rimBackX: CGFloat
    let panelFrame: CGRect

    var rimMinX: CGFloat { min(rimFrontX, rimBackX) }
    var rimMaxX: CGFloat { max(rimFrontX, rimBackX) }
    var rimCenterX: CGFloat { (rimFrontX + rimBackX) * 0.5 }
    var backboardFaceX: CGFloat { edge == .right ? backboardRect.minX : backboardRect.maxX }
    var rimPosts: [CGPoint] { [CGPoint(x: rimFrontX, y: rimY), CGPoint(x: rimBackX, y: rimY)] }

    static func make(on screen: ScreenMetrics, edge: DropEdge) -> HoopGeometry {
        let side: DropEdge = edge == .left ? .left : .right
        let vis = screen.visibleFrame
        let sf = screen.screenFrame
        let centerY = min(
            max(vis.minY + vis.height * 0.58, vis.minY + 130),
            vis.maxY - 120
        )
        let bbMinY = round(centerY - backboardHeight * 0.5)
        let bbX = side == .right ? (sf.maxX - backboardWidth) : sf.minX
        let backboardRect = CGRect(x: bbX, y: bbMinY, width: backboardWidth, height: backboardHeight)

        let rimY = bbMinY + 28
        let rimBackX: CGFloat
        let rimFrontX: CGFloat
        if side == .right {
            rimBackX = backboardRect.minX - 4
            rimFrontX = rimBackX - rimWidth
        } else {
            rimBackX = backboardRect.maxX + 4
            rimFrontX = rimBackX + rimWidth
        }

        let panelX = side == .right ? (sf.maxX - panelWidth) : sf.minX
        let rawPanelY = rimY - 76
        let panelY = round(min(max(rawPanelY, vis.minY), sf.maxY - panelHeight))
        let panelFrame = CGRect(x: round(panelX), y: panelY, width: panelWidth, height: panelHeight)

        return HoopGeometry(
            screenID: screen.screenID,
            edge: side,
            screenFrame: sf,
            visibleFrame: vis,
            backboardRect: backboardRect,
            rimY: rimY,
            rimFrontX: rimFrontX,
            rimBackX: rimBackX,
            panelFrame: panelFrame
        )
    }
}

struct BallPhysics {
    static let ballRadius: CGFloat = 22
    static let gravity: CGFloat = 2100
    static let airDrag: CGFloat = 0.22
    static let restitution: CGFloat = 0.60
    static let tangentialFriction: CGFloat = 0.88
    static let throwMinSpeed: CGFloat = 160
    static let maxSpeed: CGFloat = 2800
    static let wallBounceMinSpeed: CGFloat = 820
    static let floorBounceMinSpeed: CGFloat = 420
    static let maxBounces: Int = 8

    enum StepEvent: Equatable {
        case bounced(normal: CGVector, intensity: CGFloat)
        case scored
        case landed(placement: DropPlacement, screen: ScreenMetrics)
    }

    var position: CGPoint
    var velocity: CGVector
    var bounces: Int = 0
    var scoredThisThrow: Bool = false

    mutating func step(
        dt: CGFloat,
        screens: [ScreenMetrics],
        hoop: HoopGeometry? = nil
    ) -> [StepEvent] {
        guard !screens.isEmpty else { return [] }
        let clampedDt = min(max(dt, 0.001), 1.0 / 30.0)
        let substeps = 2
        let subDt = clampedDt / CGFloat(substeps)
        var events: [StepEvent] = []

        for _ in 0..<substeps {
            let prev = position
            let dragFactor = max(0, 1 - Self.airDrag * subDt)
            velocity.dx *= dragFactor
            velocity.dy = (velocity.dy - Self.gravity * subDt) * dragFactor
            position.x += velocity.dx * subDt
            position.y += velocity.dy * subDt

            if let hoop {
                if let bounce = collideHoop(hoop: hoop) {
                    events.append(bounce)
                }
                if !scoredThisThrow && prev.y >= hoop.rimY && position.y < hoop.rimY {
                    let denom = prev.y - position.y
                    let t = denom > 0.0001 ? (prev.y - hoop.rimY) / denom : 0.5
                    let crossX = prev.x + (position.x - prev.x) * t
                    if crossX >= hoop.rimMinX + 4 && crossX <= hoop.rimMaxX - 4 {
                        scoredThisThrow = true
                        velocity.dx *= 0.48
                        velocity.dy = max(velocity.dy * 0.62, -460)
                        events.append(.scored)
                    }
                }
            }

            let screen = Self.screenContaining(point: position, screens: screens)
            if let edgeEvent = collideScreenBounds(screen: screen, screens: screens, hoop: hoop) {
                events.append(edgeEvent)
                if case .landed = edgeEvent {
                    return events
                }
            }
        }

        return events
    }

    private mutating func collideHoop(hoop: HoopGeometry) -> StepEvent? {
        let r = Self.ballRadius
        let bb = hoop.backboardRect

        if position.y >= bb.minY - r * 0.4 && position.y <= bb.maxY + r * 0.4 {
            let isRight = hoop.edge == .right
            let hit = isRight
                ? (position.x + r > bb.minX && position.x < bb.maxX && velocity.dx > 0)
                : (position.x - r < bb.maxX && position.x > bb.minX && velocity.dx < 0)
            if hit {
                let nx: CGFloat = isRight ? -1 : 1
                let impact = abs(velocity.dx)
                position.x = hoop.backboardFaceX + nx * r
                velocity.dx = nx * impact * 0.72
                velocity.dy *= 0.92
                return .bounced(normal: CGVector(dx: nx, dy: 0), intensity: min(1, impact / 1200))
            }
        }

        for post in hoop.rimPosts {
            let dx = position.x - post.x
            let dy = position.y - post.y
            let dist = hypot(dx, dy)
            let minDist = r + HoopGeometry.rimPostRadius
            if dist > 0.001 && dist < minDist {
                let nx = dx / dist
                let ny = dy / dist
                position.x = post.x + nx * minDist
                position.y = post.y + ny * minDist
                let vn = velocity.dx * nx + velocity.dy * ny
                if vn < 0 {
                    let bounceScale: CGFloat = 1 + 0.58
                    velocity.dx -= bounceScale * vn * nx
                    velocity.dy -= bounceScale * vn * ny
                    return .bounced(normal: CGVector(dx: nx, dy: ny), intensity: min(1, abs(vn) / 1100))
                }
            }
        }

        return nil
    }

    private mutating func collideScreenBounds(
        screen: ScreenMetrics,
        screens: [ScreenMetrics],
        hoop: HoopGeometry?
    ) -> StepEvent? {
        let r = Self.ballRadius
        let sf = screen.screenFrame
        let vis = screen.visibleFrame

        var sideHit: (edge: DropEdge, wallX: CGFloat, nx: CGFloat)?
        if position.x - r <= sf.minX && velocity.dx < 0 {
            sideHit = (.left, sf.minX + r, 1)
        } else if position.x + r >= sf.maxX && velocity.dx > 0 {
            sideHit = (.right, sf.maxX - r, -1)
        }
        if let side = sideHit, !Self.hasAdjacentScreen(from: screen, edge: side.edge, at: position, screens: screens) {
            let impact = abs(velocity.dx)
            let nearHoop = hoop.map {
                $0.screenID == screen.screenID && $0.edge == side.edge
                    && position.y >= $0.backboardRect.minY - r && position.y <= $0.backboardRect.maxY + r
            } ?? false
            position.x = side.wallX
            if !nearHoop && (impact < Self.wallBounceMinSpeed || bounces >= Self.maxBounces) {
                let frac = Self.verticalFraction(y: position.y, visible: vis)
                return .landed(placement: DropPlacement(edge: side.edge, fraction: frac, screenID: screen.screenID), screen: screen)
            }
            velocity.dx = side.nx * impact * Self.restitution
            velocity.dy *= Self.tangentialFriction
            bounces += 1
            return .bounced(normal: CGVector(dx: side.nx, dy: 0), intensity: min(1, impact / 1400))
        }

        if position.y + r >= sf.maxY && velocity.dy > 0,
           !Self.hasAdjacentScreen(from: screen, edge: .top, at: position, screens: screens) {
            let impact = abs(velocity.dy)
            let inNotch = Self.overlapsHardwareNotch(x: position.x, screen: screen)
            position.y = sf.maxY - r
            if (inNotch && impact < 1350) || impact < Self.wallBounceMinSpeed || bounces >= Self.maxBounces {
                if inNotch {
                    return .landed(placement: DropPlacement(edge: .notch, fraction: 0.5, screenID: screen.screenID), screen: screen)
                }
                let frac = Self.horizontalFraction(x: position.x, visible: vis)
                let raw = DropPlacement(edge: .top, fraction: frac, screenID: screen.screenID)
                return .landed(placement: Self.normalizePlacement(raw, on: screen), screen: screen)
            }
            velocity.dy = -impact * Self.restitution
            velocity.dx *= Self.tangentialFriction
            bounces += 1
            return .bounced(normal: CGVector(dx: 0, dy: -1), intensity: min(1, impact / 1400))
        }

        let floorY = screen.bottomFloorY
        if position.y - r <= floorY && velocity.dy < 0,
           !Self.hasAdjacentScreen(from: screen, edge: .bottom, at: position, screens: screens) {
            let impact = abs(velocity.dy)
            position.y = floorY + r
            if impact < Self.floorBounceMinSpeed || bounces >= Self.maxBounces {
                let frac = Self.horizontalFraction(x: position.x, visible: vis)
                return .landed(placement: DropPlacement(edge: .bottom, fraction: frac, screenID: screen.screenID), screen: screen)
            }
            velocity.dy = impact * Self.restitution
            velocity.dx *= 0.84
            bounces += 1
            return .bounced(normal: CGVector(dx: 0, dy: 1), intensity: min(1, impact / 1400))
        }

        return nil
    }

    static func isInNotchCaptureZone(point: CGPoint, screen: ScreenMetrics) -> Bool {
        guard screen.hasNotch else { return false }
        let minY = screen.screenFrame.maxY - screen.notchHeight - 36
        return overlapsHardwareNotch(x: point.x, screen: screen) && point.y >= minY
    }

    static func shouldLockToNotchOnRelease(point: CGPoint, screen: ScreenMetrics) -> Bool {
        isInNotchCaptureZone(point: point, screen: screen)
    }

    static func overlapsHardwareNotch(x: CGFloat, screen: ScreenMetrics, halfItemWidth: CGFloat = 38) -> Bool {
        guard screen.hasNotch else { return false }
        let exclusionHalf = screen.notchWidth * 0.5 + halfItemWidth + 16
        return abs(x - screen.notchCenterX) <= exclusionHalf
    }

    static func normalizePlacement(_ placement: DropPlacement, on screen: ScreenMetrics) -> DropPlacement {
        if placement.edge == .notch && !screen.hasNotch {
            return DropPlacement(edge: .top, fraction: 0.5, screenID: screen.screenID)
        }
        guard placement.edge == .top, screen.hasNotch else { return placement }
        let centerX = screen.visibleFrame.minX + placement.fraction * screen.visibleFrame.width
        if overlapsHardwareNotch(x: centerX, screen: screen) {
            return DropPlacement(edge: .notch, fraction: 0.5, screenID: screen.screenID)
        }
        return placement
    }

    static func verticalFraction(y: CGFloat, visible: CGRect) -> CGFloat {
        let raw = visible.height > 0 ? (visible.maxY - y) / visible.height : 0.5
        return min(0.92, max(0.08, raw))
    }

    static func horizontalFraction(x: CGFloat, visible: CGRect) -> CGFloat {
        let raw = visible.width > 0 ? (x - visible.minX) / visible.width : 0.5
        return min(0.92, max(0.08, raw))
    }

    static func screenContaining(point: CGPoint, screens: [ScreenMetrics]) -> ScreenMetrics {
        if let hit = screens.first(where: { $0.screenFrame.contains(point) }) {
            return hit
        }
        var best = screens[0]
        var bestDist = CGFloat.greatestFiniteMagnitude
        for screen in screens {
            let f = screen.screenFrame
            let cx = min(max(point.x, f.minX), f.maxX)
            let cy = min(max(point.y, f.minY), f.maxY)
            let d = hypot(point.x - cx, point.y - cy)
            if d < bestDist {
                bestDist = d
                best = screen
            }
        }
        return best
    }

    static func hasAdjacentScreen(
        from current: ScreenMetrics,
        edge: DropEdge,
        at point: CGPoint,
        screens: [ScreenMetrics]
    ) -> Bool {
        let a = current.screenFrame
        let tol: CGFloat = 6
        for other in screens where other.screenID != current.screenID {
            let b = other.screenFrame
            switch edge {
            case .left:
                if abs(b.maxX - a.minX) <= tol && point.y >= b.minY - 8 && point.y <= b.maxY + 8 { return true }
            case .right:
                if abs(b.minX - a.maxX) <= tol && point.y >= b.minY - 8 && point.y <= b.maxY + 8 { return true }
            case .top:
                if abs(b.minY - a.maxY) <= tol && point.x >= b.minX - 8 && point.x <= b.maxX + 8 { return true }
            case .bottom:
                if abs(b.maxY - a.minY) <= tol && point.x >= b.minX - 8 && point.x <= b.maxX + 8 { return true }
            case .notch:
                break
            }
        }
        return false
    }
}
