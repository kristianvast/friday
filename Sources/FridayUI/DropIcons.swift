import SwiftUI

enum DropIconKind: Equatable {
    case chat
    case dashboard
    case newChat
    case expand
    case sendArrow
    case close
    case screenshot

    init(action: DropAction) {
        switch action {
        case .chat: self = .chat
        case .dashboard: self = .dashboard
        }
    }
}

struct DropIconShape: Shape {
    let kind: DropIconKind

    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 16
        let sy = rect.height / 16
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }
        var path = Path()
        switch kind {
        case .chat:
            path.move(to: p(13.4, 7.9))
            path.addCurve(to: p(8, 2.5), control1: p(13.4, 4.9), control2: p(11, 2.5))
            path.addCurve(to: p(2.6, 7.9), control1: p(5, 2.5), control2: p(2.6, 4.9))
            path.addCurve(to: p(3.4, 10.7), control1: p(2.6, 8.9), control2: p(2.9, 9.9))
            path.addLine(to: p(2.6, 13.4))
            path.addLine(to: p(5.4, 12.6))
            path.addCurve(to: p(8, 13.3), control1: p(6.2, 13.05), control2: p(7.1, 13.3))
            path.addCurve(to: p(13.4, 7.9), control1: p(11, 13.3), control2: p(13.4, 10.9))
            path.closeSubpath()

        case .dashboard:
            let r = CGSize(width: 1.0 * sx, height: 1.0 * sy)
            for (x, y) in [(2.6, 2.6), (8.9, 2.6), (2.6, 8.9), (8.9, 8.9)] {
                path.addRoundedRect(
                    in: CGRect(x: rect.minX + x * sx, y: rect.minY + y * sy, width: 4.5 * sx, height: 4.5 * sy),
                    cornerSize: r
                )
            }

        case .expand:
            path.move(to: p(9.6, 3.2))
            path.addLine(to: p(12.8, 3.2))
            path.addLine(to: p(12.8, 6.4))
            path.move(to: p(12.8, 3.2))
            path.addLine(to: p(9.2, 6.8))
            path.move(to: p(6.4, 12.8))
            path.addLine(to: p(3.2, 12.8))
            path.addLine(to: p(3.2, 9.6))
            path.move(to: p(3.2, 12.8))
            path.addLine(to: p(6.8, 9.2))

        case .newChat:
            path.move(to: p(8, 3.0))
            path.addLine(to: p(8, 13.0))
            path.move(to: p(3.0, 8))
            path.addLine(to: p(13.0, 8))

        case .sendArrow:
            path.move(to: p(8, 12.4))
            path.addLine(to: p(8, 3.6))
            path.move(to: p(4.3, 7.1))
            path.addLine(to: p(8, 3.4))
            path.addLine(to: p(11.7, 7.1))

        case .close:
            path.move(to: p(4.5, 4.5))
            path.addLine(to: p(11.5, 11.5))
            path.move(to: p(11.5, 4.5))
            path.addLine(to: p(4.5, 11.5))

        case .screenshot:
            for corner in [[p(2.8, 5.6), p(2.8, 2.8), p(5.6, 2.8)], [p(10.4, 2.8), p(13.2, 2.8), p(13.2, 5.6)],
                           [p(13.2, 10.4), p(13.2, 13.2), p(10.4, 13.2)], [p(5.6, 13.2), p(2.8, 13.2), p(2.8, 10.4)]] {
                path.addLines(corner)
            }
            path.addEllipse(in: CGRect(origin: p(5.9, 5.9), size: CGSize(width: 4.2 * sx, height: 4.2 * sy)))
        }
        return path
    }
}

struct DropIcon: View {
    let kind: DropIconKind
    var size: CGFloat = IslandTheme.Size.hoverIconGlyph
    var lineWidth: CGFloat = 1.5

    var body: some View {
        DropIconShape(kind: kind)
            .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}

struct DropTooltipBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(IslandTheme.Typography.tooltip)
            .foregroundStyle(IslandTheme.Colors.tooltipText)
            .lineLimit(1)
            .fixedSize()
            .padding(.vertical, IslandTheme.Spacing.tooltipV)
            .padding(.horizontal, IslandTheme.Spacing.tooltipH)
            .background(
                RoundedRectangle(cornerRadius: IslandTheme.Radius.tooltip, style: .continuous)
                    .fill(IslandTheme.Colors.tooltipFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: IslandTheme.Radius.tooltip, style: .continuous)
                            .strokeBorder(IslandTheme.Colors.tooltipBorder, lineWidth: 0.5)
                    )
            )
            .shadow(color: Color.black.opacity(0.28), radius: 5, x: 0, y: 2)
    }
}

struct PressScaleButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.92

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}
