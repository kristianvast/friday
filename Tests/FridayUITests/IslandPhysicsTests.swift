import CoreGraphics
import XCTest
@testable import FridayUI

final class IslandPhysicsTests: XCTestCase {
    private func makeScreen(
        id: String = "screen-1",
        frame: CGRect = CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleInsetBottom: CGFloat = 60,
        hasNotch: Bool = false
    ) -> ScreenMetrics {
        let visible = CGRect(
            x: frame.minX,
            y: frame.minY + visibleInsetBottom,
            width: frame.width,
            height: frame.height - visibleInsetBottom - 25
        )
        return ScreenMetrics(
            screenID: id,
            hasNotch: hasNotch,
            notchWidth: hasNotch ? 185 : 0,
            notchHeight: hasNotch ? 32 : 0,
            screenFrame: frame,
            visibleFrame: visible,
            notchCenterX: frame.midX
        )
    }

    func testDragTrackerReleaseVelocityAndPauseZero() {
        var tracker = DragTracker()
        tracker.reset(at: CGPoint(x: 100, y: 400), time: 1.00)
        tracker.record(CGPoint(x: 120, y: 410), at: 1.02)
        tracker.record(CGPoint(x: 150, y: 425), at: 1.04)
        tracker.record(CGPoint(x: 190, y: 445), at: 1.06)

        let v = tracker.releaseVelocity(at: 1.07)
        XCTAssertGreaterThan(v.dx, 1200)
        XCTAssertGreaterThan(v.dy, 600)
        XCTAssertLessThanOrEqual(hypot(v.dx, v.dy), BallPhysics.maxSpeed + 0.1)

        let paused = tracker.releaseVelocity(at: 1.20)
        XCTAssertEqual(paused, .zero)
    }

    func testDragTrackerShakeDetection() {
        var tracker = DragTracker()
        tracker.reset(at: CGPoint(x: 500, y: 500), time: 0.0)

        var triggered = false
        for i in 1...10 {
            let x = 500 + CGFloat(i) * 40
            if tracker.record(CGPoint(x: x, y: 500), at: Double(i) * 0.02) {
                triggered = true
            }
        }
        XCTAssertFalse(triggered)

        tracker.reset(at: CGPoint(x: 500, y: 500), time: 2.0)
        let smallJitter: [CGFloat] = [510, 495, 508, 494, 509, 496]
        for (idx, x) in smallJitter.enumerated() {
            if tracker.record(CGPoint(x: x, y: 500), at: 2.0 + Double(idx + 1) * 0.05) {
                triggered = true
            }
        }
        XCTAssertFalse(triggered)

        tracker.reset(at: CGPoint(x: 500, y: 500), time: 4.0)
        let shakeXs: [CGFloat] = [560, 480, 565, 475]
        for (idx, x) in shakeXs.enumerated() {
            if tracker.record(CGPoint(x: x, y: 500), at: 4.0 + Double(idx + 1) * 0.08) {
                triggered = true
            }
        }
        XCTAssertTrue(triggered)
    }

    func testThrowFromLeftLandsOnRightOrBottomNotReleaseNearest() {
        let screen = makeScreen()
        var ball = BallPhysics(
            position: CGPoint(x: 120, y: 620),
            velocity: CGVector(dx: 500, dy: 420)
        )

        var landed: DropPlacement?
        for _ in 0..<600 {
            let events = ball.step(dt: 1.0 / 120.0, screens: [screen])
            if case .landed(let placement, _) = events.last {
                landed = placement
                break
            }
        }

        XCTAssertNotNil(landed)
        XCTAssertNotEqual(landed?.edge, .left)
    }

    func testModerateWallImpactSticksImmediatelyAndFastImpactBouncesFirst() {
        let screen = makeScreen()

        var slowBall = BallPhysics(
            position: CGPoint(x: 1350, y: 520),
            velocity: CGVector(dx: 620, dy: 80)
        )
        var slowBounces = 0
        var slowLanded: DropPlacement?
        for _ in 0..<240 {
            for event in slowBall.step(dt: 1.0 / 120.0, screens: [screen]) {
                if case .bounced = event { slowBounces += 1 }
                if case .landed(let p, _) = event { slowLanded = p }
            }
            if slowLanded != nil { break }
        }
        XCTAssertEqual(slowBounces, 0)
        XCTAssertEqual(slowLanded?.edge, .right)

        var fastBall = BallPhysics(
            position: CGPoint(x: 1300, y: 560),
            velocity: CGVector(dx: 1600, dy: 250)
        )
        var fastBounces = 0
        var fastLanded: DropPlacement?
        for _ in 0..<1200 {
            for event in fastBall.step(dt: 1.0 / 120.0, screens: [screen]) {
                if case .bounced = event { fastBounces += 1 }
                if case .landed(let p, _) = event { fastLanded = p }
            }
            if fastLanded != nil { break }
        }
        XCTAssertGreaterThanOrEqual(fastBounces, 1)
        XCTAssertNotNil(fastLanded)
    }

    func testMultiMonitorSeamCrossing() {
        let leftScreen = makeScreen(id: "left", frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let rightScreen = makeScreen(id: "right", frame: CGRect(x: 1440, y: 0, width: 1440, height: 900))
        let screens = [leftScreen, rightScreen]

        var ball = BallPhysics(
            position: CGPoint(x: 1200, y: 600),
            velocity: CGVector(dx: 1400, dy: 300)
        )

        var crossedRightScreen = false
        var landed: DropPlacement?
        for _ in 0..<1200 {
            for event in ball.step(dt: 1.0 / 120.0, screens: screens) {
                if case .landed(let p, _) = event { landed = p }
            }
            if ball.position.x > 1500 {
                crossedRightScreen = true
            }
            if landed != nil { break }
        }

        XCTAssertTrue(crossedRightScreen)
        XCTAssertEqual(landed?.screenID, "right")
    }

    func testHoopSwishScoresOnceAndBackboardBounces() {
        let screen = makeScreen()
        let hoop = HoopGeometry.make(on: screen, edge: .right)

        var swishBall = BallPhysics(
            position: CGPoint(x: hoop.rimCenterX, y: hoop.rimY + 110),
            velocity: CGVector(dx: 0, dy: 0)
        )
        var scores = 0
        for _ in 0..<360 {
            for event in swishBall.step(dt: 1.0 / 120.0, screens: [screen], hoop: hoop) {
                if case .scored = event { scores += 1 }
            }
            if swishBall.position.y < hoop.rimY - 120 { break }
        }
        XCTAssertEqual(scores, 1)
        XCTAssertTrue(swishBall.scoredThisThrow)

        var bankBall = BallPhysics(
            position: CGPoint(x: hoop.backboardFaceX - 120, y: hoop.rimY + 60),
            velocity: CGVector(dx: 700, dy: 120)
        )
        var hitBackboard = false
        for _ in 0..<180 {
            for event in bankBall.step(dt: 1.0 / 120.0, screens: [screen], hoop: hoop) {
                if case .bounced(let normal, _) = event, normal.dx < -0.5 {
                    hitBackboard = true
                }
            }
            if hitBackboard { break }
        }
        XCTAssertTrue(hitBackboard)
    }

    func testMissedShotDoesNotScore() {
        let screen = makeScreen()
        let hoop = HoopGeometry.make(on: screen, edge: .right)

        var airball = BallPhysics(
            position: CGPoint(x: 400, y: 500),
            velocity: CGVector(dx: 220, dy: 260)
        )
        var scored = false
        var landed = false
        for _ in 0..<800 {
            for event in airball.step(dt: 1.0 / 120.0, screens: [screen], hoop: hoop) {
                if case .scored = event { scored = true }
                if case .landed = event { landed = true }
            }
            if landed { break }
        }
        XCTAssertFalse(scored)
        XCTAssertTrue(landed)
    }

    func testNotchCaptureOnTopCenterLanding() {
        let screen = makeScreen(hasNotch: true)
        var ball = BallPhysics(
            position: CGPoint(x: screen.notchCenterX, y: screen.screenFrame.maxY - 90),
            velocity: CGVector(dx: 0, dy: 640)
        )
        var landed: DropPlacement?
        for _ in 0..<240 {
            for event in ball.step(dt: 1.0 / 120.0, screens: [screen]) {
                if case .landed(let p, _) = event { landed = p }
            }
            if landed != nil { break }
        }
        XCTAssertEqual(landed?.edge, .notch)
    }

    func testShakeCentroidAndSecondaryScreenHoopGeometry() {
        let primary = makeScreen(id: "primary", frame: CGRect(x: 0, y: 0, width: 1728, height: 1117))
        let secondary = makeScreen(id: "secondary", frame: CGRect(x: 1728, y: 48, width: 1600, height: 1000))
        let screens = [primary, secondary]

        var tracker = DragTracker()
        tracker.reset(at: CGPoint(x: 1820, y: 500), time: 1.0)
        var shook = false
        let pts: [CGFloat] = [1900, 1790, 1890, 1720]
        for (i, x) in pts.enumerated() {
            if tracker.record(CGPoint(x: x, y: 500), at: 1.0 + Double(i + 1) * 0.08) {
                shook = true
            }
        }
        XCTAssertTrue(shook)
        let center = tracker.shakeCentroid(fallback: CGPoint(x: 1720, y: 500))
        let resolved = BallPhysics.screenContaining(point: center, screens: screens)
        XCTAssertEqual(resolved.screenID, "secondary")

        let hoop = HoopGeometry.make(on: secondary, edge: .right)
        XCTAssertEqual(hoop.screenID, "secondary")
        XCTAssertTrue(secondary.screenFrame.contains(hoop.panelFrame))
        XCTAssertGreaterThan(hoop.rimCenterX, secondary.screenFrame.minX)
        XCTAssertLessThan(hoop.rimCenterX, secondary.screenFrame.maxX)
    }

    func testDockFloorHiddenVsExtendedAndBottomLanding() {
        let sf = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let vis = CGRect(x: 0, y: 64, width: 1728, height: 1020)

        let hiddenDock = CGRect(x: 37, y: 1117, width: 1654, height: 58)
        XCTAssertEqual(
            DockFloor.bottomFloorY(screenFrame: sf, visibleFrame: vis, primaryMaxY: 1117, dockRectCG: hiddenDock),
            0
        )

        let partialDock = CGRect(x: 37, y: 1085, width: 1654, height: 58)
        XCTAssertEqual(
            DockFloor.bottomFloorY(screenFrame: sf, visibleFrame: vis, primaryMaxY: 1117, dockRectCG: partialDock),
            32
        )

        let extendedDock = CGRect(x: 37, y: 1053, width: 1654, height: 58)
        XCTAssertEqual(
            DockFloor.bottomFloorY(screenFrame: sf, visibleFrame: vis, primaryMaxY: 1117, dockRectCG: extendedDock),
            64
        )

        let hiddenScreen = ScreenMetrics(
            screenID: "main",
            hasNotch: true,
            notchWidth: 185,
            notchHeight: 32,
            screenFrame: sf,
            visibleFrame: vis,
            notchCenterX: sf.midX,
            bottomFloorY: 0
        )
        var ball = BallPhysics(position: CGPoint(x: 800, y: 60), velocity: CGVector(dx: 0, dy: -200))
        var landed: DropPlacement?
        for _ in 0..<120 {
            for event in ball.step(dt: 1.0 / 120.0, screens: [hiddenScreen]) {
                if case .landed(let p, _) = event { landed = p }
            }
            if landed != nil { break }
        }
        XCTAssertEqual(landed?.edge, .bottom)
        XCTAssertLessThanOrEqual(ball.position.y, BallPhysics.ballRadius + 1)
    }

    func testNotchReleaseLockAndTossedArcCatch() {
        let notched = makeScreen(id: "built-in", frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), hasNotch: true)

        let nearNotch = CGPoint(x: notched.notchCenterX + 40, y: notched.screenFrame.maxY - 50)
        XCTAssertTrue(BallPhysics.shouldLockToNotchOnRelease(point: nearNotch, screen: notched))

        let farFromNotch = CGPoint(x: 300, y: 500)
        XCTAssertFalse(BallPhysics.shouldLockToNotchOnRelease(point: farFromNotch, screen: notched))

        var tossed = BallPhysics(
            position: CGPoint(x: notched.notchCenterX - 180, y: notched.screenFrame.maxY - 220),
            velocity: CGVector(dx: 540, dy: 1120)
        )
        var landed: DropPlacement?
        for _ in 0..<240 {
            for event in tossed.step(dt: 1.0 / 120.0, screens: [notched]) {
                if case .landed(let p, _) = event { landed = p }
            }
            if landed != nil { break }
        }
        XCTAssertEqual(landed?.edge, .notch)
        XCTAssertEqual(landed?.screenID, "built-in")
    }

    func testTopPlacementBehindHardwareNotchPromotesToNotchWrap() {
        let notched = makeScreen(id: "built-in", frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), hasNotch: true)

        let behindNotch = DropPlacement(edge: .top, fraction: 0.4855, screenID: notched.screenID)
        let normalized = BallPhysics.normalizePlacement(behindNotch, on: notched)
        XCTAssertEqual(normalized.edge, .notch)
        XCTAssertEqual(normalized.fraction, 0.5)

        let farLeftTop = DropPlacement(edge: .top, fraction: 0.15, screenID: notched.screenID)
        XCTAssertEqual(BallPhysics.normalizePlacement(farLeftTop, on: notched).edge, .top)

        let external = makeScreen(id: "external", frame: CGRect(x: 1728, y: 48, width: 1600, height: 1000), hasNotch: false)
        let centerExternal = DropPlacement(edge: .top, fraction: 0.4855, screenID: external.screenID)
        XCTAssertEqual(BallPhysics.normalizePlacement(centerExternal, on: external).edge, .top)

        let notchOnExternal = BallPhysics.normalizePlacement(DropPlacement(edge: .notch, screenID: external.screenID), on: external)
        XCTAssertEqual(notchOnExternal.edge, .top)
        XCTAssertEqual(notchOnExternal.fraction, 0.5)
        XCTAssertEqual(BallPhysics.normalizePlacement(notchOnExternal, on: notched).edge, .notch)
    }
}
