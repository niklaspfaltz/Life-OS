import Foundation
import Testing
@testable import StandardCore

/// The icons offered in Settings → Look and the app's asset catalog stay in step: iOS refuses an
/// alternate icon name it has no icon set for, and an icon set nobody can pick is dead weight.
struct AppIconTests {
    /// ios/App/Resources/Assets.xcassets, found from this file (the whole repository is checked out).
    private let catalog = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("App/Resources/Assets.xcassets")

    private struct Contents: Decodable {
        struct Image: Decodable { var filename: String? }
        var images: [Image]
    }

    private func files(in set: String) throws -> [String] {
        let url = catalog.appendingPathComponent(set).appendingPathComponent("Contents.json")
        let contents = try JSONDecoder().decode(Contents.self, from: Data(contentsOf: url))
        return contents.images.compactMap(\.filename)
    }

    @Test func everyChoiceHasItsIconAndPreview() throws {
        for choice in AppIconChoice.allCases {
            let preview = try files(in: "\(choice.previewName).imageset")
            #expect(preview.count == 1, "\(choice.title) has no preview")
            for file in preview {
                #expect(FileManager.default.fileExists(atPath: catalog.appendingPathComponent("\(choice.previewName).imageset/\(file)").path))
            }
            guard let name = choice.iconName else { continue }
            let icons = try files(in: "\(name).appiconset")
            #expect(icons.count == 3, "\(name) needs light, dark and tinted images")
            for file in icons {
                #expect(FileManager.default.fileExists(atPath: catalog.appendingPathComponent("\(name).appiconset/\(file)").path), "\(name)/\(file) is missing")
            }
        }
    }

    @Test func everyAlternateIconInTheCatalogIsOffered() throws {
        let sets = try FileManager.default.contentsOfDirectory(atPath: catalog.path)
            .filter { $0.hasSuffix(".appiconset") && $0 != "AppIcon.appiconset" }
            .map { String($0.dropLast(".appiconset".count)) }
        #expect(Set(sets) == Set(AppIconChoice.allCases.compactMap(\.iconName)))
    }

    @Test func theCurrentIconIsReadBack() {
        #expect(AppIconChoice(iconName: nil) == .classic)
        #expect(AppIconChoice(iconName: "AppIcon-Ocean") == .ocean)
        #expect(AppIconChoice(iconName: "AppIcon-Removed") == .classic)
        #expect(AppIconChoice.allCases.map(\.title).contains("Midnight"))
    }
}
