import AppKit
import SwiftUI

struct FridayNotchCardShell<Content: View>: View {
    let fill: Color
    @ViewBuilder let content: () -> Content
    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity

    init(
        fill: Color = .black,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.fill = fill
        self.content = content
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let style = GlassStyle(rawValue: glassStyleRaw) ?? GlassSettings.defaultStyle
        content()
            .background(
                FridayGlassSurface(
                    shape: shape,
                    style: style,
                    clarity: glassClarity,
                    fallbackFill: fill,
                    fallbackBorder: Color.white.opacity(0.14),
                    fallbackBorderWidth: 1,
                    accentGlow: EyeColor.current.color,
                    accentGlowStrength: 0.10,
                    showsSpecularBorder: true
                )
            )
            .clipShape(shape)
            .shadow(color: Color.black.opacity(0.55), radius: 22, y: 10)
    }
}

public struct FridayNotchPermissionsView: View {
    @ObservedObject public var state: FridayOnboardingState

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var accent: Color { state.pickedCursorColor.color }

    public var body: some View {
        VStack(spacing: 12) {
            FridayNotchCardShell {
                Group {
                    switch state.notchCardPhase {
                    case .signedOut:
                        signedOutBlock
                    case .permissionIntro:
                        permissionIntroBlock
                    case .permissionActive:
                        permissionActiveCardBlock
                    case .ready:
                        readyBlock
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .animation(.spring(duration: 0.32, bounce: 0.16), value: state.notchCardPhase)
                .animation(.spring(duration: 0.30, bounce: 0.14), value: state.activePermissionStep)
            }
            .frame(maxWidth: 480)

            if state.showPermissionGuide && state.notchCardPhase == .permissionActive {
                PermissionGuideStripView(state: state)
                    .frame(maxWidth: 480)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var signedOutBlock: some View {
        VStack(spacing: 14) {
            FridayBrandMark(color: accent, size: 40, blinking: !state.cleanCaptureMode, glowing: true)

            VStack(spacing: 5) {
                Text("Meet Friday")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white)

                Text("Sign in to get started")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.64))
            }

            Button {
                state.completeLocalSignIn()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "person.crop.circle.badge.checkmark")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Sign in")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }

    private var permissionIntroBlock: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                FridayBrandMark(color: accent, size: 32, blinking: !state.cleanCaptureMode, glowing: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Need permissions to get started.")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text(state.permissionSteps.count > 3
                         ? "A few quick Mac permissions so I can hear you, see your screen, stay attached, and run your extensions."
                         : "Three quick Mac permissions so I can hear you, see your screen, and stay attached.")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.64))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                ForEach(state.permissionSteps) { step in
                    HStack(spacing: 6) {
                        Image(systemName: step.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accent)
                        Text(step.shortName)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.84))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                            )
                    )
                }
            }

            Button {
                state.advancePermissionFlow(simulateGrant: true)
            } label: {
                HStack(spacing: 7) {
                    Text("Continue")
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .bold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
        }
    }

    private var permissionActiveCardBlock: some View {
        let current = state.activePermissionStep
        let steps = state.permissionSteps
        let stepNumber = (steps.firstIndex(of: current) ?? 0) + 1

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 9) {
                FridayBrandMark(color: accent, size: 22, blinking: !state.cleanCaptureMode, glowing: true)

                Text("Step \(stepNumber) of \(steps.count)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.62))

                Spacer(minLength: 4)

                if steps.count <= 4 {
                    HStack(spacing: 5) {
                        ForEach(steps) { kind in
                            permissionChip(for: kind)
                        }
                    }
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(accent)
                        .frame(width: max(20, geo.size.width * CGFloat(stepNumber) / CGFloat(steps.count)))
                }
            }
            .frame(height: 3)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: current.symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(accent.opacity(0.16))
                        )
                    Text(current.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                }

                Text(current.explanation)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.74))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 7) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(FridayPaperPalette.successGreen)
                    Text(current.privacyLine)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                        )
                )

                if current == .screenRecording {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(FridayPaperPalette.warmHighlight)
                            Text("Click Quit & Reopen to finish Screen Recording.")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(FridayPaperPalette.warmHighlight)
                        }
                        Text("Normal macOS handoff after the toggle flips on. Friday reopens automatically and continues.")
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.64))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(FridayPaperPalette.warmHighlight.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(FridayPaperPalette.warmHighlight.opacity(0.24), lineWidth: 1)
                            )
                    )
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    )
            )

            HStack(spacing: 9) {
                Button {
                    state.requestActivePermission()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(current.actionTitle)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black, compact: true))

                Button {
                    openSystemSettings(for: current)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 11))
                        Text("System Settings")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.88))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7.5)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.08))
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)

                Button("Later") {
                    state.permissionAnswered(current)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.56))
            }
        }
    }

    private var readyBlock: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 32))
                .foregroundStyle(FridayPaperPalette.successGreen)

            Text("All permissions are ready.")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white)

            Button {
                state.advancePermissionFlow(simulateGrant: true)
            } label: {
                Text("Continue")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
        }
        .padding(.vertical, 4)
    }

    private func permissionChip(for kind: FridayPermissionStepKind) -> some View {
        let granted = state.grantedPermissions.contains(kind)
        let isActive = state.activePermissionStep == kind && !granted
        let fillColor: Color
        let borderColor: Color
        if granted {
            fillColor = FridayPaperPalette.successGreen.opacity(0.18)
            borderColor = FridayPaperPalette.successGreen.opacity(0.45)
        } else if isActive {
            fillColor = accent.opacity(0.22)
            borderColor = accent.opacity(0.55)
        } else {
            fillColor = Color.white.opacity(0.05)
            borderColor = Color.white.opacity(0.08)
        }

        return HStack(spacing: 4) {
            if granted {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(FridayPaperPalette.successGreen)
            } else {
                Circle()
                    .fill(isActive ? accent : Color.white.opacity(0.24))
                    .frame(width: 5.5, height: 5.5)
            }
            Text(kind.shortName)
                .font(.system(size: 11, weight: isActive || granted ? .semibold : .medium))
                .foregroundStyle(granted || isActive ? Color.white : Color.white.opacity(0.46))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(fillColor)
                .overlay(Capsule().strokeBorder(borderColor, lineWidth: 1))
        )
    }

    private func openSystemSettings(for kind: FridayPermissionStepKind) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(kind.settingsPane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct PermissionGuideStripView: View {
    @ObservedObject var state: FridayOnboardingState
    @State private var arrowPulse = false
    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false

    private var accent: Color { state.pickedCursorColor.color }
    private var step: FridayPermissionStepKind { state.activePermissionStep }
    private var isDragStep: Bool { step != .microphone }

    private var instructionText: String {
        if step == .microphone {
            return "I’m Friday — turn my toggle on above."
        }
        return "I’m Friday — drag me into the list above."
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accent.opacity(arrowPulse ? 0.28 : 0.16))
                    .frame(width: 32, height: 32)
                    .overlay(
                        Circle()
                            .strokeBorder(accent.opacity(0.45), lineWidth: 1)
                    )
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.white)
                    .offset(y: arrowPulse ? -2.5 : 1.5)
            }
            .shadow(color: accent.opacity(arrowPulse ? 0.42 : 0.16), radius: arrowPulse ? 8 : 3)

            Text(instructionText)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.white)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6)

            draggableBrandPill
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 16, y: 8)
        .onAppear {
            if !state.cleanCaptureMode {
                withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
                    arrowPulse = true
                }
            }
        }
    }

    private var draggableBrandPill: some View {
        HStack(spacing: 7) {
            FridayBrandMark(color: accent, size: 20, blinking: !state.cleanCaptureMode, glowing: true)
            Text("Friday")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.84))
                .overlay(
                    Capsule()
                        .strokeBorder(isDragging ? accent : accent.opacity(0.48), lineWidth: isDragging ? 1.5 : 1)
                )
        )
        .shadow(color: accent.opacity(isDragging ? 0.52 : 0.28), radius: isDragging ? 12 : 6, y: 2)
        .scaleEffect(isDragging ? 1.05 : 1.0)
        .offset(dragOffset)
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    guard isDragStep else { return }
                    isDragging = true
                    dragOffset = CGSize(
                        width: max(-36, min(36, value.translation.width * 0.45)),
                        height: max(-72, min(18, value.translation.height))
                    )
                }
                .onEnded { value in
                    guard isDragStep else { return }
                    let dropped = value.translation.height < -24
                    withAnimation(.spring(duration: 0.24, bounce: 0.22)) {
                        dragOffset = .zero
                        isDragging = false
                    }
                    if dropped {
                        completeGrant()
                    }
                }
        )
        .onTapGesture {
            completeGrant()
        }
    }

    private func completeGrant() {
        if isDragStep {
            state.guideDragCompleted = true
        }
        state.advancePermissionFlow(simulateGrant: true)
    }
}
