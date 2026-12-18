import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Personal knowledge base: notes, ideas, book summaries, quotes and learnings, linked with
/// [[wiki links]].
struct KnowledgeView: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var kind: KnowledgeKind?
    @State private var favoritesOnly = false
    @State private var creating = false
    @State private var writing = false

    var body: some View {
        let _ = app.store.changes.revision
        let notes = app.store.knowledge.search(search, kind: kind, favoritesOnly: favoritesOnly)
        let handwriting = app.store.knowledge.recognizedHandwriting()
        List {
            Section {
                FlowLayout {
                    FilterChip("All", selected: kind == nil) { kind = nil }
                    ForEach(KnowledgeKind.allCases, id: \.self) { value in
                        FilterChip(value.title, selected: kind == value) { kind = value }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if notes.isEmpty {
                EmptyStateView(symbol: "books.vertical", title: search.isEmpty ? "Your knowledge base" : "No matches",
                               message: "Capture ideas, book notes and quotes. Link notes with [[Title]].", actionTitle: "New note") { creating = true }
                    .listRowBackground(Color.clear)
            }
            ForEach(notes) { note in
                NavigationLink { KnowledgeNoteDetail(note: note) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(systemName: note.kind.symbol).foregroundStyle(StandardColor.textSecondary)
                            Text(note.title).font(StandardFont.headline).lineLimit(1)
                            if handwriting[note.id] != nil {
                                Image(systemName: "pencil.and.scribble").font(.caption).foregroundStyle(StandardColor.textSecondary)
                                    .accessibilityLabel("Handwritten")
                            }
                            if note.isFavorite { Image(systemName: "star.fill").font(.caption).foregroundStyle(StandardColor.accent) }
                        }
                        let preview = note.body.isEmpty ? (handwriting[note.id] ?? "") : note.body
                        if !preview.isEmpty {
                            Text(preview).font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary).lineLimit(2)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .searchable(text: $search, prompt: "Search notes")
        .navigationTitle("Knowledge")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Toggle(isOn: $favoritesOnly) { Image(systemName: favoritesOnly ? "star.fill" : "star") }
                    .toggleStyle(.button)
                    .accessibilityLabel("Favourites only")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { creating = true } label: { Label("Typed note", systemImage: "keyboard") }
                    Button { writing = true } label: { Label("Handwritten note", systemImage: "pencil.and.scribble") }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New note")
            }
        }
        .sheet(isPresented: $creating) { KnowledgeEditor(note: nil, kind: kind ?? .note) }
        .fullScreenCover(isPresented: $writing) { HandwritingEditor(note: nil) }
    }
}

struct KnowledgeNoteDetail: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let note: KnowledgeNote
    @State private var editing = false
    @State private var writing = false
    @State private var confirmDelete = false
    @State private var confirmRemoveHandwriting = false
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let links = app.store.knowledge.links(from: note)
        let backlinks = app.store.knowledge.backlinks(to: note)
        let handwriting = app.store.knowledge.drawing(forNote: note.id)
        List {
            Section {
                VStack(alignment: .leading, spacing: StandardSpacing.s) {
                    Label(note.kind.title, systemImage: note.kind.symbol).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                    Text(note.title).font(StandardFont.title)
                    if let author = note.author, !author.isEmpty { Text(author).foregroundStyle(StandardColor.textSecondary) }
                    if !note.body.isEmpty {
                        Text(note.body).font(StandardFont.journal(serif: app.preferences.journalSerif)).textSelection(.enabled)
                    }
                    if let source = note.source, !source.isEmpty {
                        Text("Source: \(source)").font(StandardFont.footnote).foregroundStyle(StandardColor.textTertiary)
                    }
                    if !note.tags.isEmpty {
                        HStack { ForEach(note.tags, id: \.self) { TagChip("#\($0)") } }
                    }
                }
                .padding(.vertical, StandardSpacing.xs)
            }
            if let handwriting {
                Section {
                    Button { writing = true } label: { HandwritingPreview(drawing: handwriting) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the page to write on")
                    if !handwriting.recognizedText.isEmpty {
                        DisclosureGroup("Text in the handwriting") {
                            Text(handwriting.recognizedText).font(StandardFont.footnote).textSelection(.enabled)
                        }
                    }
                } header: { Text("Handwriting").sectionText() } footer: {
                    Text("The text is recognised on this device so search finds it. Handwriting is not shared with Claude.").sectionText()
                }
            }
            if !links.isEmpty {
                Section {
                    ForEach(links) { linked in NavigationLink(linked.title) { KnowledgeNoteDetail(note: linked) } }
                } header: { Text("Links").sectionText() }
            }
            if !backlinks.isEmpty {
                Section {
                    ForEach(backlinks) { linked in NavigationLink(linked.title) { KnowledgeNoteDetail(note: linked) } }
                } header: { Text("Linked from").sectionText() }
            }
            Section {
                Button(handwriting == nil ? "Write by hand" : "Continue writing") { writing = true }
                if let handwriting, let data = handwriting.drawingData {
                    ShareLink(item: HandwritingImage(drawingData: data, pageWidth: handwriting.pageWidth, paper: handwriting.paper),
                              preview: SharePreview(note.title, image: Image(systemName: "pencil.and.scribble"))) {
                        Text("Share handwriting as a picture")
                    }
                    Button("Remove handwriting", role: .destructive) { confirmRemoveHandwriting = true }
                }
            }
            Section {
                Button(note.isFavorite ? "Remove from favourites" : "Add to favourites") {
                    note.isFavorite.toggle()
                    perform($error) { try app.store.knowledge.saveEdits(to: note) }
                }
                Button("Delete note", role: .destructive) { confirmDelete = true }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Edit") { editing = true } } }
        .sheet(isPresented: $editing) { KnowledgeEditor(note: note, kind: note.kind) }
        .fullScreenCover(isPresented: $writing) { HandwritingEditor(note: note) }
        .confirmationDialog("Remove the handwriting?", isPresented: $confirmRemoveHandwriting, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { perform($error) { try app.store.knowledge.removeHandwriting(from: note) } }
        } message: {
            Text("The note stays; its handwriting is deleted on all your devices.")
        }
        .confirmationDialog("Delete this note?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                perform($error) { try app.store.knowledge.delete(note) }
                dismiss()
            }
        }
        .errorAlert($error)
    }
}

struct KnowledgeEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let note: KnowledgeNote?
    let kind: KnowledgeKind

    @State private var title = ""
    @State private var bodyText = ""
    @State private var selectedKind: KnowledgeKind = .note
    @State private var author = ""
    @State private var source = ""
    @State private var category = ""
    @State private var tags: [String] = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $selectedKind) {
                        ForEach(KnowledgeKind.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    TextField("Title", text: $title).font(StandardFont.headline)
                    TextField("Write… link other notes with [[Title]]", text: $bodyText, axis: .vertical)
                        .font(StandardFont.journal(serif: app.preferences.journalSerif))
                        .lineLimit(8...)
                }
                Section {
                    if selectedKind == .bookSummary || selectedKind == .quote {
                        TextField(selectedKind == .quote ? "Who said it" : "Author", text: $author)
                    }
                    TextField("Source or link", text: $source).textInputAutocapitalization(.never)
                    TextField("Category", text: $category)
                    TagField(tags: $tags)
                }
            }
            .navigationTitle(note == nil ? "New note" : "Edit note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .errorAlert($error)
            .onAppear {
                guard !loaded else { return }
                loaded = true
                selectedKind = kind
                guard let note else { return }
                title = note.title
                bodyText = note.body
                author = note.author ?? ""
                source = note.source ?? ""
                category = note.category ?? ""
                tags = note.tags
            }
        }
    }

    private func save() {
        perform($error) {
            if let note {
                note.title = title
                note.body = bodyText
                note.kind = selectedKind
                note.author = author.isEmpty ? nil : author
                note.source = source.isEmpty ? nil : source
                note.category = category.isEmpty ? nil : category
                note.tags = tags
                try app.store.knowledge.saveEdits(to: note)
            } else {
                _ = try app.store.knowledge.create(NoteDraft(title: title, body: bodyText, kind: selectedKind, tags: tags),
                                                   category: category.isEmpty ? nil : category, source: source.isEmpty ? nil : source,
                                                   author: author.isEmpty ? nil : author)
            }
        }
        dismiss()
    }
}
