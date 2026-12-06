import Foundation

/// The built-in collector categories. Users can add their own (stored by name).
public enum BuiltInCollectorCategory: String, CaseIterable, Sendable {
    case watches = "Watches"
    case perfumes = "Perfumes"
    case clothing = "Clothing"
    case shoes = "Shoes"
    case accessories = "Accessories"
    case electronics = "Electronics"
    case books = "Books"
    case other = "Other"

    public var symbol: String {
        switch self {
        case .watches: "watch.analog"
        case .perfumes: "drop"
        case .clothing: "tshirt"
        case .shoes: "shoeprints.fill"
        case .accessories: "eyeglasses"
        case .electronics: "headphones"
        case .books: "book"
        case .other: "shippingbox"
        }
    }
}

/// An amount of money in minor units (cents) — never floating point.
public struct MoneyAmount: Hashable, Sendable, Codable {
    public var minorUnits: Int64
    public var currencyCode: String

    public init(minorUnits: Int64, currencyCode: String) {
        self.minorUnits = minorUnits
        self.currencyCode = currencyCode.uppercased()
    }

    /// Number of fraction digits for the currency (ISO 4217, common cases).
    public static func fractionDigits(for currencyCode: String) -> Int {
        switch currencyCode.uppercased() {
        case "JPY", "KRW", "CLP", "ISK", "VND", "HUF", "TWD": 0
        case "BHD", "KWD", "OMR", "JOD", "TND": 3
        default: 2
        }
    }

    /// Creates an amount from a decimal major-unit value (e.g. 1299.99 EUR), rounding half-up.
    public init(major: Double, currencyCode: String) {
        let digits = Self.fractionDigits(for: currencyCode)
        var factor = 1.0
        for _ in 0..<digits { factor *= 10 }
        self.init(minorUnits: Int64((major * factor).rounded()), currencyCode: currencyCode)
    }

    public var majorValue: Double {
        var factor = 1.0
        for _ in 0..<Self.fractionDigits(for: currencyCode) { factor *= 10 }
        return Double(minorUnits) / factor
    }
}

public struct CollectorItemSnapshot: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var name: String
    public var brand: String?
    public var categoryName: String
    public var purchasePrice: MoneyAmount?
    public var purchaseDate: Date?
    public var rating: Int?
    public var isWishlist: Bool
    public var isFavorite: Bool
    public var tags: [String]
    public var notes: String?

    public init(id: UUID = UUID(), name: String, brand: String? = nil, categoryName: String, purchasePrice: MoneyAmount? = nil,
                purchaseDate: Date? = nil, rating: Int? = nil, isWishlist: Bool = false, isFavorite: Bool = false,
                tags: [String] = [], notes: String? = nil) {
        self.id = id
        self.name = name
        self.brand = brand
        self.categoryName = categoryName
        self.purchasePrice = purchasePrice
        self.purchaseDate = purchaseDate
        self.rating = rating
        self.isWishlist = isWishlist
        self.isFavorite = isFavorite
        self.tags = tags
        self.notes = notes
    }
}

public struct CollectorStatistics: Equatable, Sendable, Codable {
    public var ownedCount: Int
    public var wishlistCount: Int
    public var favoritesCount: Int
    public var countByCategory: [String: Int]
    /// Sum of *recorded purchase prices* per currency (owned items only). Never converted,
    /// never presented as a market value.
    public var recordedPurchaseTotals: [MoneyAmount]
    /// Owned items without a recorded price (so totals are clearly incomplete).
    public var itemsWithoutPrice: Int

    public static func compute(_ items: [CollectorItemSnapshot]) -> CollectorStatistics {
        let owned = items.filter { !$0.isWishlist }
        var byCategory: [String: Int] = [:]
        for item in owned { byCategory[item.categoryName, default: 0] += 1 }
        var totals: [String: Int64] = [:]
        for item in owned {
            if let price = item.purchasePrice { totals[price.currencyCode, default: 0] += price.minorUnits }
        }
        return CollectorStatistics(
            ownedCount: owned.count,
            wishlistCount: items.count - owned.count,
            favoritesCount: items.filter(\.isFavorite).count,
            countByCategory: byCategory,
            recordedPurchaseTotals: totals.map { MoneyAmount(minorUnits: $0.value, currencyCode: $0.key) }
                .sorted { $0.currencyCode < $1.currencyCode },
            itemsWithoutPrice: owned.filter { $0.purchasePrice == nil }.count
        )
    }
}

public struct CollectorFilter: Hashable, Sendable {
    public enum Ownership: String, Sendable, CaseIterable { case all, owned, wishlist }
    public enum Sort: String, Sendable, CaseIterable { case recent, name, brand, rating, price }

    public var searchText = ""
    public var category: String?
    public var ownership: Ownership = .owned
    public var favoritesOnly = false
    public var sort: Sort = .recent

    public init(searchText: String = "", category: String? = nil, ownership: Ownership = .owned,
                favoritesOnly: Bool = false, sort: Sort = .recent) {
        self.searchText = searchText
        self.category = category
        self.ownership = ownership
        self.favoritesOnly = favoritesOnly
        self.sort = sort
    }

    public func apply(_ items: [CollectorItemSnapshot]) -> [CollectorItemSnapshot] {
        items.filter { item in
            switch ownership {
            case .owned where item.isWishlist: return false
            case .wishlist where !item.isWishlist: return false
            default: break
            }
            if let category, TextSearch.normalize(category) != TextSearch.normalize(item.categoryName) { return false }
            if favoritesOnly && !item.isFavorite { return false }
            return TextSearch.matches(searchText, fields: [item.name, item.brand, item.categoryName, item.notes] + item.tags)
        }
        .sorted { a, b in
            switch sort {
            case .recent: return (a.purchaseDate ?? .distantPast) > (b.purchaseDate ?? .distantPast)
            case .name: return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .brand: return (a.brand ?? "").localizedCaseInsensitiveCompare(b.brand ?? "") == .orderedAscending
            case .rating: return (a.rating ?? -1) > (b.rating ?? -1)
            case .price: return (a.purchasePrice?.majorValue ?? -1) > (b.purchasePrice?.majorValue ?? -1)
            }
        }
    }
}
