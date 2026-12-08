import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI

/// Settings → Planner & calendars → Calendar accounts: the accounts this iPhone's Calendar
/// app has (Google, Outlook, Exchange, iCloud, CalDAV …), calendars subscribed to by link,
/// and how to add each kind of calendar.
struct CalendarAccountsView: View {
    @Environment(AppModel.self) private var app
    @State private var access: CalendarAccess = .notDetermined
    @State private var calendars: [CalendarInfo] = []
    @State private var adding = false

    var body: some View {
        let store = app.calendarSubscriptions
        Form {
            Section {
                if access.canRead {
                    let accounts = Dictionary(grouping: calendars, by: \.sourceTitle)
                    if accounts.isEmpty {
                        Text("No calendar accounts yet.").foregroundStyle(StandardColor.textSecondary)
                    }
                    ForEach(accounts.keys.sorted(), id: \.self) { source in
                        let items = accounts[source] ?? []
                        InfoRow(source.isEmpty ? "On this iPhone" : source,
                                value: "\(items.count) calendar\(items.count == 1 ? "" : "s")")
                    }
                } else {
                    Text(access == .denied
                         ? "Allow full access in the Settings app → Privacy & Security → Calendars → STANDARD."
                         : "Connect Apple Calendar in Planner & calendars to use the accounts on this iPhone.")
                        .font(StandardFont.footnote)
                        .foregroundStyle(StandardColor.textSecondary)
                }
            } header: { Text("Accounts on this iPhone").sectionText() } footer: {
                Text("Google, Outlook, Exchange, Yahoo, iCloud and CalDAV accounts added in the Settings app appear here. STANDARD changes their events only when you save a change or approve one from Claude.")
                    .sectionText()
            }

            Section {
                ForEach(store.subscriptions) { subscription in
                    NavigationLink {
                        SubscriptionDetailView(id: subscription.id)
                    } label: {
                        SubscriptionRow(subscription: subscription, refreshing: store.refreshing.contains(subscription.id))
                    }
                }
                Button {
                    adding = true
                } label: {
                    Label("Add subscription", systemImage: "plus")
                }
                .disabled(store.subscriptions.count >= CalendarSubscription.maxSubscriptions)
            } header: { Text("Subscriptions").sectionText() } footer: {
                Text("Read-only calendars from a link (.ics or webcal://), such as Google's secret address, a published Outlook calendar, school, sports or holidays. Updated every hour while you use STANDARD. Links stay in this device's Keychain.")
                    .sectionText()
            }

            Section {
                ForEach(CalendarProviderGuide.all) { provider in
                    NavigationLink(provider.name) { CalendarProviderView(provider: provider) }
                }
            } header: { Text("Add a calendar").sectionText() }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Calendar accounts")
        .sheet(isPresented: $adding) { AddSubscriptionView() }
        .refreshable { await store.refreshAll() }
        .task {
            access = app.calendarProvider.access
            calendars = access.canRead ? app.calendarProvider.calendars() : []
        }
    }
}

private struct SubscriptionRow: View {
    let subscription: CalendarSubscription
    let refreshing: Bool

    var body: some View {
        HStack(spacing: StandardSpacing.s) {
            CategoryDot(subscription.colorHex)
            VStack(alignment: .leading, spacing: 2) {
                Text(subscription.name).foregroundStyle(subscription.isEnabled ? StandardColor.textPrimary : StandardColor.textTertiary)
                Text(detail).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                if let error = subscription.lastError {
                    Text(error).font(StandardFont.caption).foregroundStyle(StandardColor.warning)
                }
            }
            Spacer()
            if refreshing { ProgressView().accessibilityLabel("Updating") }
        }
    }

    private var detail: String {
        var parts = [subscription.host, "\(subscription.eventCount) entr\(subscription.eventCount == 1 ? "y" : "ies")"]
        if !subscription.isEnabled { parts.append("Off") }
        if let date = subscription.lastRefresh { parts.append("updated " + date.formatted(.relative(presentation: .named))) }
        return parts.joined(separator: " · ")
    }
}

/// Adds a subscription: link, name, colour and whether its entries block time.
struct AddSubscriptionView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var name = ""
    @State private var colorHex: String? = StandardColor.categoryPalette.first
    @State private var blocksTime = true
    @State private var adding = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https:// or webcal://", text: $link, axis: .vertical)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(1...4)
                    if link.isEmpty {
                        PasteButton(payloadType: URL.self) { urls in
                            if let url = urls.first { link = url.absoluteString }
                        }
                        .labelStyle(.titleAndIcon)
                    }
                } header: { Text("Link").sectionText() } footer: {
                    Text("Only secure links are used. Anyone with a secret link can read the calendar, so STANDARD keeps it in the Keychain and never shares it.")
                        .sectionText()
                }
                Section {
                    TextField("Name (optional)", text: $name)
                    ColorRow(selection: $colorHex)
                    Toggle("Blocks time", isOn: $blocksTime)
                } footer: {
                    Text("Turn off “Blocks time” for calendars that are only for information, so the day planner still counts that time as free.")
                        .sectionText()
                }
            }
            .navigationTitle("Add subscription")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if adding {
                        ProgressView()
                    } else {
                        Button("Add", action: add).disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .errorAlert($error)
        }
    }

    private func add() {
        adding = true
        Task {
            defer { adding = false }
            do {
                try await app.calendarSubscriptions.add(name: name, link: link, colorHex: colorHex, blocksTime: blocksTime)
                dismiss()
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? (error as? ToolWriteError)?.message ?? error.localizedDescription
            }
        }
    }
}

private struct ColorRow: View {
    @Binding var selection: String?

    var body: some View {
        HStack {
            Text("Colour")
            Spacer()
            ForEach(StandardColor.categoryPalette.prefix(6), id: \.self) { hex in
                Button { selection = hex } label: {
                    Circle()
                        .fill(StandardColor.category(hex))
                        .frame(width: 22, height: 22)
                        .overlay { if selection == hex { Circle().strokeBorder(StandardColor.textPrimary, lineWidth: 2).padding(-4) } }
                        .frame(width: 34, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Colour \(hex)")
                .accessibilityAddTraits(selection == hex ? .isSelected : [])
            }
        }
    }
}

/// One subscription: on or off, name, colour, blocks time, update now, remove.
struct SubscriptionDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var confirmRemove = false

    var body: some View {
        let store = app.calendarSubscriptions
        if let subscription = store.subscriptions.first(where: { $0.id == id }) {
            Form {
                Section {
                    Toggle("Show", isOn: binding(\.isEnabled, subscription))
                    TextField("Name", text: binding(\.name, subscription))
                    ColorRow(selection: binding(\.colorHex, subscription))
                    Toggle("Blocks time", isOn: binding(\.blocksTime, subscription))
                }
                Section {
                    InfoRow("Address", value: subscription.host)
                    InfoRow("Entries", value: "\(subscription.eventCount)")
                    if let date = subscription.lastRefresh {
                        InfoRow("Updated", value: date.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let error = subscription.lastError {
                        Text(error).font(StandardFont.footnote).foregroundStyle(StandardColor.warning)
                    }
                    Button("Update now") { Task { await store.refresh(id) } }
                        .disabled(store.refreshing.contains(id))
                }
                Section {
                    Button("Remove subscription", role: .destructive) { confirmRemove = true }
                } footer: {
                    Text("Removes the calendar from STANDARD only. The calendar itself is not changed.").sectionText()
                }
            }
            .scrollContentBackground(.hidden)
            .standardScreen()
            .navigationTitle(subscription.name)
            .confirmationDialog("Remove “\(subscription.name)”?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    store.remove(id)
                    dismiss()
                }
            } message: {
                Text("Its entries disappear from STANDARD. You can add the link again later.")
            }
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<CalendarSubscription, Value>, _ current: CalendarSubscription) -> Binding<Value> {
        Binding(get: { app.calendarSubscriptions.subscriptions.first { $0.id == id }?[keyPath: keyPath] ?? current[keyPath: keyPath] },
                set: { value in app.calendarSubscriptions.update(id) { $0[keyPath: keyPath] = value } })
    }
}

/// How to add one provider's calendars.
struct CalendarProviderView: View {
    let provider: CalendarProviderGuide
    @State private var adding = false

    var body: some View {
        Form {
            Section {
                ForEach(Array(provider.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: StandardSpacing.s) {
                        Text("\(index + 1)").font(StandardFont.headline).foregroundStyle(StandardColor.accent).frame(width: 20)
                        Text(step)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: { Text(methodsTitle).sectionText() } footer: {
                if let note = provider.note { Text(note).sectionText() }
            }
            if provider.methods.contains(.iosAccount) || provider.methods.contains(.caldav) {
                Section {
                    Text("After adding the account, its calendars show up in STANDARD by themselves. Choose which ones in Planner & calendars → Show calendars.")
                        .font(StandardFont.footnote)
                        .foregroundStyle(StandardColor.textSecondary)
                }
            }
            if provider.methods.contains(.subscription) {
                Section {
                    Button("Add a subscription") { adding = true }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle(provider.name)
        .sheet(isPresented: $adding) { AddSubscriptionView() }
    }

    private var methodsTitle: String {
        provider.methods.map { method in
            switch method {
            case .iosAccount: "Account in the Settings app"
            case .caldav: "CalDAV account"
            case .subscription: "Subscription by link"
            }
        }.joined(separator: " · ")
    }
}
