import AppKit
import SwiftUI

@MainActor
public final class NotchWidgetFallbackController {
    public static let shared = NotchWidgetFallbackController()

    private var panel: NSPanel?
    private let model = NotchWidgetFallbackModel()
    private var expandedContentHeight: CGFloat = 0
    private var lastFridayEdge: DropEdge = .notch

    private init() {}

    func sync(state: AppState, fridayEdge: DropEdge, screen: ScreenMetrics) {
        let shouldShow: Bool
        if let notchWidget = state.notchWidget,
           notchWidget.enabled,
           fridayEdge != .notch,
           notchWidget.hasAnyActivePresentation {
            shouldShow = true
        } else {
            shouldShow = false
        }

        model.state = state
        model.screen = screen
        lastFridayEdge = fridayEdge

        guard shouldShow, let notchWidget = state.notchWidget else {
            hide()
            return
        }

        let targetFrame = computeFrame(notchWidget: notchWidget, screen: screen)
        if let panel {
            panel.sharingType = notchWidget.hideFromScreenCapture ? .none : .readOnly
            if panel.frame != targetFrame {
                panel.setFrame(targetFrame, display: true, animate: false)
            }
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
        } else {
            let panel = NotchWidgetFallbackPanel(
                contentRect: targetFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
            panel.ignoresMouseEvents = false
            panel.hidesOnDeactivate = false
            panel.isMovable = false
            panel.sharingType = notchWidget.hideFromScreenCapture ? .none : .readOnly
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

            let host = NSHostingView(rootView: NotchWidgetFallbackRootView(model: model))
            host.sizingOptions = []
            host.autoresizingMask = [.width, .height]
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            panel.contentView = host
            panel.orderFrontRegardless()
            self.panel = panel
        }
    }

    fileprivate func setContentHeight(_ height: CGFloat) {
        guard abs(expandedContentHeight - height) > 0.5 else { return }
        expandedContentHeight = height
        sync(state: model.state, fridayEdge: lastFridayEdge, screen: model.screen)
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    public func remove() {
        panel?.close()
        panel = nil
    }

    private func computeFrame(notchWidget: NotchWidgetState, screen: ScreenMetrics) -> CGRect {
        let notchW = (screen.hasNotch ? screen.notchWidth : 170) + CGFloat(notchWidget.notchAdjustedWidth)
        let notchH = max(screen.notchHeight, 32) + CGFloat(notchWidget.notchAdjustedHeight)
        let ear: CGFloat
        let dropW: CGFloat
        let dropH: CGFloat

        if notchWidget.showsExpanded {
            ear = 12
            let bodyW: CGFloat
            switch notchWidget.expandedMode {
            case .nowPlaying: bodyW = max(330, notchW + 136)
            case .calendar: bodyW = max(436, notchW + 228)
            case .duo: bodyW = max(520, notchW + 310)
            }
            dropW = bodyW + ear * 2
            dropH = expandedContentHeight > 0 ? max(notchH, expandedContentHeight) : notchH + (notchWidget.expandedMode == .nowPlaying ? 142 : 178)
        } else if notchWidget.showsPeek {
            ear = 11
            dropW = max(notchW + 156, 356) + ear * 2
            dropH = notchH + 54
        } else if notchWidget.showsHUD {
            ear = 10
            dropW = notchW + 200 + ear * 2
            dropH = notchH
        } else {
            ear = 10
            dropW = notchW + 90 + ear * 2
            dropH = notchH
        }

        let x = round(screen.screenFrame.midX - dropW * 0.5)
        let y = screen.screenFrame.maxY - dropH
        return CGRect(x: x, y: y, width: dropW, height: dropH)
    }
}

@MainActor
private final class NotchWidgetFallbackModel: ObservableObject {
    @Published var state: AppState = AppState.shared
    @Published var screen: ScreenMetrics = .fallback
}

private final class NotchWidgetFallbackPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private struct NotchWidgetFallbackRootView: View {
    @ObservedObject var model: NotchWidgetFallbackModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let notchWidget = model.state.notchWidget, notchWidget.enabled {
            let notchW = model.screen.hasNotch ? model.screen.notchWidth : 170
            let notchH = max(model.screen.notchHeight, 32)
            let ear: CGFloat = notchWidget.showsExpanded ? 12 : (notchWidget.showsPeek ? 11 : 10)
            let outR: CGFloat = notchWidget.showsExpanded ? 24 : (notchWidget.showsPeek ? 18 : 14)
            let shape = DockedDropShape(edge: .notch, earRadius: ear, outerCornerRadius: outR)
            let contour = DockedDropContourShape(edge: .notch, earRadius: ear, outerCornerRadius: outR)

            GeometryReader { geo in
                ZStack {
                    shape.fill(IslandTheme.Colors.surface)
                    contour.stroke(IslandTheme.Colors.rimNeutral, lineWidth: 0.75)

                    if notchWidget.showsExpanded {
                        NotchWidgetExpandedContent(
                            notchWidget: notchWidget,
                            notchWidth: notchW,
                            notchHeight: notchH,
                            earRadius: ear,
                            dropWidth: geo.size.width,
                            showsFridayEyes: false,
                            contentShown: true,
                            reduceMotion: reduceMotion,
                            onFaceClick: {},
                            onAction: { action, payload in
                                model.state.performNotchWidgetAction(action, payload)
                            },
                            onContentHeight: { NotchWidgetFallbackController.shared.setContentHeight($0) },
                            faceView: { EmptyView() }
                        )
                    } else if notchWidget.showsPeek {
                        NotchWidgetPeekContent(
                            notchWidget: notchWidget,
                            notchWidth: notchW,
                            notchHeight: notchH,
                            earRadius: ear,
                            dropWidth: geo.size.width,
                            showsFridayEyes: false,
                            reduceMotion: reduceMotion,
                            onTapBody: {
                                model.state.performNotchWidgetAction("expand", ["open": true])
                            },
                            onDismiss: {
                                model.state.performNotchWidgetAction("dismiss_peek", [:])
                            },
                            onAction: { action, payload in
                                model.state.performNotchWidgetAction(action, payload)
                            },
                            faceView: { EmptyView() }
                        )
                    } else if notchWidget.showsHUD {
                        NotchWidgetHUDContent(
                            notchWidget: notchWidget,
                            notchWidth: notchW,
                            notchHeight: notchH,
                            earRadius: ear,
                            dropWidth: geo.size.width,
                            showsFridayEyes: false,
                            reduceMotion: reduceMotion,
                            faceView: { EmptyView() }
                        )
                    } else {
                        compactStandalone(notchWidget: notchWidget, notchW: notchW, notchH: notchH, ear: ear, dropW: geo.size.width)
                    }
                }
                .clipShape(shape)
            }
        }
    }

    private func compactStandalone(notchWidget: NotchWidgetState, notchW: CGFloat, notchH: CGFloat, ear: CGFloat, dropW: CGFloat) -> some View {
        let bodyW = max(0, dropW - ear * 2)
        let wingW = max(0, (bodyW - notchW) * 0.5)
        return HStack(spacing: 0) {
            Color.clear
                .frame(width: wingW, height: notchH)
                .overlay {
                    if notchWidget.nowPlayingEnabled && notchWidget.media.active {
                        NotchWidgetArtworkView(media: notchWidget.media, size: 18, cornerRadius: 5, showGlow: false)
                    } else if notchWidget.focusEnabled && notchWidget.focus.active {
                        Image(systemName: notchWidget.focus.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(notchWidgetHex: notchWidget.focus.colorHex))
                    }
                }
                .clipped()
            Color.clear.frame(width: min(notchW, bodyW))
            Color.clear
                .frame(width: wingW, height: notchH)
                .overlay {
                    if notchWidget.nowPlayingEnabled && notchWidget.media.active && notchWidget.liveWaveform {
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
                    } else if notchWidget.focusEnabled && notchWidget.focus.active {
                        Image(systemName: notchWidget.focus.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(notchWidgetHex: notchWidget.focus.colorHex))
                    }
                }
                .clipped()
        }
        .padding(.horizontal, ear)
        .frame(height: notchH)
        .contentShape(Rectangle())
        .onTapGesture {
            model.state.performNotchWidgetAction("expand", ["open": true])
        }
    }
}
