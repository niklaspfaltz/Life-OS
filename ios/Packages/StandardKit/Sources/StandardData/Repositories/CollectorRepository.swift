import Foundation
import SwiftData
import StandardCore

@MainActor
public final class CollectorRepository {
    private let changes: ChangeCoordinator
    private var context: ModelContext { changes.context }

    public init(changes: ChangeCoordinator) {
        self.changes = changes
    }

    public func item(id: UUID) -> CollectorItem? {
        var descriptor = FetchDescriptor<CollectorItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    public func items() -> [CollectorItem] {
        (try? context.fetch(FetchDescriptor<CollectorItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
    }

    public func items(matching filter: CollectorFilter) -> [CollectorItem] {
        let models = items()
        let byID = Dictionary(models.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return filter.apply(models.map(\.snapshot)).compactMap { byID[$0.id] }
    }

    public func statistics() -> CollectorStatistics {
        CollectorStatistics.compute(items().map(\.snapshot))
    }

    public func categories() -> [CollectorCategory] {
        (try? context.fetch(FetchDescriptor<CollectorCategory>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.name)]))) ?? []
    }

    public func collections() -> [CollectorCollection] {
        (try? context.fetch(FetchDescriptor<CollectorCollection>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.name)]))) ?? []
    }

    /// Finds a category by name (case- and accent-insensitive), creating a custom one if needed.
    public func category(named name: String) -> CollectorCategory {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let match = categories().first(where: { TextSearch.normalize($0.name) == TextSearch.normalize(trimmed) }) {
            return match
        }
        let category = CollectorCategory(name: trimmed.isEmpty ? BuiltInCollectorCategory.other.rawValue : trimmed,
                                         symbol: BuiltInCollectorCategory.other.symbol, isBuiltIn: false, sortOrder: categories().count)
        context.insert(category)
        return category
    }

    @discardableResult
    public func create(_ draft: CollectionItemDraft, id: UUID? = nil, model: String? = nil, purchaseLocation: String? = nil,
                       tags: [String] = [], photos: [Data] = []) throws -> CollectorItem {
        let item = CollectorItem(name: draft.name.trimmingCharacters(in: .whitespaces))
        if let id { item.id = id }
        item.brand = draft.brand
        item.model = model
        item.category = category(named: draft.category)
        item.purchaseDate = draft.purchaseDate
        item.purchasePrice = draft.purchasePrice
        item.rating = draft.rating.map { min(max($0, 1), 5) }
        item.notes = draft.notes ?? ""
        item.isWishlist = draft.isWishlist
        item.purchaseLocation = purchaseLocation
        item.tags = tags
        context.insert(item)
        for (index, data) in photos.enumerated() {
            let photo = CollectorPhoto(imageData: data, sortOrder: index)
            photo.item = item
            context.insert(photo)
        }
        try changes.commit(.collector)
        return item
    }

    public func apply(_ patch: CollectionItemPatch, to item: CollectorItem) throws {
        if let name = patch.name { item.name = name }
        if let brand = patch.brand { item.brand = brand.isEmpty ? nil : brand }
        if let rating = patch.rating { item.rating = min(max(rating, 1), 5) }
        if let notes = patch.notes { item.notes = notes }
        if let wishlist = patch.isWishlist { item.isWishlist = wishlist }
        if let favorite = patch.isFavorite { item.isFavorite = favorite }
        item.updatedAt = Date()
        try changes.commit(.collector)
    }

    public func saveEdits(to item: CollectorItem) throws {
        item.updatedAt = Date()
        try changes.commit(.collector)
    }

    public func addPhoto(_ data: Data, to item: CollectorItem) throws {
        let photo = CollectorPhoto(imageData: data, sortOrder: (item.photos ?? []).count)
        photo.item = item
        context.insert(photo)
        item.updatedAt = Date()
        try changes.commit(.collector)
    }

    public func deletePhoto(_ photo: CollectorPhoto) throws {
        photo.item?.updatedAt = Date()
        context.delete(photo)
        try changes.commit(.collector)
    }

    /// Moves a wishlist item into the collection (keeps its history).
    public func markOwned(_ item: CollectorItem, purchaseDate: Date?, price: MoneyAmount?) throws {
        item.isWishlist = false
        item.purchaseDate = purchaseDate ?? item.purchaseDate
        if let price { item.purchasePrice = price }
        item.updatedAt = Date()
        try changes.commit(.collector)
    }

    @discardableResult
    public func createCollection(name: String) throws -> CollectorCollection {
        let collection = CollectorCollection(name: name)
        collection.sortOrder = collections().count
        context.insert(collection)
        try changes.commit(.collector)
        return collection
    }

    public func setMembership(_ item: CollectorItem, in collection: CollectorCollection, _ member: Bool) throws {
        var items = collection.items ?? []
        if member, !items.contains(where: { $0.id == item.id }) {
            items.append(item)
        } else if !member {
            items.removeAll { $0.id == item.id }
        }
        collection.items = items
        try changes.commit(.collector)
    }

    public func deleteCollection(_ collection: CollectorCollection) throws {
        context.delete(collection)
        try changes.commit(.collector)
    }

    public func delete(_ item: CollectorItem) throws {
        context.delete(item)
        try changes.commit(.collector)
    }
}
