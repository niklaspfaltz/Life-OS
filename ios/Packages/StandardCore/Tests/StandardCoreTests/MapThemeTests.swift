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

    @Test func offlineLevels() {
        #expect(OfflineMapArea.levelSpans(8_000) == [8_000, 4_000, 2_000])
    }
}
