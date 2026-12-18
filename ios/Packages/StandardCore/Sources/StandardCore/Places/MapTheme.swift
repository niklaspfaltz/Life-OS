import Foundation

/// A look for the map: one of Apple's map styles plus an optional colour treatment.
/// All designs are STANDARD's own; none copies a game or another product.
public struct MapTheme: Hashable, Sendable, Identifiable {
    public enum Base: String, Sendable { case standard, muted, imagery, hybrid }

    public let id: String
    public let title: String
    public let detail: String
    public let base: Base
    public let dark: Bool
    public let realisticElevation: Bool
    // Colour treatment, applied on top of the rendered map.
    public let hueRotation: Double      // degrees
    public let saturation: Double       // 1 = unchanged
    public let contrast: Double         // 1 = unchanged
    public let brightness: Double       // 0 = unchanged
    public let grayscale: Double        // 0...1
    public let inverted: Bool
    /// Multiplied over the map ("#RRGGBB"), nil for none.
    public let tintHex: String?

    init(_ id: String, _ title: String, _ detail: String, base: Base, dark: Bool = false, realisticElevation: Bool = false,
         hue: Double = 0, saturation: Double = 1, contrast: Double = 1, brightness: Double = 0, grayscale: Double = 0,
         inverted: Bool = false, tint: String? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
        self.base = base
        self.dark = dark
        self.realisticElevation = realisticElevation
        self.hueRotation = hue
        self.saturation = saturation
        self.contrast = contrast
        self.brightness = brightness
        self.grayscale = grayscale
        self.inverted = inverted
        self.tintHex = tint
    }

    public var hasColorTreatment: Bool {
        hueRotation != 0 || saturation != 1 || contrast != 1 || brightness != 0 || grayscale != 0 || inverted || tintHex != nil
    }

    public static let all: [MapTheme] = [
        MapTheme("standard", "Standard", "Apple Maps as you know it.", base: .standard),
        MapTheme("calm", "Calm", "Muted colours, fewer distractions.", base: .muted),
        MapTheme("night", "Night", "Dark map for the evening.", base: .standard, dark: true),
        MapTheme("satellite", "Satellite", "Aerial imagery.", base: .imagery),
        MapTheme("relief", "3D relief", "Hybrid imagery with realistic terrain and buildings.", base: .hybrid, realisticElevation: true),
        MapTheme("arcade", "Arcade neon", "Night city in electric pink and cyan.", base: .standard, dark: true,
                 hue: 300, saturation: 2.4, contrast: 1.25, brightness: 0.03),
        MapTheme("sunset", "Sunset drive", "Warm orange and violet, like a summer evening.", base: .standard, dark: true,
                 hue: 200, saturation: 1.8, contrast: 1.15, tint: "#FFB27A"),
        MapTheme("noir", "Noir", "Black and white with deep contrast.", base: .muted, contrast: 1.35, grayscale: 1),
        MapTheme("blueprint", "Blueprint", "White lines on engineering blue.", base: .muted, contrast: 1.2, grayscale: 1,
                 inverted: true, tint: "#4F8DFF"),
        MapTheme("parchment", "Parchment", "An old explorer's paper map.", base: .muted, saturation: 0.35, contrast: 0.95,
                 brightness: 0.02, tint: "#E8D3A8"),
        MapTheme("thermal", "Thermal", "Heat-camera colours.", base: .standard, hue: 160, saturation: 2.2, contrast: 1.3,
                 inverted: true),
        MapTheme("forest", "Forest", "Deep greens, for the outdoors.", base: .muted, hue: 70, saturation: 1.4, tint: "#B9E3A0"),
        MapTheme("streetlight", "Streetlight", "A dark city under amber street lights.", base: .standard, dark: true,
                 contrast: 1.1, brightness: 0.05, grayscale: 1, tint: "#FFB54F"),
        MapTheme("hologram", "Hologram", "Glowing cyan lines, like a heads-up display.", base: .standard, dark: true,
                 contrast: 1.15, brightness: 0.04, grayscale: 1, tint: "#62E4FF"),
        MapTheme("forge", "Forge", "Black steel, red-hot highways and gold lettering.", base: .standard, dark: true,
                 hue: 330, saturation: 2.0, contrast: 1.4, tint: "#FFC05A"),
        MapTheme("radar", "Radar", "Green on black, like a radar screen.", base: .standard, dark: true,
                 contrast: 1.2, brightness: 0.05, grayscale: 1, tint: "#5CFF8F"),
        MapTheme("openWorld", "Open world", "A painted aerial view, like the map of a game world.", base: .imagery,
                 saturation: 1.35, contrast: 1.15, tint: "#FFF0D2"),
        MapTheme("adventure", "Adventure", "Bold, bright colours for exploring.", base: .standard,
                 saturation: 1.7, contrast: 1.25, brightness: -0.02),
        MapTheme("ice", "Ice", "Frosted blue on white.", base: .muted, contrast: 1.1, brightness: 0.02, grayscale: 1, tint: "#CDEBFF"),
    ]

    public static func theme(id: String) -> MapTheme { all.first { $0.id == id } ?? all[0] }
}

/// A saved picture of an area for when there is no network: the map image and where it is.
public struct OfflineMapArea: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var latitude: Double
    public var longitude: Double
    /// Height and width of the area in metres.
    public var spanMeters: Double
    public var themeID: String
    public var createdAt: Date
    /// Image file names, from overview to detail.
    public var files: [String]

    public init(id: UUID = UUID(), name: String, latitude: Double, longitude: Double, spanMeters: Double, themeID: String,
                createdAt: Date = Date(), files: [String]) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.spanMeters = spanMeters
        self.themeID = themeID
        self.createdAt = createdAt
        self.files = files
    }

    /// The areas saved per level: the whole span, then the centre at half and a quarter.
    public static func levelSpans(_ span: Double) -> [Double] { [span, span / 2, span / 4] }

    public struct Size: Hashable, Sendable {
        public let title: String
        public let meters: Double
    }

    public static let sizes: [Size] = [Size(title: "Neighbourhood (2 km)", meters: 2_000), Size(title: "Town (6 km)", meters: 6_000),
                                       Size(title: "City (15 km)", meters: 15_000), Size(title: "Region (40 km)", meters: 40_000)]
}
