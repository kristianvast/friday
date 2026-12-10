import AppKit
import FridayUI
import SwiftUI

struct TimelinePage: View {
    private struct SummaryEntry: Identifiable {
        let id: String
        let level: String
        let time: Date
        let text: String
    }

    private struct ActivityEntry: Identifiable {
        let id: String
        let time: Date
        let app: String
        let title: String
        let preview: String
        var snapshot: Int?
        var image: NSImage?
    }

    @State private var summaries: [SummaryEntry] = []
    @State private var activities: [ActivityEntry] = []
    @State private var loading = false
    @State private var expanded: String?
    @State private var detail: JSON = [:]

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    var body: some View {
        DashboardScroll {
            DashboardSection {
                HStack {
                    Text("Daily Summaries")
                    Spacer()
                    Button {
                        Task { await reload() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(loading)
                }
            } content: {
                if summaries.isEmpty {
                    Text(activities.isEmpty
                         ? "Nothing captured yet. Friday quietly records your front window locally as you work."
                         : "No daily summary written yet. Friday summarizes each completed day automatically.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(Array(summaries.enumerated()), id: \.element.id) { idx, entry in
                        if idx > 0 { DashboardDivider() }
                        VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                            Text(entry.time.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(FridayStyle.accent)
                            Text(entry.text)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            DashboardSection {
                HStack {
                    Text("Recent Activity")
                    Spacer()
                    Text("Last 4 hours")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } content: {
                if activities.isEmpty {
                    Text("No window activity captured in the last 4 hours.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(activities.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { DashboardDivider() }
                        HStack(alignment: .top, spacing: FridayStyle.Space.md) {
                            Text(Self.timeFormatter.string(from: item.time))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 42, alignment: .leading)
                                .padding(.top, 2)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: FridayStyle.Space.sm) {
                                    Text(item.app)
                                        .font(.body.weight(.medium))
                                        .lineLimit(1)
                                    if !item.title.isEmpty {
                                        Text(item.title)
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                }
                                if expanded == item.id {
                                    expandedView(item)
                                } else if let image = item.image {
                                    Image(nsImage: image)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(height: 54)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                } else if !item.preview.isEmpty {
                                    Text(item.preview)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: expanded == item.id ? "chevron.down" : "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 4)
                        }
                        .padding(.vertical, 1)
                        .contentShape(Rectangle())
                        .onTapGesture { toggle(item) }
                    }
                }
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        loading = true
        defer { loading = false }

        let summaryResult = Chronicle.activitySummary(period: "this week")
        let recentResult = Chronicle.recentActivity(minutes: 240)

        let summaryRows = summaryResult["summaries"] as? [JSON] ?? []
        summaries = summaryRows.reversed().compactMap { row in
            guard let text = row["summary_text"] as? String, !text.isEmpty,
                  let key = row["period_key"] as? Double else { return nil }
            let level = row["level"] as? String ?? "day"
            return SummaryEntry(id: "\(level)-\(key)", level: level, time: Date(timeIntervalSince1970: key), text: text)
        }

        let activityRows = recentResult["activity"] as? [JSON] ?? []
        let text = activityRows.compactMap { row -> ActivityEntry? in
            guard let id = row["id"] as? Int, let app = row["app"] as? String else { return nil }
            let timestamp = (row["last_seen_at"] as? Double) ?? (row["captured_at"] as? Double) ?? 0
            let title = (row["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let content = row["content"] as? String ?? ""
            let firstLine = content.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty } ?? ""
            return ActivityEntry(id: "snapshot-\(id)", time: Date(timeIntervalSince1970: timestamp), app: app, title: title,
                                 preview: firstLine, snapshot: id)
        }
        let shots = ActivityStore.shared.shots(since: Date().addingTimeInterval(-4 * 3600)).suffix(20).map { shot in
            ActivityEntry(id: shot.url.lastPathComponent, time: shot.time, app: "Friday saw your screen",
                          title: shot.source.capitalized, preview: "", image: NSImage(contentsOf: shot.url))
        }
        activities = (text + shots).sorted { $0.time > $1.time }
    }

    private func toggle(_ item: ActivityEntry) {
        guard expanded != item.id else { expanded = nil; return }
        expanded = item.id
        detail = item.snapshot.flatMap { (Chronicle.readSnapshots(ids: String($0))["snapshots"] as? [JSON])?.first } ?? [:]
    }

    @ViewBuilder
    private func expandedView(_ item: ActivityEntry) -> some View {
        if let image = item.image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                ForEach([("Address", "url"), ("Focused", "focused_name")], id: \.1) { label, key in
                    if let value = detail[key] as? String, !value.isEmpty {
                        Text("\(label): \(value)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(detail["content"] as? String ?? "")
                    .font(.caption.monospaced())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .textSelection(.enabled)
        }
    }
}

struct RemindersPage: View {
    private struct HistoryEntry: Identifiable {
        let id: String
        let at: String
        let kind: String
        let text: String
    }

    @State private var reminders: [Proactive.Reminder] = []
    @State private var morningBrief = false
    @State private var morningTime = "08:45"
    @State private var eveningWrap = false
    @State private var eveningTime = "16:45"
    @State private var nudges = true
    @State private var headsUps = true
    @State private var history: [HistoryEntry] = []
    @FocusState private var focusedField: String?

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        DashboardScroll {
            DashboardSection {
                HStack {
                    Text("Upcoming Reminders")
                    Spacer()
                    Text(reminders.isEmpty ? "None" : "\(reminders.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } content: {
                if reminders.isEmpty {
                    Text("No upcoming reminders. Ask Friday to remind you about anything.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(reminders.enumerated()), id: \.element.id) { idx, reminder in
                        if idx > 0 { DashboardDivider() }
                        HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(reminder.text)
                                    .font(.body.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: FridayStyle.Space.sm) {
                                    Text(Self.dateFormatter.string(from: reminder.at))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    if let label = repeatLabel(reminder) {
                                        Text(label)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(FridayStyle.accent)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(FridayStyle.accentSoft))
                                    }
                                    if reminder.prompt {
                                        Text("Prompt")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.blue)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.blue.opacity(0.16)))
                                    }
                                }
                            }
                            Spacer()
                            Button("Cancel") {
                                Proactive.shared.cancel(reminder.id)
                                reminders = Proactive.shared.reminders
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(.vertical, 1)
                    }
                }
            }

            DashboardSection("Briefs & Nudges") {
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Morning brief")
                            .font(.body.weight(.medium))
                        Text("Yesterday’s highlights and today’s focus.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    TextField("HH:mm", text: $morningTime)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospacedDigit())
                        .frame(width: 68)
                        .focused($focusedField, equals: "morning")
                        .onSubmit(saveMorningTime)
                        .onChange(of: focusedField) { old, _ in if old == "morning" { saveMorningTime() } }
                        .disabled(!morningBrief)
                    Toggle("", isOn: Binding(
                        get: { morningBrief },
                        set: { enabled in
                            morningBrief = enabled
                            Proactive.shared.morningBrief = enabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                DashboardDivider()

                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Evening wrap")
                            .font(.body.weight(.medium))
                        Text("What moved today and what is still unfinished.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    TextField("HH:mm", text: $eveningTime)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospacedDigit())
                        .frame(width: 68)
                        .focused($focusedField, equals: "evening")
                        .onSubmit(saveEveningTime)
                        .onChange(of: focusedField) { old, _ in if old == "evening" { saveEveningTime() } }
                        .disabled(!eveningWrap)
                    Toggle("", isOn: Binding(
                        get: { eveningWrap },
                        set: { enabled in
                            eveningWrap = enabled
                            Proactive.shared.eveningWrap = enabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                DashboardDivider()

                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Nudges")
                            .font(.body.weight(.medium))
                        Text("Short proactive tips and check-ins, capped at 4 per day.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { nudges },
                        set: { enabled in
                            nudges = enabled
                            Proactive.shared.nudges = enabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                DashboardDivider()

                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Heads-ups")
                            .font(.body.weight(.medium))
                        Text("Watches Gmail and Calendar, follows up on open threads and previews your week. About one a day, also on your iPhone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { headsUps },
                        set: { enabled in
                            headsUps = enabled
                            Proactive.shared.headsUps = enabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }

            DashboardSection("Last Delivered Messages") {
                if history.isEmpty {
                    Text("No reminders, briefs, or nudges have been delivered yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(history.enumerated()), id: \.element.id) { idx, entry in
                        if idx > 0 { DashboardDivider() }
                        let color = kindColor(entry.kind)
                        HStack(alignment: .top, spacing: FridayStyle.Space.md) {
                            Text(entry.kind.capitalized)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(color)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(color.opacity(0.16)))
                                .frame(minWidth: 70, alignment: .center)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.text)
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(entry.at)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        reminders = Proactive.shared.reminders
        morningBrief = Proactive.shared.morningBrief
        morningTime = Proactive.shared.morningTime
        eveningWrap = Proactive.shared.eveningWrap
        eveningTime = Proactive.shared.eveningTime
        nudges = Proactive.shared.nudges
        headsUps = Proactive.shared.headsUps

        let rows = (await Proactive.runTool("nudge_history", [:]))?["history"] as? [JSON] ?? []
        history = rows.prefix(15).enumerated().compactMap { idx, row in
            guard let text = row["text"] as? String else { return nil }
            let at = row["at"] as? String ?? ""
            let kind = row["kind"] as? String ?? "nudge"
            return HistoryEntry(id: "\(idx)-\(at)-\(kind)", at: at, kind: kind, text: text)
        }
    }

    private func saveMorningTime() {
        Proactive.shared.morningTime = morningTime.trimmingCharacters(in: .whitespacesAndNewlines)
        morningTime = Proactive.shared.morningTime
    }

    private func saveEveningTime() {
        Proactive.shared.eveningTime = eveningTime.trimmingCharacters(in: .whitespacesAndNewlines)
        eveningTime = Proactive.shared.eveningTime
    }

    private func repeatLabel(_ reminder: Proactive.Reminder) -> String? {
        if let minutes = reminder.everyMinutes, minutes > 0 {
            return "Every \(minutes)m"
        }
        return reminder.repeat == "none" ? nil : reminder.repeat.capitalized
    }

    private func kindColor(_ kind: String) -> Color {
        switch kind.lowercased() {
        case "reminder": return FridayStyle.accent
        case "prompt": return .blue
        case "morning", "evening": return FridayStyle.statusOK
        case "heads-up": return .orange
        default: return .secondary
        }
    }
}
