import AppKit
import SwiftUI

@MainActor
public final class NotchWidgetLockScreenController {
    public static let shared = NotchWidgetLockScreenController()

    private typealias CGSMainConnectionIDFn = @convention(c) () -> UInt32
    private typealias CGSSpaceCreateFn = @convention(c) (UInt32, Int32, CFDictionary?) -> UInt64
    private typealias CGSSpaceDestroyFn = @convention(c) (UInt32, UInt64) -> Void
    private typealias CGSSpaceSetAbsoluteLevelFn = @convention(c) (UInt32, UInt64, Int32) -> Int32
    private typealias CGSAddWindowsToSpacesFn = @convention(c) (UInt32, CFArray, CFArray) -> Void
    private typealias CGSRemoveWindowsFromSpacesFn = @convention(c) (UInt32, CFArray, CFArray) -> Void
    private typealias CGSShowSpacesFn = @convention(c) (UInt32, CFArray) -> Void
    private typealias CGSHideSpacesFn = @convention(c) (UInt32, CFArray) -> Void

    private var skyHandle: UnsafeMutableRawPointer?
    private var fnMainConn: CGSMainConnectionIDFn?
    private var fnSpaceCreate: CGSSpaceCreateFn?
    private var fnSpaceDestroy: CGSSpaceDestroyFn?
    private var fnSpaceSetLevel: CGSSpaceSetAbsoluteLevelFn?
    private var fnAddWindows: CGSAddWindowsToSpacesFn?
    private var fnRemoveWindows: CGSRemoveWindowsFromSpacesFn?
    private var fnShowSpaces: CGSShowSpacesFn?
    private var fnHideSpaces: CGSHideSpacesFn?
    private var symbolsLoaded = false

    private var panel: NSPanel?
    private var spaceID: UInt64 = 0
    private let model = NotchWidgetLockScreenModel()

    private init() {}

    public func sync(state: AppState) {
        model.state = state
        guard let notchWidget = state.notchWidget,
              notchWidget.enabled,
              notchWidget.enableLockScreen,
              (notchWidget.isScreenLocked || (notchWidget.isScreenSaver && notchWidget.lockScreenOnScreenSaver))
        else {
            hide()
            return
        }
        show(notchWidget: notchWidget)
    }

    private func loadSymbolsIfNeeded() {
        guard !symbolsLoaded else { return }
        symbolsLoaded = true
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
            ?? dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)
        guard let handle else { return }
        skyHandle = handle
        if let s = dlsym(handle, "CGSMainConnectionID") { fnMainConn = unsafeBitCast(s, to: CGSMainConnectionIDFn.self) }
        if let s = dlsym(handle, "CGSSpaceCreate") { fnSpaceCreate = unsafeBitCast(s, to: CGSSpaceCreateFn.self) }
        if let s = dlsym(handle, "CGSSpaceDestroy") { fnSpaceDestroy = unsafeBitCast(s, to: CGSSpaceDestroyFn.self) }
        if let s = dlsym(handle, "CGSSpaceSetAbsoluteLevel") { fnSpaceSetLevel = unsafeBitCast(s, to: CGSSpaceSetAbsoluteLevelFn.self) }
        if let s = dlsym(handle, "CGSAddWindowsToSpaces") { fnAddWindows = unsafeBitCast(s, to: CGSAddWindowsToSpacesFn.self) }
        if let s = dlsym(handle, "CGSRemoveWindowsFromSpaces") { fnRemoveWindows = unsafeBitCast(s, to: CGSRemoveWindowsFromSpacesFn.self) }
        if let s = dlsym(handle, "CGSShowSpaces") { fnShowSpaces = unsafeBitCast(s, to: CGSShowSpacesFn.self) }
        if let s = dlsym(handle, "CGSHideSpaces") { fnHideSpaces = unsafeBitCast(s, to: CGSHideSpacesFn.self) }
    }

    private func show(notchWidget: NotchWidgetState) {
        loadSymbolsIfNeeded()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let width: CGFloat = 340
        let height: CGFloat = notchWidget.media.active ? 228 : 112
        let frame = CGRect(
            x: round(screen.frame.midX - width * 0.5),
            y: round(screen.frame.minY + screen.frame.height * 0.22),
            width: width,
            height: height
        )

        if let panel {
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if !panel.isVisible { panel.orderFrontRegardless() }
            return
        }

        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

        let host = NSHostingView(rootView: NotchWidgetLockScreenWidgetsView(model: model))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.orderFrontRegardless()
        self.panel = panel

        if let conn = fnMainConn?(),
           let created = fnSpaceCreate?(conn, 1, nil),
           created != 0 {
            spaceID = created
            _ = fnSpaceSetLevel?(conn, created, 400)
            let winArr = [NSNumber(value: panel.windowNumber)] as CFArray
            let spaceArr = [NSNumber(value: created)] as CFArray
            fnAddWindows?(conn, winArr, spaceArr)
            fnShowSpaces?(conn, spaceArr)
        }
    }

    public func hide() {
        if let panel, spaceID != 0, let conn = fnMainConn?() {
            let winArr = [NSNumber(value: panel.windowNumber)] as CFArray
            let spaceArr = [NSNumber(value: spaceID)] as CFArray
            fnRemoveWindows?(conn, winArr, spaceArr)
            fnHideSpaces?(conn, spaceArr)
            fnSpaceDestroy?(conn, spaceID)
            spaceID = 0
        }
        panel?.close()
        panel = nil
    }
}

@MainActor
final class NotchWidgetLockScreenModel: ObservableObject {
    @Published var state: AppState = AppState.shared
}

struct NotchWidgetLockScreenWidgetsView: View {
    @ObservedObject var model: NotchWidgetLockScreenModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let notchWidget = model.state.notchWidget {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    if notchWidget.lockScreenWeather && notchWidget.weather.available {
                        widgetPill {
                            HStack(spacing: 5) {
                                Image(systemName: notchWidget.weather.symbol)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(NotchWidgetPalette.amberBrighter)
                                Text("\(Int(notchWidget.weather.temperatureC.rounded()))°")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                                if notchWidget.weather.precipitationChance >= 20 {
                                    Text("\(notchWidget.weather.precipitationChance)%")
                                        .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                                        .foregroundStyle(NotchWidgetPalette.skyBright)
                                }
                            }
                        }
                    }

                    if notchWidget.lockScreenFocus && notchWidget.focus.active {
                        widgetPill {
                            HStack(spacing: 5) {
                                Image(systemName: notchWidget.focus.symbol)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color(notchWidgetHex: notchWidget.focus.colorHex))
                                Text(notchWidget.focus.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                            }
                        }
                    }

                    if notchWidget.lockScreenBattery && notchWidget.battery.hasBattery {
                        widgetPill {
                            HStack(spacing: 4) {
                                Image(systemName: notchWidget.battery.isCharging ? "bolt.fill" : "battery.100")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(notchWidget.battery.isCharging ? NotchWidgetPalette.charging : Color.white.opacity(0.85))
                                Text("\(notchWidget.battery.percentage)%")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                            }
                        }
                    }
                }

                if notchWidget.lockScreenCalendar, let next = notchWidget.events.first {
                    widgetPill {
                        HStack(spacing: 6) {
                            Capsule()
                                .fill(Color(notchWidgetHex: next.colorHex))
                                .frame(width: 3, height: 14)
                            Text(next.title)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(Self.shortTime(next.startTime))
                                .font(.system(size: 10.5, design: .rounded).monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.62))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }

                if notchWidget.media.active {
                    lockScreenPlayerCard(notchWidget: notchWidget)
                }
            }
            .padding(10)
            .foregroundStyle(Color.white)
        }
    }

    private func lockScreenPlayerCard(notchWidget: NotchWidgetState) -> some View {
        let media = notchWidget.media
        let accent = Color(notchWidgetHex: media.artworkColorHex)
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                NotchWidgetArtworkView(media: media, size: 46, cornerRadius: 10, showGlow: false)
                VStack(alignment: .leading, spacing: 2) {
                    NotchWidgetMarqueeText(
                        text: notchWidget.hideMediaTitleExtras ? media.cleanTitle : media.title,
                        font: .system(size: 13, weight: .semibold),
                        color: .white,
                        reduceMotion: reduceMotion
                    )
                    Text(media.artist)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.64))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                NotchWidgetWaveformView(
                    levels: media.waveform,
                    playing: media.isPlaying,
                    style: notchWidget.waveformStyle,
                    primaryHex: media.artworkColorHex,
                    secondaryHex: media.artworkSecondaryHex,
                    height: 15,
                    barWidth: 2.3,
                    spacing: 1.8,
                    reduceMotion: reduceMotion
                )
            }

            NotchWidgetMediaScrubber(
                progress: media.progress,
                duration: media.duration,
                active: true,
                accent: accent,
                reduceMotion: reduceMotion
            ) { pos in
                model.state.performNotchWidgetAction("media_seek", ["position": pos])
            }

            HStack(spacing: 22) {
                Button { model.state.performNotchWidgetAction("media_previous", [:]) } label: {
                    Image(systemName: "backward.fill").font(.system(size: 15, weight: .semibold))
                }.buttonStyle(.plain)
                Button { model.state.performNotchWidgetAction("media_toggle", [:]) } label: {
                    Image(systemName: media.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 20, weight: .bold))
                }.buttonStyle(.plain)
                Button { model.state.performNotchWidgetAction("media_next", [:]) } label: {
                    Image(systemName: "forward.fill").font(.system(size: 15, weight: .semibold))
                }.buttonStyle(.plain)
            }

            if notchWidget.lockScreenShowVolume {
                HStack(spacing: 6) {
                    Image(systemName: "speaker.fill").font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.6))
                    NotchWidgetMediaScrubber(
                        progress: notchWidget.currentVolume,
                        duration: 1.0,
                        active: true,
                        accent: Color.white,
                        reduceMotion: reduceMotion
                    ) { v in
                        model.state.performNotchWidgetAction("volume_set", ["value": v])
                    }
                    Image(systemName: "speaker.wave.3.fill").font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.6))
                }
            }
        }
        .padding(14)
        .background(lockSurface(style: notchWidget.lockScreenStyle))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(notchWidget.lockScreenStyle == "clear" ? 0.24 : 0.14), lineWidth: 0.75)
        )
    }

    private func widgetPill<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let style = model.state.notchWidget?.lockScreenStyle ?? "glass"
        return content()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(lockSurface(style: style))
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
    }

    @ViewBuilder
    private func lockSurface(style: String) -> some View {
        switch style {
        case "clear":
            Color.black.opacity(0.28)
        case "frosted":
            Rectangle().fill(.regularMaterial)
        default:
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(0.32)
            }
        }
    }

    private static func shortTime(_ ts: Double) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: Date(timeIntervalSince1970: ts))
    }
}
