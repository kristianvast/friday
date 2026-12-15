import CoreGraphics
import XCTest
@testable import FridayUI

final class NotchWidgetTests: XCTestCase {
    private func makeNotchScreen() -> ScreenMetrics {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = CGRect(x: 0, y: 64, width: 1512, height: 881)
        return ScreenMetrics(
            screenID: "notch-test",
            hasNotch: true,
            notchWidth: 185,
            notchHeight: 37,
            screenFrame: frame,
            visibleFrame: visible,
            notchCenterX: frame.midX
        )
    }

    func testNotchWidgetStateParsesFromPluginJSON() {
        let json: [String: Any] = [
            "enabled": true,
            "expanded": true,
            "expanded_mode": "duo",
            "live_waveform": true,
            "waveform_style": "gradient",
            "hud_enabled": true,
            "hud_progress_style": "decibel",
            "calendar_authorized": true,
            "media": [
                "active": true,
                "is_playing": true,
                "title": "Midnight City",
                "artist": "M83",
                "duration": 240.0,
                "elapsed": 120.0,
                "artwork_color_hex": "#F43F5E",
                "waveform": [0.2, 0.6, 0.8, 0.5, 0.3],
            ],
            "hud": [
                "active": true,
                "kind": "brightness",
                "value": 0.75,
                "muted": false,
                "label": "Display",
                "icon": "sun.max.fill",
                "sequence": 4,
            ],
            "peek": [
                "active": true,
                "id": "peek-1",
                "kind": "bluetooth",
                "title": "AirPods Pro",
                "subtitle": "Connected",
                "icon": "airpodspro",
                "color_hex": "#34D399",
                "battery_percent": 92,
                "sequence": 2,
            ],
            "events": [
                [
                    "id": "ev-1",
                    "title": "Standup",
                    "start_time": 1_800_000_000.0,
                    "end_time": 1_800_001_800.0,
                    "color_hex": "#38BDF8",
                    "meeting_url": "https://meet.google.com/xyz",
                    "meeting_label": "Meet",
                ],
            ],
        ]

        let parsed = NotchWidgetState.from(json)
        XCTAssertTrue(parsed.enabled)
        XCTAssertTrue(parsed.showsExpanded)
        XCTAssertEqual(parsed.expandedMode, .duo)
        XCTAssertEqual(parsed.media.title, "Midnight City")
        XCTAssertEqual(parsed.media.progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(parsed.hud.kind, "brightness")
        XCTAssertEqual(parsed.hud.sequence, 4)
        XCTAssertEqual(parsed.peek.batteryPercent, 92)
        XCTAssertEqual(parsed.events.count, 1)
        XCTAssertEqual(parsed.events.first?.meetingLabel, "Meet")
    }

    @MainActor
    func testUnifiedNotchLayoutExpandsCleanlyForHUDPeekAndDuo() {
        let screen = makeNotchScreen()
        let placement = DropPlacement(edge: .notch, fraction: 0.5, screenID: screen.screenID)
        let state = AppState()
        let model = IslandModel(placement: placement, screen: screen)

        let baseline = IslandSurfaceLayout.resolve(state: state, model: model)

        state.notchWidget = NotchWidgetState(
            enabled: true,
            media: NotchWidgetMediaState(active: true, isPlaying: true, title: "Song", artist: "Artist")
        )
        let compactLive = IslandSurfaceLayout.resolve(state: state, model: model)
        XCTAssertGreaterThan(compactLive.dropWidth, baseline.dropWidth)
        XCTAssertEqual(compactLive.dropHeight, baseline.dropHeight)

        state.notchWidget?.hud = NotchWidgetHUDState(active: true, kind: "volume", value: 0.7, sequence: 1)
        model.canvasMode = .notchWidgetHUD
        let hudLayout = IslandSurfaceLayout.resolve(state: state, model: model)
        XCTAssertGreaterThan(hudLayout.dropWidth, compactLive.dropWidth)
        XCTAssertEqual(hudLayout.dropHeight, screen.notchHeight)

        state.notchWidget?.hud.active = false
        state.notchWidget?.peek = NotchWidgetPeekState(active: true, id: "p1", kind: "calendar", title: "Design Sync", sequence: 1)
        model.canvasMode = .notchWidgetPeek
        let peekLayout = IslandSurfaceLayout.resolve(state: state, model: model)
        XCTAssertEqual(peekLayout.dropHeight, screen.notchHeight + 54)

        state.notchWidget?.peek = NotchWidgetPeekState(active: true, id: "p2", kind: "bluetooth", title: "AirPods Pro", sequence: 2)
        let wingsLayout = IslandSurfaceLayout.resolve(state: state, model: model)
        XCTAssertEqual(wingsLayout.dropHeight, screen.notchHeight)
        XCTAssertLessThan(wingsLayout.dropWidth, hudLayout.dropWidth)

        state.notchWidget?.peek.active = false
        state.notchWidget?.expanded = true
        state.notchWidget?.expandedMode = .duo
        model.canvasMode = .notchWidgetExpanded
        let duoLayout = IslandSurfaceLayout.resolve(state: state, model: model)
        XCTAssertEqual(duoLayout.dropHeight, screen.notchHeight + 178)
        XCTAssertGreaterThan(duoLayout.dropWidth, 515)

        model.notchWidgetExpandedContentHeight = 263
        XCTAssertEqual(IslandSurfaceLayout.resolve(state: state, model: model).dropHeight, 263)
        model.notchWidgetExpandedContentHeight = 0

        state.notchWidget?.expandedMode = .nowPlaying
        let musicLayout = IslandSurfaceLayout.resolve(state: state, model: model)
        XCTAssertLessThan(musicLayout.dropWidth, duoLayout.dropWidth)
        XCTAssertEqual(musicLayout.dropHeight, screen.notchHeight + 142)

        state.notchWidget?.expandedMode = .calendar
        state.notchWidget?.alwaysShowMonthView = true
        let calLayout = IslandSurfaceLayout.resolve(state: state, model: model)
        XCTAssertEqual(calLayout.dropHeight, screen.notchHeight + 178)

        state.notchWidget?.hideWhileGaming = true
        state.notchWidget?.isGaming = true
        let gamingYield = IslandSurfaceLayout.resolve(state: state, model: model)
        XCTAssertEqual(gamingYield.dropHeight, screen.notchHeight)

        state.notchWidget?.isGaming = false
        state.phase = .listening
        let voiceYield = IslandSurfaceLayout.resolve(state: state, model: model)
        XCTAssertEqual(voiceYield.dropHeight, screen.notchHeight)
    }
}
