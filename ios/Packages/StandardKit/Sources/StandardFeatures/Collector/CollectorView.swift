import PhotosUI
import SwiftUI
import UIKit
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

struct CollectorView: View {
    @Environment(AppModel.self) private var app
    @State private var filter = CollectorFilter()
    @State private var creating = false

    var body: some View {
        let _ = app.store.changes.revision
        let items = app.store.collector.items(matching: filter)
        let stats = app.store.collector.statistics()
        ScrollView {
            VStack(alignment: .leading, spacing: StandardSpacing.l) {
                HStack {
                    StatTile("Owned", value: "\(stats.ownedCount)")
                    StatTile("Wishlist", value: "\(stats.wishlistCount)")
                    StatTile("Recorded value", value: stats.recordedPurchaseTotals.first.map(MoneyText.format) ?? "—",
                             footnote: stats.itemsWithoutPrice > 0 ? "\(stats.itemsWithoutPrice) without price" : nil)
                }
                Picker("Show", selection: $filter.ownership) {
                    Text("Collection").tag(CollectorFilter.Ownership.owned)
                    Text("Wishlist").tag(CollectorFilter.Ownership.wishlist)
                    Text("All").tag(CollectorFilter.Ownership.all)
                }
                .pickerStyle(.segmented)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        chip("All", selected: filter.category == nil) { filter.category = nil }
                        ForEach(app.store.collector.categories()) { category in
                            chip(category.name, selected: filter.category == category.name) { filter.category = category.name }
                        }
                    }
                }
                if items.isEmpty {
                    EmptyStateView(symbol: "archivebox", title: filter.ownership == .wishlist ? "Wishlist is empty" : "Nothing here yet",
                                   message: "Add watches, perfumes, books — anything you collect.", actionTitle: "Add item") { creating = true }
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: StandardSpacing.s), GridItem(.flexible(), spacing: StandardSpacing.s)],
                              spacing: StandardSpacing.s) {
                        ForEach(items) { item in
                            NavigationLink { CollectorItemDetail(item: item) } label: { CollectorCard(item: item) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, StandardSpacing.screenMargin)
            .padding(.vertical, StandardSpacing.m)
        }
        .standardScreen()
        .searchable(text: $filter.searchText, prompt: "Search collection")
        .navigationTitle("Collector")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Picker("Sort", selection: $filter.sort) {
                        Text("Recently added").tag(CollectorFilter.Sort.recent)
                        Text("Name").tag(CollectorFilter.Sort.name)
                        Text("Brand").tag(CollectorFilter.Sort.brand)
                        Text("Rating").tag(CollectorFilter.Sort.rating)
                        Text("Price").tag(CollectorFilter.Sort.price)
                    }
                    Toggle("Favourites only", isOn: $filter.favoritesOnly)
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle")
                }
                .accessibilityLabel("Sort and filter")
            }
            ToolbarItem(placement: .topBarTrailing) { AddButton(label: "Add item") { creating = true } }
        }
        .sheet(isPresented: $creating) { CollectorItemEditor(item: nil, wishlist: filter.ownership == .wishlist) }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(StandardFont.footnote.weight(selected ? .semibold : .regular))
                .padding(.horizontal, StandardSpacing.s).padding(.vertical, 6)
                .foregroundStyle(selected ? StandardColor.background : StandardColor.textPrimary)
                .background(selected ? StandardColor.charcoal : StandardColor.surface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

enum MoneyText {
    static func format(_ amount: MoneyAmount) -> String {
        amount.majorValue.formatted(.currency(code: amount.currencyCode))
    }
}

struct CollectorCard: View {
    let item: CollectorItem

    var body: some View {
        VStack(alignment: .leading, spacing: StandardSpacing.xs) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let data = item.coverPhoto?.imageData, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        StandardColor.surface.overlay(
                            Image(systemName: BuiltInCollectorCategory(rawValue: item.category?.name ?? "")?.symbol ?? item.category?.symbol ?? "shippingbox")
                                .font(.system(size: 28, weight: .light)).foregroundStyle(StandardColor.textTertiary))
                    }
                }
                .frame(height: 140)
                .frame(maxWidth: .infinity)
                .clipped()
                if item.isFavorite {
                    Image(systemName: "heart.fill").font(.caption).foregroundStyle(StandardColor.accent).padding(8)
                        .accessibilityLabel("Favourite")
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: StandardRadius.medium, style: .continuous))
            Text(item.name).font(StandardFont.callout.weight(.medium)).lineLimit(1)
            Text([item.brand, item.category?.name].compactMap { $0 }.joined(separator: " · "))
                .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

struct CollectorItemDetail: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let item: CollectorItem
    @State private var editing = false
    @State private var confirmDelete = false
    @State private var newCollection = ""
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let photos = (item.photos ?? []).sorted { $0.sortOrder < $1.sortOrder }
        List {
            if !photos.isEmpty {
                Section {
                    TabView {
                        ForEach(photos) { photo in
                            if let data = photo.imageData, let image = UIImage(data: data) {
                                Image(uiImage: image).resizable().scaledToFit()
                            }
                        }
                    }
                    .tabViewStyle(.page)
                    .frame(height: 280)
                    .listRowInsets(EdgeInsets())
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(StandardFont.title)
                    if let brand = item.brand { Text([brand, item.model].compactMap { $0 }.joined(separator: " ")).foregroundStyle(StandardColor.textSecondary) }
                    if let rating = item.rating, rating > 0 {
                        Text(String(repeating: "★", count: rating) + String(repeating: "☆", count: max(0, 5 - rating)))
                            .foregroundStyle(StandardColor.accent).accessibilityLabel("Rating \(rating) of 5")
                    }
                }
            }
            Section("Details") {
                LabeledContent("Category", value: item.category?.name ?? "Other")
                LabeledContent("Status", value: item.isWishlist ? "Wishlist" : "Owned")
                if let date = item.purchaseDate { LabeledContent("Purchased", value: date.formatted(date: .abbreviated, time: .omitted)) }
                if let price = item.purchasePrice { LabeledContent("Price", value: MoneyText.format(price)) }
                if let place = item.purchaseLocation, !place.isEmpty { LabeledContent("Bought at", value: place) }
                if !item.tags.isEmpty { LabeledContent("Tags", value: item.tags.joined(separator: ", ")) }
            }
            if !item.itemDescription.isEmpty || !item.notes.isEmpty {
                Section("Notes") {
                    if !item.itemDescription.isEmpty { Text(item.itemDescription) }
                    if !item.notes.isEmpty { Text(item.notes).foregroundStyle(StandardColor.textSecondary) }
                }
            }
            Section("Collections") {
                ForEach(app.store.collector.collections()) { collection in
                    let member = (item.collections ?? []).contains { $0.id == collection.id }
                    Toggle(collection.name, isOn: Binding(get: { member }, set: { value in
                        perform($error) { try app.store.collector.setMembership(item, in: collection, value) }
                    }))
                }
                HStack {
                    TextField("New collection", text: $newCollection)
                    Button("Add") {
                        let name = newCollection.trimmingCharacters(in: .whitespaces)
                        guard !name.isEmpty else { return }
                        perform($error) {
                            let collection = try app.store.collector.createCollection(name: name)
                            try app.store.collector.setMembership(item, in: collection, true)
                        }
                        newCollection = ""
                    }
                }
            }
            Section {
                Button(item.isFavorite ? "Remove from favourites" : "Add to favourites") {
                    item.isFavorite.toggle()
                    perform($error) { try app.store.collector.saveEdits(to: item) }
                }
                if item.isWishlist {
                    Button("Mark as owned") { perform($error) { try app.store.collector.markOwned(item, purchaseDate: Date(), price: nil) } }
                }
                Button("Delete item", role: .destructive) { confirmDelete = true }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Edit") { editing = true } } }
        .sheet(isPresented: $editing) { CollectorItemEditor(item: item, wishlist: item.isWishlist) }
        .confirmationDialog("Delete \(item.name) and its photos?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                perform($error) { try app.store.collector.delete(item) }
                dismiss()
            }
        }
        .errorAlert($error)
    }
}

struct CollectorItemEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let item: CollectorItem?
    let wishlist: Bool

    @State private var name = ""
    @State private var brand = ""
    @State private var model = ""
    @State private var categoryName = BuiltInCollectorCategory.other.rawValue
    @State private var isWishlist = false
    @State private var purchaseDate: Date?
    @State private var priceText = ""
    @State private var currency = Locale.current.currency?.identifier ?? "EUR"
    @State private var location = ""
    @State private var rating = 0
    @State private var details = ""
    @State private var notes = ""
    @State private var tags: [String] = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var newPhotos: [Data] = []
    @State private var loaded = false
    @State private var error: String?

    private var price: MoneyAmount? {
        let normalized = priceText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let value = Double(normalized), value >= 0 else { return nil }
        return MoneyAmount(major: value, currencyCode: currency)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name).font(StandardFont.headline)
                    TextField("Brand", text: $brand)
                    TextField("Model / reference", text: $model)
                    Picker("Category", selection: $categoryName) {
                        ForEach(app.store.collector.categories()) { Text($0.name).tag($0.name) }
                    }
                    Toggle("On my wishlist", isOn: $isWishlist)
                }
                Section("Purchase") {
                    OptionalDateRow(title: "Purchase date", date: $purchaseDate)
                    HStack {
                        TextField("Price", text: $priceText).keyboardType(.decimalPad)
                        Picker("Currency", selection: $currency) {
                            ForEach(["EUR", "USD", "GBP", "CHF", "JPY", "SEK", "DKK", "NOK", "PLN", "CAD", "AUD"], id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                    }
                    TextField("Bought at", text: $location)
                }
                Section("Rating") {
                    HStack {
                        ForEach(1...5, id: \.self) { star in
                            Button { rating = rating == star ? 0 : star } label: {
                                Image(systemName: star <= rating ? "star.fill" : "star").foregroundStyle(StandardColor.accent)
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(star) stars")
                        }
                    }
                }
                Section("Notes") {
                    TextField("Description", text: $details, axis: .vertical).lineLimit(2...6)
                    TextField("Personal notes", text: $notes, axis: .vertical).lineLimit(2...6)
                    TagField(tags: $tags)
                }
                Section("Photos") {
                    let existing = (item?.photos ?? []).sorted { $0.sortOrder < $1.sortOrder }
                    if !existing.isEmpty || !newPhotos.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(existing) { photo in
                                    PhotoThumbnail(data: photo.imageData).contextMenu {
                                        Button("Remove photo", role: .destructive) { perform($error) { try app.store.collector.deletePhoto(photo) } }
                                    }
                                }
                                ForEach(newPhotos.indices, id: \.self) { PhotoThumbnail(data: newPhotos[$0]) }
                            }
                        }
                    }
                    PhotosPicker(selection: $picked, maxSelectionCount: 8, matching: .images) {
                        Label("Add photos", systemImage: "photo.on.rectangle")
                    }
                }
            }
            .navigationTitle(item == nil ? "New item" : "Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onChange(of: picked) { _, items in
                Task {
                    var result: [Data] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self) { result.append(ImageDownscaler.jpeg(data)) }
                    }
                    newPhotos = result
                }
            }
            .errorAlert($error)
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        isWishlist = wishlist
        guard let item else { return }
        name = item.name
        brand = item.brand ?? ""
        model = item.model ?? ""
        categoryName = item.category?.name ?? BuiltInCollectorCategory.other.rawValue
        purchaseDate = item.purchaseDate
        if let price = item.purchasePrice {
            priceText = String(price.majorValue)
            currency = price.currencyCode
        }
        location = item.purchaseLocation ?? ""
        rating = item.rating ?? 0
        details = item.itemDescription
        notes = item.notes
        tags = item.tags
    }

    private func save() {
        var ok = true
        perform($error) {
            do {
                if let item {
                    item.name = name
                    item.brand = brand.isEmpty ? nil : brand
                    item.model = model.isEmpty ? nil : model
                    item.category = app.store.collector.category(named: categoryName)
                    item.isWishlist = isWishlist
                    item.purchaseDate = purchaseDate
                    item.purchasePrice = price
                    item.purchaseLocation = location.isEmpty ? nil : location
                    item.rating = rating == 0 ? nil : rating
                    item.itemDescription = details
                    item.notes = notes
                    item.tags = tags
                    try app.store.collector.saveEdits(to: item)
                    for data in newPhotos { try app.store.collector.addPhoto(data, to: item) }
                } else {
                    let draft = CollectionItemDraft(name: name, brand: brand.isEmpty ? nil : brand, category: categoryName, purchaseDate: purchaseDate,
                                                    purchasePrice: price, rating: rating == 0 ? nil : rating, notes: notes.isEmpty ? nil : notes,
                                                    isWishlist: isWishlist)
                    let created = try app.store.collector.create(draft, model: model.isEmpty ? nil : model,
                                                                 purchaseLocation: location.isEmpty ? nil : location, tags: tags, photos: newPhotos)
                    if !details.isEmpty {
                        created.itemDescription = details
                        try app.store.collector.saveEdits(to: created)
                    }
                }
            } catch {
                ok = false
                throw error
            }
        }
        if ok { dismiss() }
    }
}
