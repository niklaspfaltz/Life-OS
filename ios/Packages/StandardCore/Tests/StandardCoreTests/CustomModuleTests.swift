import Foundation
import Testing
@testable import StandardCore

private let water = CustomModuleDefinition.make(
    name: "Water", symbol: "drop.fill",
    fields: [CustomField(id: "amount_ml", name: "Amount", type: .number, unit: "ml", isRequired: true, minimum: 0)],
    dailyGoal: 2000)

private let mood = CustomModuleDefinition.make(
    name: "Mood", symbol: "face.smiling",
    fields: [CustomField(id: "mood", name: "Mood", type: .rating),
             CustomField(id: "energy", name: "Energy", type: .choice, choices: ["low", "ok", "high"]),
             CustomField(id: "slept_well", name: "Slept well", type: .toggle)])

@Suite struct CustomModuleDefinitionTests {
    @Test func defaultsChartTheFirstMeasurableField() throws {
        try water.validate()
        #expect(water.primaryFieldID == "amount_ml")
        #expect(water.aggregation == .sum)
        try mood.validate()
        #expect(mood.primaryFieldID == "mood")
        #expect(mood.aggregation == .average)
        let log = CustomModuleDefinition.make(name: "Log", symbol: nil, fields: [CustomField(id: "what", name: "What", type: .text)])
        #expect(log.primaryFieldID == nil)
        #expect(log.effectiveAggregation == .count)
        #expect(log.symbol == CustomModuleSymbols.fallback)
    }

    @Test func rejectsInvalidDefinitions() {
        func fails(_ definition: CustomModuleDefinition, _ fragment: String) {
            #expect(throws: ToolWriteError.self) { try definition.validate() }
            do { try definition.validate() } catch let error as ToolWriteError {
                #expect(error.message.contains(fragment), "\(error.message)")
            } catch {}
        }
        var d = water
        d.name = "  "
        fails(d, "module name")
        d = water
        d.symbol = "not.a.symbol"
        fails(d, "Unknown symbol")
        d = water
        d.fields = []
        fails(d, "1 to 12 fields")
        d = water
        d.fields.append(CustomField(id: "amount_ml", name: "Again", type: .number))
        fails(d, "used twice")
        d = water
        d.fields.append(CustomField(id: "Bad-ID", name: "Bad", type: .number))
        fails(d, "must start with a letter")
        d = water
        d.fields.append(CustomField(id: "pick", name: "Pick", type: .choice, choices: ["one"]))
        fails(d, "2 to 20 options")
        d = water
        d.fields.append(CustomField(id: "pick", name: "Pick", type: .choice, choices: ["One", "one"]))
        fails(d, "twice")
        d = water
        d.fields[0].minimum = 10
        d.fields[0].maximum = 1
        fails(d, "above its maximum")
        d = mood
        d.primaryFieldID = "energy"
        fails(d, "charted field")
        d = water
        d.dailyGoal = 0
        fails(d, "dailyGoal")
    }

    @Test func fieldIDsFromNames() {
        #expect(CustomModuleLimits.fieldID(for: "Glasses of water", taken: []) == "glasses_of_water")
        #expect(CustomModuleLimits.fieldID(for: "Café (min)", taken: []) == "cafe_min")
        #expect(CustomModuleLimits.fieldID(for: "Amount", taken: ["amount"]) == "amount_2")
        #expect(CustomModuleLimits.fieldID(for: "10 km", taken: []) == "field_10_km")
        #expect(CustomModuleLimits.fieldID(for: "😀", taken: []) == "field")
        #expect(CustomModuleLimits.isValidFieldID(CustomModuleLimits.fieldID(for: String(repeating: "a", count: 80), taken: [])))
    }

    @Test func codableRoundTripAndTolerantDecoding() throws {
        let data = try JSONEncoder().encode(mood)
        #expect(try JSONDecoder().decode(CustomModuleDefinition.self, from: data) == mood)
        let minimal = #"{"name":"X","fields":[{"id":"a","name":"A","type":"number"}],"aggregation":"future"}"#
        let decoded = try JSONDecoder().decode(CustomModuleDefinition.self, from: Data(minimal.utf8))
        #expect(decoded.aggregation == .count)
        #expect(decoded.fields[0].choices.isEmpty)
    }
}

@Suite struct CustomModulePatchTests {
    @Test func addsRenamesAndRemovesFieldsKeepingValuesRestorable() throws {
        let patch = CustomModulePatch(
            name: "Hydration", addFields: [CustomField(id: "drink", name: "Drink", type: .choice, choices: ["Water", "Tea"])],
            updateFields: [CustomFieldUpdate(id: "amount_ml", name: "Millilitres", unit: .some("mL"))], showOnHome: false)
        let next = try patch.applied(to: water)
        #expect(next.name == "Hydration")
        #expect(next.fields.map(\.id) == ["amount_ml", "drink"])
        #expect(next.fields[0].name == "Millilitres")
        #expect(next.fields[0].unit == "mL")
        #expect(!next.showOnHome)

        let removed = try CustomModulePatch(removeFieldIDs: ["drink"]).applied(to: next)
        #expect(removed.fields.map(\.id) == ["amount_ml"])
        #expect(removed.removedFields.map(\.id) == ["drink"])

        let restored = try CustomModulePatch(addFields: [CustomField(id: "drink", name: "Drink", type: .choice, choices: ["Water", "Tea"])]).applied(to: removed)
        #expect(restored.removedFields.isEmpty)
        #expect(CustomModuleChanges.describe(from: removed, to: restored).first?.hasPrefix("Restore field") == true)

        #expect(throws: ToolWriteError.self) {
            try CustomModulePatch(addFields: [CustomField(id: "drink", name: "Drink", type: .number)]).applied(to: removed)
        }
    }

    @Test func removingTheChartedFieldFallsBackToCounting() throws {
        let next = try CustomModulePatch(removeFieldIDs: ["mood"]).applied(to: mood)
        #expect(next.primaryFieldID == nil)
        #expect(next.effectiveAggregation == .count)
    }

    @Test func rejectsUnknownFieldsAndEmptyPatches() {
        #expect(throws: ToolWriteError.self) { try CustomModulePatch().applied(to: water) }
        #expect(throws: ToolWriteError.self) { try CustomModulePatch(removeFieldIDs: ["nope"]).applied(to: water) }
        #expect(throws: ToolWriteError.self) { try CustomModulePatch(updateFields: [CustomFieldUpdate(id: "nope", name: "X")]).applied(to: water) }
        #expect(throws: ToolWriteError.self) { try CustomModulePatch(removeFieldIDs: ["amount_ml"]).applied(to: water) } // no fields left
    }

    @Test func describesChangesForApproval() throws {
        let created = CustomModuleChanges.describe(from: nil, to: water)
        #expect(created == ["New module “Water” with Amount (Number, ml)", "Shown on Home", "Daily goal 2000 ml"])
        let next = try CustomModulePatch(chart: .line, showOnHome: false, dailyGoal: .some(nil)).applied(to: water)
        #expect(CustomModuleChanges.describe(from: water, to: next) == ["Chart: line", "Hide from Home", "Remove the daily goal"])
    }

    @Test func historyKeepsTheNewestRevisions() {
        var history: [CustomModuleRevision] = []
        for i in 0..<25 {
            history = CustomModuleRevision.appending(.init(date: Date(timeIntervalSince1970: Double(i)), summary: "\(i)", source: .claude, previous: water), to: history)
        }
        #expect(history.count == CustomModuleLimits.historyLength)
        #expect(history.last?.summary == "24")
    }
}

@Suite struct CustomEntryValidatorTests {
    @Test func normalisesValuesByType() throws {
        let values = try CustomEntryValidator.validate(
            ["mood": 4, "energy": " HIGH ", "slept_well": true], definition: mood, note: "")
        #expect(values == ["mood": 4, "energy": "high", "slept_well": true])
    }

    @Test func rejectsWrongValues() {
        let cases: [([String: JSONValue], String)] = [
            (["mood": 6], "1 to 5"), (["mood": 2.5], "1 to 5"), (["energy": "max"], "one of"),
            (["slept_well": "yes"], "true or false"), (["nope": 1], "Unknown field nope"), ([:], "at least one value"),
        ]
        for (input, fragment) in cases {
            do {
                _ = try CustomEntryValidator.validate(input, definition: mood, note: "")
                Issue.record("accepted \(input)")
            } catch let error as ToolWriteError {
                #expect(error.message.contains(fragment), "\(error.message)")
            } catch {
                Issue.record("\(error)")
            }
        }
        #expect(throws: ToolWriteError.self) { try CustomEntryValidator.validate(["amount_ml": -1], definition: water, note: "") }
        #expect(throws: ToolWriteError.self) { try CustomEntryValidator.validate([:], definition: water, note: "only a note") } // required
    }

    @Test func mergesEditsAndKeepsValuesOfRemovedFields() throws {
        let removed = try CustomModulePatch(removeFieldIDs: ["energy"]).applied(to: mood)
        let existing: [String: JSONValue] = ["mood": 3, "energy": "ok"]
        let merged = try CustomEntryValidator.validate(["mood": .null, "slept_well": false], definition: removed, existing: existing, note: "")
        #expect(merged == ["energy": "ok", "slept_well": false])
    }

    @Test func dayKeys() {
        #expect(CustomEntryValidator.isDayKey("2028-02-29"))
        #expect(!CustomEntryValidator.isDayKey("2026-02-29"))
        #expect(!CustomEntryValidator.isDayKey("2026-13-01"))
        #expect(!CustomEntryValidator.isDayKey("26-01-01"))
    }
}

@Suite struct CustomModuleStatsTests {
    let moduleID = UUID()

    func entry(_ day: Int, _ hour: Int, _ values: [String: JSONValue]) -> CustomEntrySnapshot {
        CustomEntrySnapshot(moduleID: moduleID, date: date(2026, 6, day, hour), values: values)
    }

    @Test func aggregatesPerDay() {
        let entries = [entry(10, 8, ["amount_ml": 250]), entry(10, 12, ["amount_ml": 500.5]), entry(9, 20, ["amount_ml": 300])]
        let daily = CustomModuleStats.daily(entries, definition: water, calendar: testCalendar)
        #expect(daily == [CustomDayValue(day: "2026-06-09", value: 300, entryCount: 1), CustomDayValue(day: "2026-06-10", value: 750.5, entryCount: 2)])
        var latest = water
        latest.aggregation = .latest
        #expect(CustomModuleStats.today(entries, definition: latest, now: date(2026, 6, 10, 18), calendar: testCalendar) == 500.5)
        #expect(CustomModuleStats.todaySummary(entries, definition: water, now: date(2026, 6, 10, 18), calendar: testCalendar)
                == "750.5 ml today · goal 2000 ml")
        #expect(CustomModuleStats.goalProgress(today: 750.5, definition: water) == 750.5 / 2000)
        #expect(CustomModuleStats.todaySummary([], definition: mood, now: date(2026, 6, 10), calendar: testCalendar) == "Nothing recorded today")
    }

    @Test func averagesRatingsAndCountsToggles() {
        let entries = [entry(10, 7, ["mood": 4]), entry(10, 21, ["mood": 3, "slept_well": true]), entry(10, 22, ["energy": "ok"])]
        #expect(CustomModuleStats.today(entries, definition: mood, now: date(2026, 6, 10, 23), calendar: testCalendar) == 3.5)
        var toggles = mood
        toggles.primaryFieldID = "slept_well"
        toggles.aggregation = .sum
        #expect(CustomModuleStats.today(entries, definition: toggles, now: date(2026, 6, 10, 23), calendar: testCalendar) == 1)
        let noValues = [entry(8, 9, ["energy": "high"])]
        #expect(CustomModuleStats.daily(noValues, definition: mood, calendar: testCalendar).first?.value == nil)
    }

    @Test func seriesCoversEveryDay() {
        let entries = [entry(10, 8, ["amount_ml": 250]), entry(8, 8, ["amount_ml": 100])]
        let series = CustomModuleStats.series(entries, definition: water, days: 3, now: date(2026, 6, 10, 9), calendar: testCalendar)
        #expect(series.map(\.value) == [100, nil, 250])
        #expect(series.first?.day == date(2026, 6, 8))
    }

    @Test func formatting() {
        #expect(CustomFormat.number(2) == "2")
        #expect(CustomFormat.number(1.5) == "1.5")
        #expect(CustomFormat.number(0.25) == "0.25")
        #expect(CustomFormat.dayValue(3.5, definition: mood) == "3.5 / 5")
        #expect(CustomFormat.value(4, field: mood.fields[0]) == "★★★★☆")
        #expect(CustomModuleStats.round2(0.1 + 0.2) == 0.3)
    }
}

@Suite struct CustomNumberInputTests {
    @Test func readsNumbersTypedWithEitherSeparator() {
        let cases: [(String, Double?)] = [
            ("1,5", 1.5), ("1.5", 1.5), (" 250 ", 250), ("-3", -3), ("1.250,5", 1250.5), ("1,250.5", 1250.5),
            ("1,250,000", 1_250_000), ("1.250.000", 1_250_000), ("1 250", 1250), ("", nil), ("abc", nil), ("1,2,3", nil),
        ]
        for (text, expected) in cases {
            #expect(CustomFormat.parseNumber(text) == expected, "\(text)")
        }
    }

    @Test func editingTextUsesTheDecimalSeparator() {
        #expect(CustomFormat.editingText(1.5, decimalSeparator: ",") == "1,5")
        #expect(CustomFormat.editingText(2000, decimalSeparator: ",") == "2000")
        #expect(CustomFormat.editingText(0.25, decimalSeparator: ".") == "0.25")
    }
}

@Suite struct CustomModuleToolTests {
    @Test func parsesCreateWithDefaults() throws {
        let write = try ToolWriteParser.parse(toolName: "create_custom_module", arguments: [
            "name": " Water ", "symbol": "drop.fill",
            "fields": [["id": "amount_ml", "name": "Amount", "type": "number", "unit": "ml", "required": true]],
            "dailyGoal": 2000,
        ], calendar: testCalendar)
        guard case .createCustomModule(let definition) = write else { Issue.record("\(write)"); return }
        #expect(definition.name == "Water")
        #expect(definition.primaryFieldID == "amount_ml")
        #expect(definition.showOnHome)
        #expect(definition.dailyGoal == 2000)
        #expect(throws: ToolWriteError.self) {
            try ToolWriteParser.parse(toolName: "create_custom_module", arguments: [
                "name": "X", "fields": [["id": "a", "name": "A", "type": "text"]], "primaryFieldId": "a",
            ], calendar: testCalendar)
        }
    }

    @Test func parsesUpdatesAndEntries() throws {
        let update = try ToolWriteParser.parse(toolName: "update_custom_module", arguments: [
            "id": "m", "removeFieldIds": ["energy"], "dailyGoal": .null,
        ], calendar: testCalendar)
        #expect(update == .updateCustomModule(id: "m", patch: CustomModulePatch(removeFieldIDs: ["energy"], dailyGoal: .some(nil))))
        #expect(throws: ToolWriteError.self) { try ToolWriteParser.parse(toolName: "update_custom_module", arguments: ["id": "m"], calendar: testCalendar) }

        let add = try ToolWriteParser.parse(toolName: "add_custom_entry", arguments: [
            "moduleId": "m", "values": ["amount_ml": 250], "date": "2026-06-10",
        ], calendar: testCalendar)
        #expect(add == .addCustomEntry(CustomEntryDraft(moduleID: "m", date: date(2026, 6, 10, 12), values: ["amount_ml": 250])))
        #expect(throws: ToolWriteError.self) {
            try ToolWriteParser.parse(toolName: "add_custom_entry", arguments: ["moduleId": "m", "values": [:], "date": "tomorrow"], calendar: testCalendar)
        }
        #expect(throws: ToolWriteError.self) { try ToolWriteParser.parse(toolName: "update_custom_entry", arguments: ["id": "e"], calendar: testCalendar) }
    }

    @Test func moduleChangesAlwaysNeedApprovalButEntriesDoNot() throws {
        let authorizer = ToolAuthorizer(catalog: try ToolCatalog.bundled())
        var permissions = ClaudePermissions.default
        permissions.externalAccessEnabled = true
        #expect(permissions.level(for: .custom) == .readWrite)
        let create = authorizer.authorize(toolName: "create_custom_module", arguments: [
            "name": "Water", "fields": [["id": "amount_ml", "name": "Amount", "type": "number"]],
        ], permissions: permissions)
        #expect(create == .requireConfirmation(reason: "Module changes are applied only after you review them."))
        #expect(authorizer.authorize(toolName: "update_custom_module", arguments: ["id": "m", "name": "W"], permissions: permissions)
                == .requireConfirmation(reason: "Module changes are applied only after you review them."))
        #expect(authorizer.authorize(toolName: "add_custom_entry", arguments: ["moduleId": "m", "values": ["a": 1]], permissions: permissions) == .execute)
        #expect(authorizer.authorize(toolName: "request_deletion", arguments: ["entityType": "custom_module", "id": "m"], permissions: permissions) == .pendingDeletion)
        #expect(authorizer.authorize(toolName: "create_custom_module", arguments: [
            "name": "Water", "symbol": "rocket", "fields": [["id": "a", "name": "A", "type": "number"]],
        ], permissions: permissions) != .execute)

        permissions.setLevel(.readOnly, for: .custom)
        #expect(!authorizer.authorize(toolName: "add_custom_entry", arguments: ["moduleId": "m", "values": ["a": 1]], permissions: permissions).isAllowed)
        #expect(authorizer.authorize(toolName: "get_custom_modules", arguments: [:], permissions: permissions) == .execute)
    }

    @Test func catalogSymbolsMatchTheApp() throws {
        let catalog = try ToolCatalog.bundled()
        let schema = try #require(catalog.tool(named: "create_custom_module")?.inputSchema)
        let symbols = schema["properties"]?["symbol"]?["enum"]?.arrayValue?.compactMap(\.stringValue)
        #expect(symbols == CustomModuleSymbols.all)
        #expect(catalog.entityModules["custom_entry"] == .custom)
    }

    @Test func payloadsCarryTheDefinition() throws {
        let builder = BridgePayloadBuilder(calendar: testCalendar)
        let id = UUID()
        let record = builder.customModule(id: id, mood, createdAt: date(2026, 6, 1, 9), updatedAt: date(2026, 6, 1, 9))
        #expect(record.kind == .customModule)
        #expect(record.payload["fields"]?.arrayValue?.count == 3)
        #expect(record.payload["fields"]?.arrayValue?[1]["choices"] == ["low", "ok", "high"])
        #expect(record.payload["fields"]?.arrayValue?[0]["choices"] == nil)
        #expect(record.payload["dailyGoal"] == nil)
        let entry = builder.customEntry(CustomEntrySnapshot(moduleID: id, date: date(2026, 6, 10, 8), values: ["mood": 4]))
        #expect(entry.payload["day"] == "2026-06-10")
        #expect(entry.payload["date"] == "2026-06-10T08:00:00+02:00")
        #expect(entry.payload["note"] == nil)
    }
}
