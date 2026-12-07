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
    @State private var creating = false

    var body: some View {
        let _ = app.store.changes.revision
        let calendar = app.store.journal.calendar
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
            if entries.isEmpty {
                EmptyStateView(symbol: "book.closed", title: search.isEmpty && mood == nil ? "Start your journal" : "No matching entries",
                               message: "A few lines a day is enough.", actionTitle: "Write today") { creating = true }
                    .listRowBackground(Color.clear)
            }
            ForEach(groups.keys.sorted(by: >), id: \.self) { month in
                Section(month.formatted(.dateTime.month(.wide).year())) {
                    ForEach(groups[month] ?? []) { entry in
                        Button { editing = entry } label: { JournalRow(entry: entry, serif: app.preferences.journalSerif) }
                            .buttonStyle(.plain)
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
            ToolbarItem(placement: .topBarTrailing) { AddButton(label: "New entry") { creating = true } }
        }
        .sheet(isPresented: $creating) { JournalEditor(entry: nil, day: Date()) }
        .sheet(item: $editing) { JournalEditor(entry: $0, day: $0.day) }
    }
}

struct JournalRow: View {
    let entry: JournalEntry
    let serif: Bool

    var body: some View {
        HStack(alignment: .top, spacing: StandardSpacing.s) {
            VStack(spacing: 0) {
                Text(entry.day.formatted(.dateTime.day())).font(StandardFont.title)
                Text(entry.day.formatted(.dateTime.weekday(.abbreviated)).uppercased()).font(StandardFont.caption)
                    .foregroundStyle(StandardColor.textSecondary)
            }
            .frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(entry.title.isEmpty ? "Untitled" : entry.title).font(StandardFont.headline)
                    Spacer()
                    if let mood = entry.mood {
                        Image(systemName: mood.symbol).foregroundStyle(StandardColor.textSecondary).accessibilityLabel("Mood: \(mood.label)")
                    }
                    if !(entry.photos ?? []).isEmpty {
                        Image(systemName: "photo").foregroundStyle(StandardColor.textTertiary).accessibilityLabel("Has photos")
                    }
                }
                Text(entry.body).font(StandardFont.journal(serif: serif)).foregroundStyle(StandardColor.textSecondary).lineLimit(3)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct JournalEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let entry: JournalEntry?
    let day: Date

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
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        NavigationStack {
            Form {
                Section {
                    DatePicker("Day", selection: $date, in: ...Date(), displayedComponents: .date)
                    TextField("Title", text: $title).font(StandardFont.headline)
                    TextField(JournalPrompts.prompt(for: date, calendar: app.store.journal.calendar), text: $text, axis: .vertical)
                        .font(StandardFont.journal(serif: app.preferences.journalSerif))
                        .lineLimit(8...)
                }
                Section {
                    HStack {
                        ForEach(Mood.allCases, id: \.self) { value in
                            Button { mood = mood == value ? nil : value } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: value.symbol).font(.title3)
                                    Text(value.label).font(StandardFont.caption)
                                }
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .foregroundStyle(mood == value ? StandardColor.textPrimary : StandardColor.textTertiary)
                                .background(mood == value ? StandardColor.surface : .clear, in: RoundedRectangle(cornerRadius: StandardRadius.small))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(mood == value ? .isSelected : [])
                        }
                    }
                } header: { Text("Mood").sectionText() }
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
                    target = try app.store.journal.create(JournalDraft(day: date, title: title.isEmpty ? nil : title, body: text, mood: mood,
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
