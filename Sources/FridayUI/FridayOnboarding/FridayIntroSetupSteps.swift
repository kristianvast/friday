import SwiftUI

struct SkillSelectionStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    private let categories = ["Productivity", "Developer", "Creative", "Communication", "Media"]

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "What should Friday be good at?",
                subtitle: "We've pre-selected good first choices. Add more if you need custom Friday skills."
            )

            HStack(spacing: 6) {
                Circle()
                    .fill(state.pickedCursorColor.color)
                    .frame(width: 6, height: 6)
                Text("\(state.selectedSkillIDs.count) of \(FridayOnboardingCatalog.skills.count) selected")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.07))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
                    )
            )
            .padding(.top, 10)
            .padding(.bottom, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(categories, id: \.self) { category in
                        let items = FridayOnboardingCatalog.skills.filter { $0.category == category }
                        let activeInCategory = items.filter { state.selectedSkillIDs.contains($0.id) }.count

                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(category.uppercased())
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .tracking(0.7)
                                    .foregroundStyle(Color.white.opacity(0.42))
                                Spacer()
                                Text("\(activeInCategory)/\(items.count)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.42))
                            }

                            LazyVGrid(columns: columns, spacing: 8) {
                                ForEach(items) { skill in
                                    skillCard(skill)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.automatic)
            .mask(scrollFadeMask)

            Button("Continue", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
                .padding(.top, 12)
        }
    }

    private func skillCard(_ skill: FridayHermesSkill) -> some View {
        let isSelected = state.selectedSkillIDs.contains(skill.id)
        return Button {
            withAnimation(.spring(duration: 0.2, bounce: 0.16)) {
                if isSelected {
                    state.selectedSkillIDs.remove(skill.id)
                } else {
                    state.selectedSkillIDs.insert(skill.id)
                }
            }
            state.onPlaySound?("gel-pop-1.wav")
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? state.pickedCursorColor.color.opacity(0.22) : Color.white.opacity(0.08))
                            .frame(width: 22, height: 22)
                        FridayAssetIcon(
                            assetName: skill.assetName,
                            fallbackSymbol: skill.fallbackSymbol,
                            tint: .white,
                            size: 13.5
                        )
                    }

                    Text(skill.displayName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)

                    Spacer(minLength: 2)

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(isSelected ? state.pickedCursorColor.color : Color.white.opacity(0.22))
                }

                Text(skill.subtitle)
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.54))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? state.pickedCursorColor.color.opacity(0.16) : Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isSelected ? state.pickedCursorColor.color : Color.white.opacity(0.14),
                                lineWidth: isSelected ? 1.1 : 0.7
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

struct SubagentsInstallStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    private var allInstalled: Bool {
        state.installsDone.count == FridayOnboardingInstall.allCases.count
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 6)

            FridayBrandMark(color: state.pickedCursorColor.color, size: 46, asCursor: true, glowing: true)
                .padding(.bottom, 14)

            IntroHeaderBlock(
                title: "Built-in extensions",
                subtitle: allInstalled
                    ? "Installed and ready."
                    : "Included by default. Untick what you don't want; the rest installs in the background."
            )

            VStack(spacing: 8) {
                ForEach(FridayOnboardingInstall.allCases, id: \.self) { item in
                    componentRow(item)
                }
            }
            .padding(.top, 16)

            if !state.installStatus.isEmpty {
                Text(state.installStatus)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .padding(.top, 10)
            }

            Spacer(minLength: 16)

            Button("Continue", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
        }
    }

    private func componentRow(_ item: FridayOnboardingInstall) -> some View {
        let installed = state.installsDone.contains(item)
        let included = !state.installsSkipped.contains(item)
        return Button {
            withAnimation(.spring(duration: 0.2, bounce: 0.16)) {
                if included {
                    state.installsSkipped.insert(item)
                } else {
                    state.installsSkipped.remove(item)
                }
            }
            state.onPlaySound?("gel-pop-1.wav")
        } label: {
            rowLabel(item, installed: installed, included: included)
        }
        .buttonStyle(.plain)
        .disabled(installed || state.installsRunning)
    }

    private func rowLabel(_ item: FridayOnboardingInstall, installed: Bool, included: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                Text(item.subtitle)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            Spacer(minLength: 8)
            if installed {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(state.pickedCursorColor.color)
                    Text("Installed")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.82))
                }
            } else if state.installsRunning && included {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                    Text("Installing…")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.7))
                }
            } else {
                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(included ? state.pickedCursorColor.color : Color.white.opacity(0.22))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.7)
                )
        )
    }
}

struct ReadyToStartStepView: View {
    @ObservedObject var state: FridayOnboardingState

    private var selectedVoiceName: String {
        FridayOnboardingCatalog.voices.first(where: { $0.id == state.pickedVoiceID })?.name ?? "Aoede"
    }

    private var selectedLanguageName: String {
        FridayOnboardingCatalog.languages.first(where: { $0.code == state.pickedAppLanguageCode })?.native ?? "English"
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 6)

            FridayBrandMark(color: state.pickedCursorColor.color, size: 48, asCursor: true, glowing: true)
                .padding(.bottom, 14)

            IntroHeaderBlock(
                title: "Ready to start",
                subtitle: "I need a model to think with. Pick one."
            )

            summaryPillsGrid
                .padding(.top, 16)

            if let error = state.signInError, !error.isEmpty {
                Text(error)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color(red: 1, green: 0.48, blue: 0.48))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.red.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.red.opacity(0.32), lineWidth: 0.8)
                            )
                    )
                    .padding(.top, 10)
            }

            Spacer(minLength: 16)

            VStack(spacing: 9) {
                Button {
                    state.chooseModelPath(.signIn)
                } label: {
                    HStack(spacing: 8) {
                        FridayAssetIcon(
                            assetName: "google-logo",
                            fallbackSymbol: "g.circle.fill",
                            tint: .black,
                            size: 15
                        )
                        Text("Sign in with Google")
                    }
                    .frame(width: 224)
                }
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))

                HStack(spacing: 14) {
                    Toggle("Calendar", isOn: $state.connectCalendar)
                    Toggle("Gmail", isOn: $state.connectMail)
                    Button("Email instead") { state.chooseModelPath(.signInEmail) }
                        .buttonStyle(.plain)
                        .underline()
                }
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.7))

                Button {
                    state.chooseModelPath(.local)
                } label: {
                    Text("Install local models")
                        .frame(width: 224)
                }
                .buttonStyle(FridaySecondaryButtonStyle())

                Button {
                    state.chooseModelPath(.ownKey)
                } label: {
                    Text("Use my own API key")
                        .frame(width: 224)
                }
                .buttonStyle(FridaySecondaryButtonStyle())

                if let path = state.waitingForModel {
                    Text(path == .signIn || path == .signInEmail ? "Finish signing in in your browser." : "Finish in the dashboard. I continue when I can think.")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
            }
        }
    }

    private var summaryPillsGrid: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                summaryPill(label: "Color", value: state.pickedCursorColor.label) {
                    Circle()
                        .fill(state.pickedCursorColor.color)
                        .frame(width: 10, height: 10)
                        .shadow(color: state.pickedCursorColor.color.opacity(0.6), radius: 4)
                }

                summaryPill(label: "Voice", value: selectedVoiceName) {
                    Image(systemName: "waveform")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(state.pickedCursorColor.color)
                }
            }

            HStack(spacing: 8) {
                summaryPill(label: "Language", value: selectedLanguageName) {
                    Image(systemName: "globe")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(state.pickedCursorColor.color)
                }

                summaryPill(label: "Skills", value: "\(state.selectedSkillIDs.count) active") {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(state.pickedCursorColor.color)
                }
            }
        }
    }

    private func summaryPill<Icon: View>(label: String, value: String, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 8) {
            icon()
                .frame(width: 22, height: 22)
                .background(
                    Circle()
                        .fill(Color.white.opacity(0.08))
                )

            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.45))
                Text(value)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.7)
                )
        )
    }
}
