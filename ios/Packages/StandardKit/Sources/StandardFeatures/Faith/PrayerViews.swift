import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Today's prayer times (prayer reminders open this).
struct PrayerTodayView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let faith = app.preferences.faith
        let now = Date()
        let items = faith.schedule(on: now, place: app.prayerPlace)
        let prayed = faith.prayedDays.contains(DayMath.dayKey(now, calendar: app.store.tasks.calendar))
        List {
            if !faith.intention.isEmpty {
                Section { Text(faith.intention).font(StandardFont.body).italic() }
            }
            Section {
                if items.isEmpty {
                    Text(faith.isActive ? "No times today." : "Choose a faith in Settings → Faith to see prayer times.")
                        .foregroundStyle(StandardColor.textSecondary)
                }
                ForEach(items, id: \.slot.id) { item in
                    HStack {
                        Text(item.slot.name)
                            .foregroundStyle(item.time < now ? StandardColor.textSecondary : StandardColor.textPrimary)
                        Spacer()
                        Text(item.time.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                            .foregroundStyle(StandardColor.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                if faith.missingPlace(fallback: app.preferences.weatherPlace) {
                    Text("Times tied to the sun need a place: Settings → Faith → Place.")
                        .font(StandardFont.caption).foregroundStyle(StandardColor.warning)
                }
            } header: { Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide))).sectionText() } footer: {
                if let place = app.prayerPlace { Text("Worked out for \(place.name).").sectionText() }
            }
            if faith.isActive {
                Section {
                    Button {
                        app.setPrayedToday(!prayed)
                    } label: {
                        Label(prayed ? "Done today" : "Mark today's \(faith.faith.practiceWord.lowercased()) as done",
                              systemImage: prayed ? "checkmark.circle.fill" : "circle")
                    }
                    .accessibilityIdentifier("prayer.done")
                    LabeledContent("Days in a row", value: "\(app.preferences.faith.streak(today: now))")
                }
            }
        }
        .navigationTitle(faith.faith.practiceWord)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
    }
}

/// The first step of the morning plan when the user turned it on: intention, today's times
/// and a way to mark the morning prayer as done.
struct MorningPrayerCard: View {
    @Environment(AppModel.self) private var app
    let now: Date

    var body: some View {
        let faith = app.preferences.faith
        if faith.isActive, faith.morningPrayer {
            let prayed = faith.prayedDays.contains(DayMath.dayKey(now, calendar: app.store.tasks.calendar))
            let upcoming = faith.schedule(on: now, place: app.prayerPlace).filter { $0.time > now }.prefix(3)
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                SectionHeader(faith.faith.practiceWord)
                StandardCard {
                    VStack(alignment: .leading, spacing: StandardSpacing.s) {
                        if !faith.intention.isEmpty {
                            Text(faith.intention).font(StandardFont.callout).italic().foregroundStyle(StandardColor.textPrimary)
                        } else {
                            Text("Start the day with a quiet moment.").font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                        }
                        if !upcoming.isEmpty {
                            Text(upcoming.map { "\($0.slot.name) \($0.time.formatted(date: .omitted, time: .shortened))" }
                                .joined(separator: " · "))
                                .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                        }
                        HStack {
                            Button {
                                app.setPrayedToday(!prayed)
                            } label: {
                                Label(prayed ? "Done" : "I did it", systemImage: prayed ? "checkmark.circle.fill" : "circle")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                            .accessibilityIdentifier("morningPrayer.done")
                            Spacer()
                            let streak = faith.streak(today: now)
                            if streak > 0 {
                                Text("\(streak) day\(streak == 1 ? "" : "s") in a row")
                                    .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// One line on Home: the next prayer time today.
struct NextPrayerLine: View {
    @Environment(AppModel.self) private var app
    let now: Date

    var body: some View {
        let faith = app.preferences.faith
        if faith.isActive, faith.remindersOn, let next = faith.next(after: now, place: app.prayerPlace),
           Calendar.current.isDate(next.time, inSameDayAs: now) {
            Button { app.pendingDeepLink = .prayer } label: {
                HStack(spacing: StandardSpacing.xs) {
                    Image(systemName: "sun.horizon").foregroundStyle(StandardColor.accent)
                    Text("\(next.slot.name) at \(next.time.formatted(date: .omitted, time: .shortened))")
                        .font(StandardFont.callout).foregroundStyle(StandardColor.textPrimary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(StandardColor.textTertiary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.nextPrayer")
        }
    }
}

/// Standby page: the clock and today's prayer times, the next one highlighted.
struct PrayerStandbyPage: View {
    @Environment(AppModel.self) private var app
    let now: Date

    var body: some View {
        let faith = app.preferences.faith
        let items = faith.schedule(on: now, place: app.prayerPlace)
        let next = items.first { $0.time > now }
        VStack(alignment: .leading, spacing: 28) {
            StandbyClockHeader(now: now, size: 56)
            if items.isEmpty {
                Text(faith.isActive ? "No prayer times today." : "Choose a faith in Settings → Faith.")
                    .font(.title2).opacity(0.6)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(items, id: \.slot.id) { item in
                        let isNext = item.slot.id == next?.slot.id
                        HStack {
                            Text(item.slot.name)
                            Spacer()
                            Text(item.time.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                        }
                        // fixed size: a Standby page, sized to be read across the room like the other Standby pages
                        .font(.system(size: isNext ? 40 : 28, weight: isNext ? .semibold : .regular, design: .rounded))
                        .opacity(item.time < now ? 0.35 : 1)
                        .foregroundStyle(isNext ? StandardColor.accent : StandardColor.textPrimary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if !faith.intention.isEmpty {
                Text(faith.intention).font(.title3).italic().opacity(0.6).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
