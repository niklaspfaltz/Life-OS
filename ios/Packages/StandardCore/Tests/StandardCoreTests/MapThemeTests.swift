import Testing
@testable import StandardCore

@Suite struct MapThemeTests {
    @Test func themesAreUniqueAndResolvable() {
        #expect(Set(MapTheme.all.map(\.id)).count == MapTheme.all.count)
        #expect(Set(MapTheme.all.map(\.title)).count == MapTheme.all.count)
        #expect(MapTheme.theme(id: "arcade").dark)
        #expect(MapTheme.theme(id: "unknown").id == "standard")
        #expect(!MapTheme.theme(id: "standard").hasColorTreatment)
        #expect(MapTheme.theme(id: "noir").hasColorTreatment)
    }

    @Test func nightThemesAreDarkAndEveryTreatmentStaysInRange() {
        for id in ["streetlight", "hologram", "forge", "radar"] {
            let theme = MapTheme.theme(id: id)
            #expect(theme.id == id)
            #expect(theme.dark)
            #expect(theme.hasColorTreatment)
        }
        #expect(MapTheme.theme(id: "openWorld").base == .imagery)
        #expect(!MapTheme.theme(id: "ice").dark)
        for theme in MapTheme.all {
            #expect((0...1).contains(theme.grayscale))
            #expect(theme.saturation > 0 && theme.contrast > 0)
            #expect(abs(theme.brightness) <= 0.1)
            if let tint = theme.tintHex { #expect(tint.count == 7 && tint.hasPrefix("#")) }
        }
    }

    @Test func offlineLevels() {
        #expect(OfflineMapArea.levelSpans(8_000) == [8_000, 4_000, 2_000])
    }
}
