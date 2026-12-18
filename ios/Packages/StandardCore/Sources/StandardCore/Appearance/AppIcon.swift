import Foundation

/// The app icons to choose from in Settings → Look. Every one but Classic is an alternate icon set
/// `AppIcon-<Title>` in the app's asset catalog, with light, dark and tinted images, and each has a
/// preview image `IconPreview-<Title>` for the picker (design/app-icon/alternates.mjs renders them).
public enum AppIconChoice: String, CaseIterable, Identifiable, Sendable {
    case classic, midnight, paper, sage, ocean, ember, lilac, gold

    public var id: String { rawValue }

    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// The name `setAlternateIconName` takes; nil for the main icon.
    public var iconName: String? { self == .classic ? nil : "AppIcon-\(title)" }

    public var previewName: String { "IconPreview-\(title)" }

    /// The choice iOS reports as the current icon (`alternateIconName`). A name this version does
    /// not offer counts as Classic.
    public init(iconName: String?) {
        self = Self.allCases.first { $0.iconName == iconName } ?? .classic
    }
}
