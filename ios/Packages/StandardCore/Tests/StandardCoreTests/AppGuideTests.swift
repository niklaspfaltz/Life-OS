import Testing
@testable import StandardCore

@Suite struct AppGuideTests {
    @Test func everyModuleIsExplained() {
        let missing = Set(AppModule.allCases).subtracting(AppGuide.coveredModules)
        #expect(missing.isEmpty, "Not in the guide: \(missing.map(\.title).sorted())")
    }

    @Test func chaptersAreDistinctAndComplete() {
        #expect(Set(AppGuide.chapters.map(\.id)).count == AppGuide.chapters.count)
        for chapter in AppGuide.chapters {
            #expect(!chapter.features.isEmpty, "\(chapter.id) explains nothing")
            #expect(!chapter.summary.isEmpty && !chapter.settingsPath.isEmpty)
        }
        // The choices the user can make along the way: the look and the journal design among them.
        let choices = Set(AppGuide.chapters.compactMap(\.choice))
        #expect(choices.isSuperset(of: [.look, .journal, .dayPlanner, .connections, .claude]))
    }

    @Test func whatsNewIsOfferedOnceToExistingUsers() {
        #expect(AppGuide.offersWhatsNew(seenVersion: 0, onboardingCompleted: true))
        #expect(!AppGuide.offersWhatsNew(seenVersion: AppGuide.version, onboardingCompleted: true))
        #expect(!AppGuide.offersWhatsNew(seenVersion: 0, onboardingCompleted: false), "New users get the guide itself")
    }
}
