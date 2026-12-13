import PhotosUI
import SwiftUI
import UIKit
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Private journal: entries by day, mood, gratitude, photos. Claude sees it only if the user
/// allows the Journal module separately (Settings → Claude).
struct JournalView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.journalLock.isOpen {
            JournalListView()
        } else {
            JournalLockedView()
        }
    }
}

/// Shown instead of the journal while the journal lock is on and not unlocked.
struct JournalLockedView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let lock = app.journalLock
        VStack(spacing: StandardSpacing.m) {
            Spacer()
            Image(systemName: "lock.fill")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(StandardColor.mutedGrey)
            Text("Journal locked").font(StandardFont.headline)
            Text("Unlock with \(lock.availability().methodName) to read and write entries.")
                .font(StandardFont.callout)
                .foregroundStyle(StandardColor.textSecondary)
                .multilineTextAlignment(.center)
            if let message = lock.lastError {
                Text(message).font(StandardFont.footnote).foregroundStyle(StandardColor.warning).multilineTextAlignment(.center)
            }
            Button("Unlock") { Task { await lock.unlock() } }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(lock.isAuthenticating)
            Spacer()
        }
        .padding(StandardSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .standardScreen()
        .navigationTitle("Journal")
        .task {
            // Ask right away when the user opens the journal, not while the app is in the background.
            guard scenePhase == .active else { return }
            await lock.unlock()
        }
    }
}

struct JournalListView: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var mood: Mood?
    @State private var editing: JournalEntry?
    @State private var creating: JournalMoment?
    @State private var reflecting = false
    @State private var showingAlbum = false

    var body: some View {
        let _ = app.store.changes.revision
        let calendar = app.store.journal.calendar
        let theme = JournalTheme(app.preferences.journalStyle)
        let entries = app.store.journal.search(JournalSearch(text: search, mood: mood))
        let groups = Dictionary(grouping: entries) { DayMath.monthInterval(containing: $0.day, calendar: calendar).start }
        List {
            Section {
                StatRow {
                    StatTile("Streak", value: "\(app.store.journal.writingStreak()) d")
                    StatTile("Entries", value: "\(app.store.journal.entries().count)")
                    StatTile("This month", value: "\(app.store.journal.entries().filter { DayMath.monthInterval(containing: Date(), calendar: calendar).contains($0.day) }.count)")
                }
            }
            if search.isEmpty && mood == nil {
                YearReviewBanner()
                JournalTodaySection(write: { creating = $0 }, reflect: { reflecting = true })
                PhotoOfDaySection { showingAlbum = true }
            }
            if entries.isEmpty {
                EmptyStateView(symbol: "book.closed", title: search.isEmpty && mood == nil ? "Start your journal" : "No matching entries",
                               message: "A few lines a day is enough.", actionTitle: "Write today") { creating = JournalMoment.of(Date(), calendar: calendar) }
                    .listRowBackground(Color.clear)
            }
            ForEach(groups.keys.sorted(by: >), id: \.self) { month in
                Section(month.formatted(.dateTime.month(.wide).year())) {
                    ForEach(groups[month] ?? []) { entry in
                        Button { editing = entry } label: { JournalRow(entry: entry, theme: theme) }
                            .buttonStyle(.plain)
                            .listRowBackground(JournalPaper(theme: theme))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .searchable(text: $search, prompt: "Search journal")
        .navigationTitle("Journal")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Picker("Mood", selection: $mood) {
                        Text("Any mood").tag(Mood?.none)
                        ForEach(Mood.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).tag(Mood?.some($0)) }
                    }
                } label: {
                    Image(systemName: mood == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityLabel("Filter by mood")
            }
            ToolbarItem(placement: .topBarTrailing) { AddButton(label: "New entry") { creating = JournalMoment.of(Date(), calendar: calendar) } }
        }
        .sheet(item: $creating) { JournalEditor(entry: nil, day: Date(), moment: $0) }
        .sheet(isPresented: $reflecting) { EveningReflectionView() }
        .sheet(item: $editing) { JournalEditor(entry: $0, day: $0.day) }
        .navigationDestination(isPresented: $showingAlbum) { PhotoAlbumView() }
    }
}

/// Today's pages as the schedule plans them: the morning page and the evening reflection,
/// each with whether it is written. With no schedule, one button for today's entry.
struct JournalTodaySection: View {
    @Environment(AppModel.self) private var app
    let write: (JournalMoment) -> Void
    let reflect: () -> Void

    var body: some View {
        let calendar = app.store.journal.calendar
        let schedule = app.preferences.journalSchedule
        let written = Set(app.store.journal.entries(on: Date()).map { JournalMoment.of($0.createdAt, calendar: calendar) })
        let moments = schedule.moments.moments
        if !moments.isEmpty {
            Section {
                ForEach(moments) { moment in
                    let done = written.contains(moment)
                    Button {
                        if moment == .evening && !done { reflect() } else { write(moment) }
                    } label: {
                        HStack(spacing: StandardSpacing.s) {
                            Image(systemName: done ? "checkmark.circle.fill" : moment.symbol)
                                .font(.title3)
                                .foregroundStyle(done ? StandardColor.positive : StandardColor.accent)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(moment.title).font(StandardFont.headline)
                                Text(done ? "Written today" : subtitle(moment, schedule: schedule))
                                    .font(StandardFont.footnote)
                                    .foregroundStyle(StandardColor.textSecondary)
                            }
                            Spacer()
                            Image(systemName: done ? "plus" : "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(StandardColor.textTertiary)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(done ? "Writes another entry" : "")
                }
            } header: { Text("Today").sectionText() }
        }
    }

    private func subtitle(_ moment: JournalMoment, schedule: JournalSchedule) -> String {
        let time = ActiveHours.clock(schedule.minutes(for: moment))
        return moment == .morning ? "Around \(time) · look ahead" : "From \(time) · plan, free time, highlight"
    }
}

struct JournalRow: View {
    let entry: JournalEntry
    let theme: JournalTheme

    var body: some View {
        HStack(alignment: .top, spacing: StandardSpacing.s) {
            VStack(spacing: 0) {
                Text(entry.day.formatted(.dateTime.day())).font(theme.font(.title).weight(.semibold)).foregroundStyle(theme.ink)
                Text(entry.day.formatted(.dateTime.weekday(.abbreviated)).uppercased()).font(StandardFont.caption)
                    .foregroundStyle(theme.secondaryInk)
            }
            .frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(entry.title.isEmpty ? "Untitled" : entry.title).font(theme.font(.headline).weight(.semibold)).foregroundStyle(theme.ink)
                    Spacer()
                    if let mood = entry.mood {
                        Image(systemName: mood.symbol).foregroundStyle(theme.secondaryInk).accessibilityLabel("Mood: \(mood.label)")
                    }
                    if !(entry.photos ?? []).isEmpty {
                        Image(systemName: "photo").foregroundStyle(theme.secondaryInk).accessibilityLabel("Has photos")
                    }
                }
                Text(entry.body).font(theme.font()).foregroundStyle(theme.secondaryInk).lineSpacing(theme.lineSpacing / 2).lineLimit(3)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct JournalEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    let entry: JournalEntry?
    let day: Date
    /// Which prompts a new entry shows; by default the one for the time of writing.
    var moment: JournalMoment?

    @State private var date = Date()
    @State private var title = ""
    @State private var text = ""
    @State private var mood: Mood?
    @State private var gratitude: [String] = ["", "", ""]
    @State private var reflection = ""
    @State private var tags: [String] = []
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var newPhotos: [Data] = []
    @State private var loaded = false
    @State private var confirmDelete = false
    /// "Another question": how many times the user asked for a different prompt.
    @State private var promptOffset = 0
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let calendar = app.store.journal.calendar
        let theme = JournalTheme(app.preferences.journalStyle)
        let writingMoment = moment ?? JournalMoment.of(entry?.createdAt ?? Date(), calendar: calendar)
        let question = JournalPrompts.prompt(for: date, moment: writingMoment, offset: promptOffset, calendar: calendar)
        NavigationStack {
            Form {
                Section {
                    DatePicker("Day", selection: $date, in: ...Date(), displayedComponents: .date)
                        .foregroundStyle(theme.ink)
                    TextField("Title", text: $title, prompt: Text(entry == nil ? writingMoment.title : "Title").foregroundStyle(theme.secondaryInk))
                        .font(theme.titleFont)
                        .foregroundStyle(theme.ink)
                    if entry == nil {
                        // The question stays visible while writing; another one is a tap away.
                        HStack(alignment: .firstTextBaseline, spacing: StandardSpacing.s) {
                            Text(question)
                                .font(theme.font(.callout).italic())
                                .foregroundStyle(theme.secondaryInk)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityLabel("Question: \(question)")
                            Button {
                                promptOffset += 1
                                Haptics.selection()
                            } label: {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .foregroundStyle(theme.ink)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Another question")
                        }
                    }
                    TextField("Entry", text: $text,
                              prompt: Text(entry == nil ? "Start writing…" : question).foregroundStyle(theme.secondaryInk),
                              axis: .vertical)
                        .font(theme.font())
                        .lineSpacing(theme.lineSpacing)
                        .foregroundStyle(theme.ink)
                        .lineLimit(8...)
                    Menu {
                        ForEach(JournalTemplate.templates(for: writingMoment)) { template in
                            Button(template.title, systemImage: template.symbol) {
                                text = JournalTemplate.insert(template, into: text)
                                Haptics.selection()
                            }
                        }
                    } label: {
                        Label("Template", systemImage: "list.bullet.rectangle")
                            .font(theme.font(.callout))
                            .foregroundStyle(theme.ink)
                            .frame(minHeight: 44)
                    }
                    .accessibilityHint("Adds a structure to your entry, like three good things or a brain dump.")
                }
                .listRowBackground(JournalPaper(theme: theme))
                .environment(\.colorScheme, theme.prefersDarkControls ? .dark : colorScheme)
                Section { MoodPicker(mood: $mood) } header: { Text("Mood").sectionText() }
                Section {
                    ForEach(gratitude.indices, id: \.self) { index in
                        TextField("\(index + 1).", text: $gratitude[index])
                    }
                } header: { Text("Grateful for").sectionText() }
                Section {
                    TextField("What did you learn? What would you change?", text: $reflection, axis: .vertical).lineLimit(2...6)
                } header: { Text("Reflection").sectionText() }
                Section {
                    let photos = (entry?.photos ?? []).sorted { $0.createdAt < $1.createdAt }
                    if !photos.isEmpty || !newPhotos.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(photos) { photo in
                                    PhotoThumbnail(data: photo.imageData)
                                        .contextMenu {
                                            Button("Remove photo", role: .destructive) { perform($error) { try app.store.journal.deletePhoto(photo) } }
                                        }
                                }
                                ForEach(newPhotos.indices, id: \.self) { index in PhotoThumbnail(data: newPhotos[index]) }
                            }
                        }
                    }
                    PhotosPicker(selection: $pickedPhotos, maxSelectionCount: 6, matching: .images) {
                        Label("Add photos", systemImage: "photo.on.rectangle")
                    }
                } header: { Text("Photos").sectionText() }
                Section { TagField(tags: $tags) } header: { Text("Tags").sectionText() }
                if entry != nil {
                    Section { Button("Delete entry", role: .destructive) { confirmDelete = true } }
                }
            }
            .navigationTitle(entry == nil ? "New entry" : "Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.isEmpty)
                }
            }
            .confirmationDialog("Delete this entry and its photos?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let entry { perform($error) { try app.store.journal.delete(entry) } }
                    dismiss()
                }
            }
            .onChange(of: pickedPhotos) { _, items in
                Task {
                    var loadedData: [Data] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self) { loadedData.append(ImageDownscaler.jpeg(data)) }
                    }
                    newPhotos = loadedData
                }
            }
            .errorAlert($error)
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        date = day
        guard let entry else { return }
        date = entry.day
        title = entry.title
        text = entry.body
        mood = entry.mood
        reflection = entry.reflection
        tags = entry.tags
        gratitude = entry.gratitude + Array(repeating: "", count: max(0, 3 - entry.gratitude.count))
    }

    private func save() {
        let thankful = gratitude.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var ok = true
        perform($error) {
            do {
                let target: JournalEntry
                if let entry {
                    entry.day = app.store.journal.calendar.startOfDay(for: date)
                    entry.title = title
                    entry.body = text
                    entry.mood = mood
                    entry.gratitude = thankful
                    entry.reflection = reflection
                    entry.tags = tags
                    try app.store.journal.saveEdits(to: entry)
                    target = entry
                } else {
                    let fallbackTitle = moment.map(\.title)
                    target = try app.store.journal.create(JournalDraft(day: date, title: title.isEmpty ? fallbackTitle : title, body: text, mood: mood,
                                                                       gratitude: thankful, tags: tags), reflection: reflection)
                }
                for data in newPhotos { try app.store.journal.addPhoto(data, to: target) }
            } catch {
                ok = false
                throw error
            }
        }
        if ok { dismiss() }
    }
}

struct PhotoThumbnail: View {
    let data: Data?
    var size: CGFloat = 72

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                StandardColor.surface.overlay(Image(systemName: "photo").foregroundStyle(StandardColor.textTertiary))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: StandardRadius.small, style: .continuous))
        .accessibilityLabel("Photo")
    }
}

/// Keeps photos small enough for iCloud sync (longest side 2048 px, JPEG 0.8).
enum ImageDownscaler {
    static func jpeg(_ data: Data, maxDimension: CGFloat = 2048) -> Data {
        guard let image = UIImage(data: data) else { return data }
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, maxDimension / max(longest, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return resized.jpegData(compressionQuality: 0.8) ?? data
    }
}
