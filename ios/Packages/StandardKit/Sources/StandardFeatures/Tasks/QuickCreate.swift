import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// A small sheet for making a task list in one step: a name, a colour, done.
/// `onCreated` receives the new list so callers can select it right away.
struct NewListSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var onCreated: (TaskList) -> Void = { _ in }

    @State private var name = ""
    @State private var colorHex: String?
    @State private var error: String?
    @FocusState private var focused: Bool

    static let suggestions = ["Work", "School", "Home", "Errands", "Sport", "Shopping", "Ideas", "Travel"]

    var body: some View {
        let existing = Set(app.store.tasks.lists().map { $0.name.lowercased() })
        NavigationStack {
            Form {
                Section {
                    TextField("List name", text: $name)
                        .font(StandardFont.headline)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(save)
                        .accessibilityIdentifier("newList.name")
                    ColorChoiceRow(selection: Binding(get: { colorHex ?? defaultColor }, set: { colorHex = $0 }))
                }
                let open = Self.suggestions.filter { !existing.contains($0.lowercased()) }
                if !open.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(open, id: \.self) { suggestion in
                                    Button(suggestion) { name = suggestion }
                                        .buttonStyle(.bordered)
                                        .tint(StandardColor.accent)
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    } header: { Text("Suggestions").sectionText() }
                }
                if existing.contains(trimmed.lowercased()) {
                    Section {
                        Text("A list with this name already exists.")
                            .font(StandardFont.caption)
                            .foregroundStyle(StandardColor.warning)
                    }
                }
            }
            .navigationTitle("New list")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: save)
                        .disabled(trimmed.isEmpty || existing.contains(trimmed.lowercased()))
                }
            }
            .errorAlert($error)
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private var defaultColor: String {
        let palette = StandardColor.categoryPalette
        return palette[app.store.tasks.lists().count % palette.count]
    }

    private func save() {
        guard !trimmed.isEmpty,
              !app.store.tasks.lists().contains(where: { $0.name.lowercased() == trimmed.lowercased() }) else { return }
        var created: TaskList?
        perform($error) { created = try app.store.tasks.createList(name: trimmed, colorHex: colorHex ?? defaultColor) }
        if let created {
            onCreated(created)
            dismiss()
        }
    }
}

/// A row of colour swatches from the category palette.
struct ColorChoiceRow: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 10) {
            ForEach(StandardColor.categoryPalette, id: \.self) { hex in
                Button {
                    selection = hex
                } label: {
                    Circle()
                        .fill(StandardColor.category(hex))
                        .frame(width: 26, height: 26)
                        .overlay(Circle().strokeBorder(StandardColor.textPrimary, lineWidth: selection == hex ? 2 : 0).padding(-3))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Colour \(hex)")
                .accessibilityAddTraits(selection == hex ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

/// Ready-made starting points for a goal. Picking one fills the title, horizon and milestones;
/// everything stays editable before it is saved.
struct GoalTemplate: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    let horizon: GoalHorizon
    let milestones: [String]

    static let all: [GoalTemplate] = [
        GoalTemplate(id: "fitness", title: "Get fitter", symbol: "figure.run", horizon: .short,
                     milestones: ["Pick a weekly training plan", "Train 3× a week for 4 weeks", "Repeat the first test workout"]),
        GoalTemplate(id: "exam", title: "Pass the exam", symbol: "graduationcap", horizon: .short,
                     milestones: ["Collect all material", "Make a study plan", "Finish one practice exam", "Review weak topics"]),
        GoalTemplate(id: "read", title: "Read 12 books this year", symbol: "book", horizon: .long,
                     milestones: ["3 books", "6 books", "9 books", "12 books"]),
        GoalTemplate(id: "save", title: "Save for something", symbol: "banknote", horizon: .long,
                     milestones: ["Set the amount", "Automate a monthly transfer", "Reach half", "Reach the amount"]),
        GoalTemplate(id: "skill", title: "Learn a new skill", symbol: "lightbulb", horizon: .long,
                     milestones: ["Choose a course or book", "Practise 20 min a day for 2 weeks", "Build a small project"]),
        GoalTemplate(id: "sleep", title: "Sleep better", symbol: "moon.zzz", horizon: .short,
                     milestones: ["Fixed bedtime for a week", "No screens 30 min before bed", "Average 7 h+ for 2 weeks"]),
        GoalTemplate(id: "language", title: "Learn a language", symbol: "character.bubble", horizon: .long,
                     milestones: ["Basics and pronunciation", "First simple conversation", "Read a short article"]),
        GoalTemplate(id: "habit", title: "Build a daily routine", symbol: "sunrise", horizon: .short,
                     milestones: ["Write the routine down", "Keep it 7 days", "Keep it 21 days"]),
    ]
}

/// Inline goal creation: type a title and press Done, or start from a template.
///
/// Every control stays whole on screen at every text size: the title field gets its own line at
/// accessibility sizes, and the templates are a menu rather than a row of chips running off the
/// edge (a half-visible chip fails the contrast audit and cannot be read).
struct QuickGoalSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var error: String?
    var onTemplate: (GoalTemplate) -> Void

    @State private var title = ""
    @State private var horizon: GoalHorizon = .short
    @FocusState private var focused: Bool

    var body: some View {
        Section {
            let row = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: StandardSpacing.xxs))
                : AnyLayout(HStackLayout(spacing: StandardSpacing.xs))
            row {
                HStack(spacing: StandardSpacing.xs) {
                    Image(systemName: "plus.circle.fill").foregroundStyle(StandardColor.accent).accessibilityHidden(true)
                    TextField("New goal", text: $title)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(create)
                        .accessibilityIdentifier("goals.quickAdd")
                        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                }
                horizonMenu
            }
            Menu {
                ForEach(GoalTemplate.all) { template in
                    Button { onTemplate(template) } label: {
                        Label(template.title, systemImage: template.symbol)
                    }
                }
            } label: {
                // A menu label is cut rather than wrapped: at accessibility sizes the word alone fits.
                HStack(spacing: StandardSpacing.xs) {
                    if !dynamicTypeSize.isAccessibilitySize {
                        Image(systemName: "rectangle.stack").accessibilityHidden(true)
                    }
                    Text("Templates")
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("goals.templates")
        } header: {
            Text("Start a goal").sectionText()
        } footer: {
            Text("Type a title and press Done. A quick goal is tracked by hand; add milestones later in its detail. A template opens the editor prefilled.")
                .sectionText()
        }
    }

    /// Short or long term for the quick goal, with a full-size tap target.
    private var horizonMenu: some View {
        Menu {
            Picker("Horizon", selection: $horizon) {
                Text("Short term").tag(GoalHorizon.short)
                Text("Long term").tag(GoalHorizon.long)
            }
        } label: {
            HStack(spacing: StandardSpacing.xxs) {
                Text(horizon == .short ? "Short term" : "Long term")
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .font(StandardFont.caption)
            .foregroundStyle(StandardColor.textSecondary)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .fixedSize()
        .accessibilityLabel("Horizon")
        .accessibilityValue(horizon == .short ? "Short term" : "Long term")
    }

    private func create() {
        let text = title.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        perform($error) { _ = try app.store.goals.create(GoalDraft(title: text, horizon: horizon)) }
        title = ""
        focused = true
    }
}
