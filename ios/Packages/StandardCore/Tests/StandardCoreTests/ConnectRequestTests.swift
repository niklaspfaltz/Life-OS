import Foundation
import Testing
@testable import StandardCore

@Suite struct ConnectRequestTests {
    @Test func selectsOnlyRequestedAndLocallyEnabledScopes() throws {
        let data = Data("""
        {"id":"abc","clientName":"Claude","returnHost":"claude.ai","isClaude":true,
         "expiresAt":"2026-12-16T12:00:00.000Z","modules":[
         {"module":"tasks","title":"Tasks","sensitive":false,"read":true,"write":true},
         {"module":"health","title":"Health","sensitive":true,"read":true,"write":false},
         {"module":"calendar","title":"Calendar","sensitive":false,"read":false,"write":true},
         {"module":"future","title":"New","sensitive":false,"read":true,"write":true}]}
        """.utf8)
        let request = try BridgeJSON.decoder().decode(ConnectRequest.self, from: data)
        var permissions = ClaudePermissions.default
        let selection: [String: ModuleAccessLevel] = [
            "tasks": .readWrite, "health": .readOnly, "calendar": .readOnly, "future": .readWrite
        ]
        #expect(request.scopes(for: selection, in: permissions).isEmpty)
        permissions.externalAccessEnabled = true
        permissions.setLevel(.readWrite, for: .health)
        #expect(request.scopes(for: selection, in: permissions) == ["tasks:write"])
        #expect(request.modules[2].choices(in: permissions) == [.off, .readWrite])
        permissions.setLevel(.readOnly, for: .tasks)
        permissions.healthDataAuthorized = true
        #expect(request.scopes(for: selection, in: permissions) == ["health:read"])
        #expect(request.scopes(for: ["tasks": .readOnly], in: permissions) == ["tasks:read"])
        #expect(request.scopes(for: ["health": .readWrite], in: permissions).isEmpty)
    }

    @Test func startsWithWhatMayBeSharedAndSensitiveModulesOff() throws {
        let data = Data("""
        {"id":"abc","clientName":"Claude","returnHost":"claude.ai","isClaude":true,
         "expiresAt":"2026-12-16T12:00:00.000Z","modules":[
         {"module":"tasks","title":"Tasks","sensitive":false,"read":true,"write":true},
         {"module":"calendar","title":"Calendar","sensitive":false,"read":true,"write":false},
         {"module":"journal","title":"Journal","sensitive":true,"read":true,"write":true},
         {"module":"mail","title":"Mail","sensitive":false,"read":true,"write":false},
         {"module":"future","title":"New","sensitive":false,"read":true,"write":true}]}
        """.utf8)
        let request = try BridgeJSON.decoder().decode(ConnectRequest.self, from: data)
        var permissions = ClaudePermissions.default
        // Claude apps off: nothing can be chosen yet.
        #expect(request.initialSelection(in: permissions).isEmpty)
        permissions.externalAccessEnabled = true
        permissions.setLevel(.readWrite, for: .journal)
        permissions.setLevel(.readOnly, for: .mail)
        // Journal and Mail stay off even when allowed in Settings (Mail also when the server
        // does not mark it sensitive); an unknown module is never chosen.
        #expect(request.initialSelection(in: permissions) == ["tasks": .readWrite, "calendar": .readOnly])
        permissions.setLevel(.readOnly, for: .tasks)
        permissions.setLevel(.off, for: .calendar)
        let selection = request.initialSelection(in: permissions)
        #expect(selection == ["tasks": .readOnly])
        #expect(request.scopes(for: selection, in: permissions) == ["tasks:read"])
    }
}
