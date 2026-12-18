import Foundation
import Testing
@testable import StandardCore

/// The JSON contract with backend/src/bridge/types.ts.
@Suite struct BridgeContractTests {
    @Test func uploadEncodesTheServerShape() throws {
        let upload = BridgeUpload(
            replaceModules: [.tasks],
            upserts: [BridgeRecord(module: .tasks, kind: .task, id: "T1", updatedAt: date(2026, 6, 10, 9), payload: ["title": "Read"])],
            deletions: [BridgeRecordKey(kind: .externalEvent, id: "EK-1:abc"), BridgeRecordKey(kind: .healthDay, id: "2026-06-09")],
            timeZoneIdentifier: "Europe/Berlin"
        )
        let data = try BridgeJSON.encoder().encode(upload)
        let json = try #require(JSONValue.parse(String(decoding: data, as: UTF8.self)))
        #expect(json["replaceModules"] == ["tasks"])
        #expect(json["deletions"] == ["external_event:EK-1:abc", "health_day:2026-06-09"])
        guard case .array(let upserts)? = json["upserts"], let first = upserts.first else {
            Issue.record("upserts missing")
            return
        }
        #expect(first["kind"]?.stringValue == "task")
        #expect(first["updatedAt"]?.stringValue == "2026-06-10T07:00:00Z")
        #expect(try BridgeJSON.decoder().decode(BridgeUpload.self, from: data) == upload)
    }

    @Test func decodesServerCommands() throws {
        let body = #"""
        {"commands":[{"id":"c1","toolName":"create_task","module":"tasks","access":"create",
          "arguments":{"title":"Book train","dueDate":"2026-06-12"},"assignedEntityID":"6A3C3A64-6B0E-4E64-9C9A-4E1D3B7C1F00",
          "clientName":"Claude","createdAt":"2026-06-10T10:00:00.123Z","status":"pending"},
          {"id":"c2","toolName":"request_deletion","module":"tasks","access":"delete","arguments":{"entityType":"task","id":"x"},
          "assignedEntityID":null,"clientName":"Claude","createdAt":"2026-06-10T10:00:01Z","status":"awaitingUser"}]}
        """#
        let list = try BridgeJSON.decoder().decode(BridgeCommandList.self, from: Data(body.utf8))
        #expect(list.commands.count == 2)
        #expect(list.commands[0].arguments["title"]?.stringValue == "Book train")
        #expect(list.commands[1].status == .awaitingUser)
        #expect(list.commands[1].assignedEntityID == nil)
    }

    @Test func recordKeysRoundTrip() throws {
        let key = BridgeRecordKey(kind: .periodSummary, id: "week:2026-06-08")
        let data = try JSONEncoder().encode([key])
        #expect(String(decoding: data, as: UTF8.self) == #"["period_summary:week:2026-06-08"]"#)
        #expect(try JSONDecoder().decode([BridgeRecordKey].self, from: data) == [key])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([BridgeRecordKey].self, from: Data(#"["spaceship:1"]"#.utf8)) }
    }
}
