import Foundation
import Testing
@testable import StandardCore

@Suite struct ToolCatalogTests {
    @Test func bundledCatalogLoadsAndIsConsistent() throws {
        let catalog = try ToolCatalog.bundled()
        #expect(catalog.tools.count >= 35)
        #expect(Set(catalog.modules) == Set(AIModule.allCases))
        #expect(Set(catalog.tools.map(\.name)).count == catalog.tools.count, "tool names must be unique")
        for tool in catalog.tools {
            #expect(tool.inputSchema["type"]?.stringValue == "object", "\(tool.name) must take an object")
            #expect(tool.inputSchema["additionalProperties"]?.boolValue == false, "\(tool.name) must reject unknown fields")
            if tool.module == nil { #expect(tool.access == .delete, "only deletion requests resolve their module dynamically") }
        }
        // Every tool required by the specification exists.
        let required = ["get_calendar_events", "get_available_time", "create_calendar_event", "update_calendar_event",
                        "get_tasks", "create_task", "update_task", "complete_task", "get_habits", "get_habit_history",
                        "create_habit", "update_habit", "get_sleep_summary", "get_activity_summary", "search_journal",
                        "get_journal_entry", "create_journal_entry", "update_journal_entry", "search_collection",
                        "get_collection_item", "add_collection_item", "update_collection_item", "search_notes",
                        "create_note", "update_note", "get_goals", "create_goal", "update_goal", "get_daily_plan",
                        "create_daily_plan", "update_daily_plan", "get_focus_history", "get_weekly_summary", "get_monthly_summary"]
        for name in required { #expect(catalog.tool(named: name) != nil, "missing \(name)") }
    }

    @Test func availableToolsFollowPermissions() throws {
        let catalog = try ToolCatalog.bundled()
        var permissions = ClaudePermissions.default
        let defaultNames = Set(catalog.availableTools(for: permissions).map(\.name))
        #expect(!defaultNames.contains("search_journal"))
        #expect(!defaultNames.contains("get_sleep_summary"))
        #expect(defaultNames.contains("create_task"))

        permissions.setLevel(.readOnly, for: .tasks)
        permissions.setLevel(.readWrite, for: .health) // not authorised yet
        let names = Set(catalog.availableTools(for: permissions).map(\.name))
        #expect(names.contains("get_tasks"))
        #expect(!names.contains("create_task"))
        #expect(!names.contains("get_sleep_summary"))

        permissions.healthDataAuthorized = true
        #expect(catalog.availableTools(for: permissions).contains { $0.name == "get_sleep_summary" })
        #expect(ClaudePermissions.none.enabledModules.isEmpty)
        #expect(!catalog.availableTools(for: .none).contains { $0.name == "request_deletion" })
    }
}

@Suite struct ToolAuthorizerTests {
    let authorizer = ToolAuthorizer(catalog: try! ToolCatalog.bundled())
    var permissions: ClaudePermissions {
        var p = ClaudePermissions.default
        p.externalAccessEnabled = true
        return p
    }

    @Test func readsExecute() {
        #expect(authorizer.authorize(toolName: "get_tasks", arguments: ["view": "today"], permissions: permissions, channel: .inApp) == .execute)
    }

    @Test func unknownToolsAndDisabledModulesAreDenied() {
        #expect(!authorizer.authorize(toolName: "drop_database", arguments: [:], permissions: permissions, channel: .inApp).isAllowed)
        #expect(!authorizer.authorize(toolName: "search_journal", arguments: [:], permissions: permissions, channel: .inApp).isAllowed)
    }

    @Test func readOnlyModulesRejectWrites() {
        var p = permissions
        p.setLevel(.readOnly, for: .tasks)
        #expect(authorizer.authorize(toolName: "get_tasks", arguments: [:], permissions: p, channel: .inApp) == .execute)
        #expect(authorizer.authorize(toolName: "create_task", arguments: ["title": "x"], permissions: p, channel: .inApp)
                == .denied(reason: "Claude may only read Tasks."))
    }

    @Test func healthNeedsExplicitAuthorisation() {
        var p = permissions
        p.setLevel(.readOnly, for: .health)
        #expect(!authorizer.authorize(toolName: "get_sleep_summary", arguments: [:], permissions: p, channel: .inApp).isAllowed)
        p.healthDataAuthorized = true
        #expect(authorizer.authorize(toolName: "get_sleep_summary", arguments: ["days": 7], permissions: p, channel: .inApp) == .execute)
    }

    @Test func deletionsNeverExecuteDirectly() {
        let decision = authorizer.authorize(toolName: "request_deletion", arguments: ["entityType": "task", "id": "6A3C3A64-6B0E-4E64-9C9A-4E1D3B7C1F00"],
                                            permissions: permissions, channel: .external)
        #expect(decision == .pendingDeletion)
        // Journal deletion is denied while journal access is off.
        #expect(!authorizer.authorize(toolName: "request_deletion", arguments: ["entityType": "journal_entry", "id": "x"],
                                      permissions: permissions, channel: .external).isAllowed)
        #expect(!authorizer.authorize(toolName: "request_deletion", arguments: ["entityType": "spaceship", "id": "x"],
                                      permissions: permissions, channel: .external).isAllowed)
    }

    @Test func inAppWritesNeedConfirmationUnlessAutoApply() {
        let args: [String: JSONValue] = ["title": "Buy milk", "priority": "high"]
        if case .requireConfirmation = authorizer.authorize(toolName: "create_task", arguments: args, permissions: permissions, channel: .inApp) {} else {
            Issue.record("in-app create should require confirmation by default")
        }
        var p = permissions
        p.autoApplyInAppChanges = true
        #expect(authorizer.authorize(toolName: "create_task", arguments: args, permissions: p, channel: .inApp) == .execute)
        #expect(authorizer.authorize(toolName: "create_task", arguments: args, permissions: permissions, channel: .external) == .execute)
    }

    @Test func plansAndAppleCalendarAlwaysNeedConfirmation() {
        var p = permissions
        p.autoApplyInAppChanges = true
        let plan: [String: JSONValue] = ["date": "2026-06-10", "blocks": [["title": "Study", "start": "2026-06-10T09:00:00+02:00", "end": "2026-06-10T10:00:00+02:00"]]]
        if case .requireConfirmation = authorizer.authorize(toolName: "create_daily_plan", arguments: plan, permissions: p, channel: .external) {} else {
            Issue.record("daily plans require confirmation")
        }
        let event: [String: JSONValue] = ["title": "Dentist", "start": "2026-06-10T09:00:00+02:00", "end": "2026-06-10T10:00:00+02:00", "destination": "apple"]
        if case .requireConfirmation = authorizer.authorize(toolName: "create_calendar_event", arguments: event, permissions: p, channel: .external) {} else {
            Issue.record("Apple Calendar writes require confirmation")
        }
        if case .requireConfirmation = authorizer.authorize(toolName: "update_calendar_event", arguments: ["id": "abc", "title": "x"], permissions: p,
                                                             channel: .external, targetIsExternalCalendarEvent: true) {} else {
            Issue.record("editing external events requires confirmation")
        }
    }

    @Test func externalAccessCanBeSwitchedOff() {
        var p = permissions
        p.externalAccessEnabled = false
        #expect(!authorizer.authorize(toolName: "get_tasks", arguments: [:], permissions: p, channel: .external).isAllowed)
        #expect(authorizer.authorize(toolName: "get_tasks", arguments: [:], permissions: p, channel: .inApp) == .execute)
    }

    @Test func invalidInputIsDenied() {
        let decision = authorizer.authorize(toolName: "create_task", arguments: ["title": "", "secret": true], permissions: permissions, channel: .external)
        guard case .denied(let reason) = decision else {
            Issue.record("expected denial")
            return
        }
        #expect(reason.contains("Invalid input"))
    }
}

@Suite struct ToolArgumentValidatorTests {
    let schema: JSONValue = [
        "type": "object",
        "additionalProperties": false,
        "required": ["title"],
        "properties": [
            "title": ["type": "string", "minLength": 1, "maxLength": 5],
            "count": ["type": "integer", "minimum": 1, "maximum": 3],
            "mode": ["type": "string", "enum": ["a", "b"]],
            "time": ["type": "string", "pattern": "^\\d{2}:\\d{2}$"],
            "tags": ["type": "array", "items": ["type": "string"], "maxItems": 2],
        ],
    ]

    func error(_ args: JSONValue) -> String? {
        if case .failure(let e) = ToolArgumentValidator.validate(arguments: args, schema: schema) { return e.message }
        return nil
    }

    @Test func acceptsValidInput() {
        #expect(error(["title": "Hi", "count": 2, "mode": "a", "time": "09:30", "tags": ["x"]]) == nil)
        #expect(error(["title": "Hi", "count": .null]) == nil)
    }

    @Test func rejectsInvalidInput() {
        #expect(error([:]) == "title: is required")
        #expect(error(["title": "toolong"]) == "title: must have at most 5 characters")
        #expect(error(["title": "ok", "count": 1.5]) == "count: must be an integer")
        #expect(error(["title": "ok", "count": 9]) == "count: must be ≤ 3")
        #expect(error(["title": "ok", "mode": "c"]) == "mode: must be one of a, b")
        #expect(error(["title": "ok", "time": "9:30"]) == "time: has an invalid format")
        #expect(error(["title": "ok", "tags": ["a", "b", "c"]]) == "tags: allows at most 2 items")
        #expect(error(["title": "ok", "tags": [1]]) == "tags[0]: must be a string")
        #expect(error(["title": "ok", "extra": 1]) == "extra: is not allowed")
        #expect(error("string") == "must be an object")
    }

    @Test func permissionsCodableUsesStableKeys() throws {
        var p = ClaudePermissions.default
        p.setLevel(.readOnly, for: .journal)
        let data = try JSONEncoder().encode(p)
        let json = try #require(JSONValue.parse(String(decoding: data, as: UTF8.self)))
        #expect(json["modules"]?["journal"]?.stringValue == "readOnly")
        #expect(try JSONDecoder().decode(ClaudePermissions.self, from: data) == p)
        // Missing modules decode as off (fail closed).
        let partial = try JSONDecoder().decode(ClaudePermissions.self, from: Data(#"{"modules":{"tasks":"readWrite"}}"#.utf8))
        #expect(partial.level(for: .tasks) == .readWrite)
        #expect(partial.level(for: .calendar) == .off)
    }
}
