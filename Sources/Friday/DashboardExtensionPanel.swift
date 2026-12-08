import SwiftUI

struct ExtensionPanel: View {
    let item: Plugins.Installed
    let close: () -> Void
    @ObservedObject private var plugins = Plugins.shared
    @State private var problem: String?

    private var groups: [(title: String, settings: [Plugins.Setting])] {
        (plugins.settings[item.listing.id] ?? []).reduce(into: []) { groups, setting in
            if groups.last?.title == setting.section {
                groups[groups.count - 1].settings.append(setting)
            } else {
                groups.append((setting.section, [setting]))
            }
        }
    }

    var body: some View {
        DashboardScroll {
            HStack(spacing: FridayStyle.Space.sm) {
                Button(action: close) {
                    Label("Extensions", systemImage: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Text(item.listing.name).font(.headline)
                Text(item.listing.version).font(.caption).foregroundStyle(.secondary)
            }
            if let problem {
                Text(problem)
                    .font(.callout)
                    .foregroundStyle(FridayStyle.statusError)
            }
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                DashboardSection(group.title.isEmpty ? "Settings" : group.title) {
                    ForEach(Array(group.settings.enumerated()), id: \.element.id) { index, setting in
                        if index > 0 { DashboardDivider() }
                        row(setting)
                    }
                }
            }
        }
        .task(id: item.listing.id) { await plugins.refreshSettings(item.listing.id) }
    }

    private func row(_ setting: Plugins.Setting) -> some View {
        HStack(spacing: FridayStyle.Space.md) {
            VStack(alignment: .leading, spacing: 1) {
                if setting.kind != .button { Text(setting.label).font(.body) }
                if !setting.detail.isEmpty {
                    Text(setting.detail)
                        .font(setting.kind == .button ? .body : .caption)
                        .foregroundStyle(setting.kind == .button ? .primary : .secondary)
                }
            }
            Spacer()
            control(setting)
        }
    }

    @ViewBuilder
    private func control(_ setting: Plugins.Setting) -> some View {
        switch setting.kind {
        case .toggle:
            Toggle("", isOn: Binding(get: { setting.on }, set: { change(setting, $0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        case .slider:
            ExtensionSlider(setting: setting) { change(setting, $0) }
        case .choice:
            let picker = Picker(setting.label, selection: Binding(get: { setting.text }, set: { change(setting, $0) })) {
                ForEach(setting.options, id: \.self) { Text($0.label).tag($0.value) }
            }
            .labelsHidden()
            .fixedSize()
            if setting.options.count <= 4 { picker.pickerStyle(.segmented) } else { picker.pickerStyle(.menu) }
        case .text:
            ExtensionField(setting: setting) { change(setting, $0) }
        case .button:
            Button(setting.label) { change(setting, nil) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        case .status:
            Text(setting.text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func change(_ setting: Plugins.Setting, _ value: Any?) {
        Task { problem = await plugins.set(item.listing.id, setting.key, value) }
    }
}

private struct ExtensionSlider: View {
    let setting: Plugins.Setting
    let commit: (Double) -> Void
    @State private var value: Double

    init(setting: Plugins.Setting, commit: @escaping (Double) -> Void) {
        self.setting = setting
        self.commit = commit
        _value = State(initialValue: setting.number)
    }

    var body: some View {
        let span = setting.range.upperBound - setting.range.lowerBound
        let step = setting.step > 0 ? setting.step : span / 100
        HStack(spacing: FridayStyle.Space.sm) {
            if span > 0 {
                Slider(value: $value, in: setting.range, step: step) { editing in
                    if !editing { commit(value) }
                }
                .frame(width: 180)
            }
            Text(value.formatted(.number.precision(.fractionLength(step < 1 ? 2 : 0))) + setting.unit)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
        }
        .onChange(of: setting.number) { _, number in value = number }
    }
}

private struct ExtensionField: View {
    let setting: Plugins.Setting
    let commit: (String) -> Void
    @State private var text: String

    init(setting: Plugins.Setting, commit: @escaping (String) -> Void) {
        self.setting = setting
        self.commit = commit
        _text = State(initialValue: setting.text)
    }

    var body: some View {
        TextField(setting.label, text: $text)
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: 220)
            .onSubmit { commit(text) }
            .onChange(of: setting.text) { _, saved in text = saved }
    }
}
