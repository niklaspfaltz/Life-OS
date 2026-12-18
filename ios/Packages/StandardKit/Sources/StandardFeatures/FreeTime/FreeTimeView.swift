import Charts
import SwiftUI
import UIKit
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Free time, week by week: what the user did with it and for how long, and how it counts —
/// productive, neutral or unproductive — as their own Claude rated it or as they set it.
struct FreeTimeView: View {
    @Environment(AppModel.self) private var app
    /// 0 is this week, -1 the week before.
    @State private var weekOffset = 0
    @State private var adding = false
    @State private var editing: FreeTimeEntry?
    @State private var copied = false
    @State private var error: String?

    /// How far back the week buttons go.
    static let weeksBack = 52

    var body: some View {
        let _ = app.store.changes.revision
        let calendar = app.store.freeTime.calendar
        let anchor = DayMath.addDays(7 * weekOffset, to: Date(), calendar: calendar)
        let logged = app.store.freeTime.entries(forWeekOf: anchor)
        let models = Dictionary(logged.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let week = FreeTimeWeek.build(containing: anchor, entries: logged.map(\.snapshot), profile: app.preferences.freeTime,
                                      calendar: calendar)
        List {
            if weekOffset == 0 {
                Section {
                    FreeTimeDaySplit(overview: app.freeTimeOverview())
                        .task { await app.recoverTodayTravel() }
                } header: { Text("Today").sectionText() }
            }

            Section {
                weekPicker(week)
                if week.isEmpty {
                    Text(weekOffset == 0 ? "Nothing logged this week yet." : "Nothing logged that week.")
                        .foregroundStyle(StandardColor.textSecondary)
                } else {
                    summary(week)
                    chart(week)
                }
                Button { adding = true } label: { Label("Log free time", systemImage: "square.and.pencil") }
                    .accessibilityIdentifier("freeTime.log")
            } footer: {
                Text("Log it in the evening reflection or here. Each activity counts as productive, neutral or unproductive.")
                    .sectionText()
            }

            if !week.activities.isEmpty {
                Section {
                    ForEach(week.activities) { activity in activityRow(activity) }
                } header: { Text("Activities").sectionText() } footer: {
                    Text("Tap an activity to rate it yourself. Your rating comes first; Claude does not change it.").sectionText()
                }
            }

            claudeSection(week)

            ForEach(week.days.reversed().filter { !$0.entries.isEmpty }) { day in
                Section {
                    ForEach(day.entries) { entry in
                        entryRow(entry, rating: app.preferences.freeTime.rating(for: entry.activity)?.rating, model: models[entry.id])
                    }
                } header: {
                    Text("\(day.day.formatted(.dateTime.weekday(.wide).day().month())) · \(FreeTimeLog.duration(day.totals.total))")
                        .sectionText()
                }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationTitle("Free time")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { AddButton(label: "Log free time") { adding = true } } }
        .sheet(isPresented: $adding) { FreeTimeEntrySheet(entry: nil) }
        .sheet(item: $editing) { FreeTimeEntrySheet(entry: $0) }
        .errorAlert($error)
    }

    // MARK: Week

    private func weekPicker(_ week: FreeTimeWeek) -> some View {
        HStack {
            Button { weekOffset -= 1 } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .disabled(weekOffset <= -Self.weeksBack)
                .accessibilityLabel("Week before")
            Spacer()
            VStack(spacing: 2) {
                Text(weekOffset == 0 ? "This week" : weekOffset == -1 ? "Last week" : "Week")
                    .font(StandardFont.headline)
                Text("\(week.start.formatted(.dateTime.day().month())) – \(week.end.formatted(.dateTime.day().month()))")
                    .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button { weekOffset += 1 } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .disabled(weekOffset >= 0)
                .accessibilityLabel("Week after")
        }
        .buttonStyle(.borderless)
    }

    private func summary(_ week: FreeTimeWeek) -> some View {
        VStack(alignment: .leading, spacing: StandardSpacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(FreeTimeLog.duration(week.totals.total)).font(StandardFont.metric)
                Text("free time").foregroundStyle(StandardColor.textSecondary)
            }
            FreeTimeShareBar(totals: week.totals).frame(height: 10)
            ForEach(FreeTimeTotals.order, id: \.self) { rating in
                let minutes = week.totals[rating]
                if minutes > 0 {
                    HStack(spacing: StandardSpacing.xs) {
                        Circle().fill(FreeTimeStyle.color(rating)).frame(width: 8, height: 8).accessibilityHidden(true)
                        Text(FreeTimeStyle.title(rating))
                        Spacer()
                        Text(FreeTimeLog.duration(minutes)).monospacedDigit().foregroundStyle(StandardColor.textSecondary)
                    }
                    .font(StandardFont.callout)
                    .accessibilityElement(children: .combine)
                }
            }
            if let comparison = week.unproductiveComparison {
                Text(comparison).font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            }
        }
        .padding(.vertical, StandardSpacing.xxs)
    }

    private func chart(_ week: FreeTimeWeek) -> some View {
        Chart {
            ForEach(week.days) { day in
                ForEach(day.totals.segments, id: \.self) { segment in
                    BarMark(x: .value("Day", day.day, unit: .day),
                            yStart: .value("Start", segment.start), yEnd: .value("End", segment.end))
                        .foregroundStyle(FreeTimeStyle.color(segment.rating))
                }
            }
        }
        .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
        .chartYAxis { AxisMarks { value in
            AxisGridLine()
            AxisValueLabel { if let minutes = value.as(Int.self) { Text(minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes) min") } }
        } }
        .frame(height: 150)
        .accessibilityLabel("Free time per day, by how it counts")
    }

    // MARK: Activities

    private func activityRow(_ activity: FreeTimeWeek.Activity) -> some View {
        Menu {
            Picker("Rating", selection: Binding<FreeTimeRating?>(
                get: { activity.rating?.rating },
                set: { value in if let value { rate(activity.title, as: value) } })) {
                ForEach(FreeTimeRating.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }
            if let rating = activity.rating {
                Button(rating.origin == .user ? "Let Claude decide" : "Remove Claude's rating") {
                    app.preferences.updateFreeTime { $0.removeRating(for: activity.title) }
                }
            }
        } label: {
            HStack(spacing: StandardSpacing.s) {
                Circle().fill(FreeTimeStyle.color(activity.rating?.rating)).frame(width: 10, height: 10).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(activity.title).foregroundStyle(StandardColor.textPrimary)
                    Text(ratingLine(activity)).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: StandardSpacing.xs)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(FreeTimeLog.duration(activity.minutes)).monospacedDigit().foregroundStyle(StandardColor.textPrimary)
                    Text(activity.days == 1 ? "1 day" : "\(activity.days) days")
                        .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Choose how it counts")
    }

    private func ratingLine(_ activity: FreeTimeWeek.Activity) -> String {
        guard let rating = activity.rating else { return "Not rated yet" }
        switch rating.origin {
        case .user: return "\(rating.rating.title) · your rating"
        case .claude:
            return rating.reason.isEmpty ? "\(rating.rating.title) · by Claude" : "\(rating.rating.title) · by Claude: \(rating.reason)"
        }
    }

    private func rate(_ activity: String, as rating: FreeTimeRating) {
        perform($error) {
            try app.preferences.updateFreeTime { _ = try $0.rate(activity, as: rating, origin: .user, now: Date()) }
        }
    }

    // MARK: Claude

    @ViewBuilder
    private func claudeSection(_ week: FreeTimeWeek) -> some View {
        let level = app.preferences.claudePermissions.level(for: .freeTime)
        Section {
            switch level {
            case .off:
                Text("Your own Claude can rate your activities: allow Free time with read and write in Settings → Claude, then ask it.")
            case .readOnly:
                Text("Claude can see your free time but not rate it. Set Free time to read and write in Settings → Claude.")
            case .readWrite:
                if week.unrated.isEmpty {
                    Text(week.isEmpty ? "Once you log free time, ask your Claude to rate it." : "Every activity of this week is rated.")
                } else {
                    Text(week.unrated.count == 1 ? "1 activity is not rated yet. Ask your Claude:"
                         : "\(week.unrated.count) activities are not rated yet. Ask your Claude:")
                    Text("“\(Self.request)”").italic()
                    Button(copied ? "Copied" : "Copy request") {
                        UIPasteboard.general.string = Self.request
                        copied = true
                    }
                    .accessibilityIdentifier("freeTime.copyRequest")
                }
            }
            if level != .readWrite {
                NavigationLink { ClaudeSettingsView() } label: { Label("Settings → Claude", systemImage: "sparkle") }
            }
        } header: { Text("Rated by your Claude").sectionText() } footer: {
            Text("Claude sees the activities, their times and your ratings of the last 12 weeks, nothing else. It cannot change your own ratings.")
                .sectionText()
        }
    }

    static let request = "Rate my free time in Life OS: which activities were productive, neutral or unproductive?"

    // MARK: Entries

    private func entryRow(_ entry: FreeTimeEntrySnapshot, rating: FreeTimeRating?, model: FreeTimeEntry?) -> some View {
        Button { editing = model } label: {
            HStack(spacing: StandardSpacing.s) {
                Circle().fill(FreeTimeStyle.color(rating)).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(entry.activity).foregroundStyle(StandardColor.textPrimary)
                Spacer()
                Text(FreeTimeLog.duration(entry.minutes)).monospacedDigit().foregroundStyle(StandardColor.textSecondary)
            }
        }
        .accessibilityHint("Edit")
        .swipeActions {
            if let model {
                Button("Delete", role: .destructive) { perform($error) { try app.store.freeTime.delete(model) } }
            }
        }
    }
}

/// Colours and names for how free time counts.
enum FreeTimeStyle {
    static func color(_ rating: FreeTimeRating?) -> Color {
        switch rating {
        case .productive: StandardColor.positive
        case .neutral: StandardColor.informative
        case .unproductive: StandardColor.warning
        case nil: StandardColor.textTertiary.opacity(0.45)
        }
    }

    static func title(_ rating: FreeTimeRating?) -> String { rating?.title ?? "Not rated" }
}

/// The week's free time as one bar: productive, neutral, unproductive and not rated.
struct FreeTimeShareBar: View {
    let totals: FreeTimeTotals

    var body: some View {
        GeometryReader { geometry in
            let parts = totals.segments
            HStack(spacing: 2) {
                ForEach(parts, id: \.self) { part in
                    Capsule()
                        .fill(FreeTimeStyle.color(part.rating))
                        .frame(width: max(geometry.size.width * Double(part.end - part.start) / Double(max(totals.total, 1))
                                          - 2, 2))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Capsule().fill(StandardColor.separator))
        .clipShape(Capsule())
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    private var label: String {
        guard totals.total > 0 else { return "No free time logged" }
        return FreeTimeTotals.order.compactMap { rating in
            totals[rating] > 0 ? "\(FreeTimeStyle.title(rating)) \(FreeTimeLog.duration(totals[rating]))" : nil
        }.joined(separator: ", ")
    }
}
