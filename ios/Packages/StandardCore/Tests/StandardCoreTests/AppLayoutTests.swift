import Foundation
import Testing
@testable import StandardCore

@Suite struct AccentPresetTests {
    private func luminance(_ hex: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let c = Double((hex >> shift) & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Background, surface and elevated surface of `StandardColor` (Tokens.swift) in each mode.
    let lightBackgrounds: [UInt32] = [0xFAF8F4, 0xF2EDE3, 0xFFFFFF]
    let darkBackgrounds: [UInt32] = [0x121211, 0x1C1B19, 0x242320]

    @Test func everyAccentIsReadableInBothModes() {
        for preset in AccentPreset.allCases {
            for background in lightBackgrounds {
                #expect(contrast(preset.lightHex, background) >= 5, "\(preset) on \(AccentPreset.hexString(background))")
            }
            for background in darkBackgrounds {
                #expect(contrast(preset.darkHex, background) >= 5, "\(preset) on \(AccentPreset.hexString(background))")
            }
        }
    }

    @Test func widgetsFallBackToTheDefaultAccent() throws {
        // Snapshots written before the accent existed, or with a preset this build does not know.
        let old = try JSONDecoder().decode(WidgetSnapshot.self, from: try JSONEncoder().encode(WidgetSnapshot.empty))
        #expect(old.accent == nil)
        #expect(old.accentPreset == .champagne)
        var snapshot = WidgetSnapshot(generatedAt: Date(), accent: "sage")
        #expect(snapshot.accentPreset == .sage)
        snapshot.accent = "neon"
        #expect(snapshot.accentPreset == .champagne)
        let roundTrip = try JSONDecoder().decode(WidgetSnapshot.self, from: try JSONEncoder().encode(WidgetSnapshot(generatedAt: Date(), accent: "plum")))
        #expect(roundTrip.accentPreset == .plum)
    }

    @Test func hexStrings() {
        #expect(AccentPreset.hexString(0x6E5B37) == "#6E5B37")
        #expect(AccentPreset.hexString(0x0000FF) == "#0000FF")
        #expect(AccentPreset.champagne == AppLayout.default.accent)
    }
}

@Suite struct AppLayoutPatchTests {
    @Test func parsesOnlyThePartsThatAreSet() throws {
        let patch = try AppLayoutPatch(arguments: ["accent": "sage", "tabs": ["planner", "habits", "health"]])
        #expect(patch == AppLayoutPatch(accent: .sage, tabs: [.planner, .habits, .health]))
        #expect(patch.fields == [.accent, .tabs])
        #expect(patch.summary == "Change accent colour and tab bar")
        #expect(try AppLayoutPatch(arguments: ["mode": "dark", "density": "compact", "homeSections": ["agenda"]]).summary
                == "Change appearance, spacing and Home cards")
    }

    @Test func refusesWhatThePresetsDoNotOffer() {
        func fails(_ arguments: [String: JSONValue], _ fragment: String) {
            do {
                _ = try AppLayoutPatch(arguments: arguments)
                Issue.record("expected an error for \(arguments)")
            } catch let error as ToolWriteError {
                #expect(error.message.contains(fragment), "\(error.message)")
            } catch {
                Issue.record("unexpected \(error)")
            }
        }
        fails([:], "at least one")
        fails(["accent": "neon"], "accent must be one of")
        fails(["mode": 1], "mode must be one of")
        fails(["homeSections": []], "at least one card")
        fails(["homeSections": ["agenda", "agenda"]], "more than once")
        fails(["homeSections": ["agenda", "stocks"]], "only contain")
        fails(["tabs": ["planner", "tasks"]], "exactly 3")
        fails(["tabs": ["planner", "tasks", "tasks"]], "more than once")
        fails(["tabs": ["planner", "tasks", "settings"]], "Home and Settings")
        fails(["tabs": "planner"], "must be a list")
    }

    @Test func homeSectionsShowTheListedCardsInOrderAndHideTheRest() throws {
        let layout = AppLayout.default
        let changed = try AppLayoutPatch(homeSections: [.agenda, .todayOverview, .sleep]).applied(to: layout)
        #expect(changed.home.visibleSections == [.agenda, .todayOverview, .sleep])
        #expect(changed.home.order.count == DashboardSection.allCases.count)
        #expect(!changed.home.isVisible(.quickActions))
        #expect(changed.tabs == layout.tabs)
        #expect(changed.accent == layout.accent)

        // Listing the cards Home already shows changes nothing, even when hidden cards sit in between.
        var interleaved = DashboardLayout.default
        interleaved.setVisible(.quickActions, false)
        var current = layout
        current.home = interleaved
        let same = try AppLayoutPatch(homeSections: interleaved.visibleSections).applied(to: current)
        #expect(same == current)
    }

    @Test func tabsReplaceTheThreeSlots() throws {
        let changed = try AppLayoutPatch(mode: .dark, tabs: [.habits, .planner, .modules]).applied(to: .default)
        #expect(changed.tabs.primary == [.habits, .planner, .modules])
        #expect(changed.mode == .dark)
        #expect(changed.tabs.moreModules.contains(.tasks))
    }

    @Test func describesEachChangedPart() throws {
        let before = AppLayout.default
        let after = try AppLayoutPatch(mode: .dark, accent: .ocean, density: .compact,
                                       homeSections: [.agenda, .todayOverview, .tasks, .habits, .sleep],
                                       tabs: [.planner, .habits, .journal]).applied(to: before)
        let lines = AppLayoutChanges.describe(from: before, to: after)
        #expect(lines.contains("Appearance: System → Dark"))
        #expect(lines.contains("Accent colour: Champagne → Ocean"))
        #expect(lines.contains("Spacing: Comfortable → Compact"))
        #expect(lines.contains("Home hides Weather, Quick Actions, Ideas for today, Waiting for your reply, My modules, Daily Progress, Focus, Goals and Journal"))
        #expect(lines.contains("Home order: Agenda, Today, Tasks, Habits, Sleep"))
        #expect(lines.contains("Tab bar: Planner, Tasks, Journal → Planner, Habits, Journal"))
        #expect(AppLayoutChanges.describe(from: before, to: before).isEmpty)

        // Only hiding cards: no order line.
        let hidden = try AppLayoutPatch(homeSections: before.home.visibleSections.filter { $0 != .sleep }).applied(to: before)
        #expect(AppLayoutChanges.describe(from: before, to: hidden) == ["Home hides Sleep"])
        // Adding a card says where it goes.
        let added = try AppLayoutPatch(homeSections: [.sleep, .agenda]).applied(to: hidden)
        #expect(AppLayoutChanges.describe(from: hidden, to: added).contains("Home shows Sleep"))
        #expect(AppLayoutChanges.describe(from: hidden, to: added).contains("Home order: Sleep, Agenda"))
    }

    @Test func listsReadNaturally() {
        #expect(AppLayoutChanges.list([]) == "")
        #expect(AppLayoutChanges.list(["a"]) == "a")
        #expect(AppLayoutChanges.list(["a", "b"]) == "a and b")
        #expect(AppLayoutChanges.list(["a", "b", "c"]) == "a, b and c")
    }
}

@Suite struct AppLayoutHistoryTests {
    let start = date(2026, 6, 10, 9)

    @Test func recordsOnlyRealChangesAndKeepsTheNewest() throws {
        var history = AppLayoutHistory()
        #expect(history.record(before: .default, after: .default, summary: "Nothing", requestedBy: "Claude", date: start) == nil)
        #expect(history.isEmpty)
        var layout = AppLayout.default
        for index in 0..<(AppLayoutHistory.limit + 5) {
            let after = try AppLayoutPatch(accent: index.isMultiple(of: 2) ? .sage : .plum).applied(to: layout)
            history.record(before: layout, after: after, summary: "Change \(index)", requestedBy: "Claude", date: start)
            layout = after
        }
        #expect(history.revisions.count == AppLayoutHistory.limit)
        #expect(history.revisions.last?.summary == "Change 24")
        #expect(history.revisions.first?.summary == "Change 5")
    }

    @Test func undoRestoresOnlyWhatWasNotChangedAgain() throws {
        var history = AppLayoutHistory()
        let before = AppLayout.default
        let after = try AppLayoutPatch(accent: .sage, tabs: [.planner, .habits, .health]).applied(to: before)
        let recorded = history.record(before: before, after: after, summary: "Change accent colour and tab bar",
                                      requestedBy: "Claude", date: start)
        let revision = try #require(recorded)
        #expect(revision.changedFields == [.accent, .tabs])

        // The user picked another accent afterwards: undo keeps it and restores the tab bar.
        var current = after
        current.accent = .plum
        #expect(history.restorableFields(of: revision.id, current: current) == [.tabs])
        let (restored, fields) = try history.undo(revision.id, current: current, at: start.addingTimeInterval(60))
        #expect(fields == [.tabs])
        #expect(restored.tabs == before.tabs)
        #expect(restored.accent == .plum)
        #expect(history.revision(revision.id)?.undoneAt == start.addingTimeInterval(60))
        #expect(!history.canUndo(revision.id, current: restored))
        #expect(throws: ToolWriteError.self) { try history.undo(revision.id, current: restored, at: start) }
    }

    @Test func laterChangesCanBeUndoneInAnyOrder() throws {
        var history = AppLayoutHistory()
        let first = try AppLayoutPatch(accent: .sage).applied(to: .default)
        let firstRecord = history.record(before: .default, after: first, summary: "1", requestedBy: "Claude", date: start)
        let r1 = try #require(firstRecord)
        let second = try AppLayoutPatch(accent: .ocean).applied(to: first)
        let secondRecord = history.record(before: first, after: second, summary: "2", requestedBy: "Claude", date: start)
        let r2 = try #require(secondRecord)

        #expect(!history.canUndo(r1.id, current: second), "the accent was changed again by the second change")
        let (afterUndo, _) = try history.undo(r2.id, current: second, at: start)
        #expect(afterUndo.accent == .sage)
        let (original, _) = try history.undo(r1.id, current: afterUndo, at: start)
        #expect(original == .default)

        var nothingLeft = AppLayoutHistory()
        let thirdRecord = nothingLeft.record(before: .default, after: first, summary: "3", requestedBy: "Claude", date: start)
        let r3 = try #require(thirdRecord)
        #expect(throws: ToolWriteError.self) { try nothingLeft.undo(r3.id, current: .default, at: start) }
        #expect(throws: ToolWriteError.self) { try nothingLeft.undo(UUID(), current: first, at: start) }
    }

    @Test func decodingSkipsChangesItCannotRead() throws {
        var history = AppLayoutHistory()
        let after = try AppLayoutPatch(density: .compact).applied(to: .default)
        history.record(before: .default, after: after, summary: "Change spacing", requestedBy: "Claude", date: start)
        let data = try JSONEncoder().encode(history)
        #expect(try JSONDecoder().decode(AppLayoutHistory.self, from: data) == history)

        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var revisions = try #require(json["revisions"] as? [[String: Any]])
        var future = revisions[0]
        var futureAfter = try #require(future["after"] as? [String: Any])
        futureAfter["accent"] = "neon"
        future["after"] = futureAfter
        revisions.insert(future, at: 0)
        json["revisions"] = revisions
        let mixed = try JSONSerialization.data(withJSONObject: json)
        #expect(try JSONDecoder().decode(AppLayoutHistory.self, from: mixed) == history)
        #expect(try JSONDecoder().decode(AppLayoutHistory.self, from: Data("{}".utf8)).isEmpty)
    }
}

@Suite struct AppLayoutClaudeTests {
    @Test func catalogOffersExactlyThePresets() throws {
        let catalog = try ToolCatalog.bundled()
        let schema = try #require(catalog.tool(named: "update_app_layout")?.inputSchema["properties"])
        func values(_ key: String) -> [String]? { schema[key]?["enum"]?.arrayValue?.compactMap(\.stringValue) }
        func itemValues(_ key: String) -> [String]? { schema[key]?["items"]?["enum"]?.arrayValue?.compactMap(\.stringValue) }
        #expect(values("mode") == AppearancePreference.allCases.map(\.rawValue))
        #expect(values("accent") == AccentPreset.allCases.map(\.rawValue))
        #expect(values("density") == LayoutDensity.allCases.map(\.rawValue))
        #expect(itemValues("homeSections") == DashboardSection.allCases.map(\.rawValue))
        #expect(itemValues("tabs") == TabBarModules.all.map(\.rawValue))
        #expect(schema["tabs"]?["minItems"]?.intValue == TabConfiguration.slotCount)
        #expect(schema["tabs"]?["maxItems"]?.intValue == TabConfiguration.slotCount)
        #expect(catalog.tool(named: "get_app_layout")?.access == .read)
        #expect(catalog.module(for: try #require(catalog.tool(named: "update_app_layout")), arguments: [:]) == .appearance)
    }

    @Test func layoutChangesAlwaysWaitForTheUser() throws {
        let authorizer = ToolAuthorizer(catalog: try ToolCatalog.bundled())
        var permissions = ClaudePermissions.default
        permissions.externalAccessEnabled = true
        #expect(permissions.level(for: .appearance) == .readWrite)
        #expect(authorizer.authorize(toolName: "update_app_layout", arguments: ["accent": "sage"], permissions: permissions)
                == .requireConfirmation(reason: "Changes to the look and layout are applied only after you review them."))
        #expect(authorizer.authorize(toolName: "get_app_layout", arguments: [:], permissions: permissions) == .execute)
        #expect(!authorizer.authorize(toolName: "update_app_layout", arguments: ["accent": "neon"], permissions: permissions).isAllowed)
        #expect(!authorizer.authorize(toolName: "update_app_layout", arguments: ["tabs": ["planner"]], permissions: permissions).isAllowed)
        #expect(!authorizer.authorize(toolName: "update_app_layout", arguments: ["colour": "#FF0000"], permissions: permissions).isAllowed)

        permissions.setLevel(.readOnly, for: .appearance)
        #expect(!authorizer.authorize(toolName: "update_app_layout", arguments: ["accent": "sage"], permissions: permissions).isAllowed)
        #expect(authorizer.authorize(toolName: "get_app_layout", arguments: [:], permissions: permissions) == .execute)

        // Settings stored before this module existed leave it off until the user turns it on.
        let stored = try JSONDecoder().decode(ClaudePermissions.self, from: Data(#"{"modules":{"tasks":"readWrite"}}"#.utf8))
        #expect(stored.level(for: .appearance) == .off)
    }

    @Test func parsesTheWrite() throws {
        let write = try ToolWriteParser.parse(toolName: "update_app_layout", arguments: ["density": "compact"], calendar: testCalendar)
        #expect(write == .updateAppLayout(AppLayoutPatch(density: .compact)))
        #expect(write.summary(calendar: testCalendar) == "Change spacing")
        #expect(write.targetID == nil)
        #expect(throws: ToolWriteError.self) {
            try ToolWriteParser.parse(toolName: "update_app_layout", arguments: [:], calendar: testCalendar)
        }
    }

    @Test func mirrorRecordCarriesTheLayoutOptionsAndRecentChanges() throws {
        let builder = BridgePayloadBuilder(calendar: testCalendar)
        var history = AppLayoutHistory()
        let after = try AppLayoutPatch(accent: .plum, homeSections: [.agenda, .tasks]).applied(to: .default)
        history.record(before: .default, after: after, summary: "Change accent colour and Home cards", requestedBy: "Claude",
                       date: date(2026, 6, 10, 9))
        let record = builder.appLayout(after, history: history, updatedAt: date(2026, 6, 10, 9))
        #expect(record.module == .appearance)
        #expect(record.kind == .appLayout)
        #expect(record.id == "current")
        #expect(record.payload["accent"] == "plum")
        #expect(record.payload["homeSections"] == ["agenda", "tasks"])
        #expect(record.payload["hiddenHomeSections"]?.arrayValue?.count == DashboardSection.allCases.count - 2)
        #expect(record.payload["tabs"] == ["planner", "tasks", "journal"])
        let change = try #require(record.payload["recentChanges"]?.arrayValue?.first)
        #expect(change["date"] == "2026-06-10T09:00:00+02:00")
        #expect(change["undone"] == false)
        #expect(change["changes"]?.arrayValue?.contains("Accent colour: Champagne → Plum") == true)
        let accents = try #require(record.payload["options"]?["accents"]?.arrayValue)
        #expect(accents.count == AccentPreset.allCases.count)
        #expect(accents[0]["light"] == "#6E5B37")
        #expect(record.payload["options"]?["tabModules"]?.arrayValue?.count == TabBarModules.all.count)

        let reader = BridgeReader(calendar: testCalendar, now: date(2026, 6, 10, 12), records: [record])
        #expect(try reader.run("get_app_layout", arguments: [:]) == record.payload)
        let empty = BridgeReader(calendar: testCalendar, now: date(2026, 6, 10, 12), records: [])
        #expect(throws: BridgeReader.ReadError.self) { try empty.run("get_app_layout", arguments: [:]) }
    }
}
