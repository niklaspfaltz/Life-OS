import Foundation
import Testing
@testable import StandardCore

@Suite("Server address and account key")
struct ServerAccessTests {
    @Test func normalizesWhatPeopleType() {
        #expect(ServerAddress.normalize("standard-abc.vercel.app")?.absoluteString == "https://standard-abc.vercel.app")
        #expect(ServerAddress.normalize("  https://Standard-ABC.vercel.app/  ")?.absoluteString == "https://standard-abc.vercel.app")
        #expect(ServerAddress.normalize("https://standard-abc.vercel.app/mcp")?.absoluteString == "https://standard-abc.vercel.app")
        #expect(ServerAddress.normalize("https://standard-abc.vercel.app/mcp/?x=1#top")?.absoluteString == "https://standard-abc.vercel.app")
        #expect(ServerAddress.normalize("https://api.example.com:8443")?.absoluteString == "https://api.example.com:8443")
        #expect(ServerAddress.normalize("http://localhost:8787")?.absoluteString == "http://localhost:8787")
        #expect(ServerAddress.normalize("http://127.0.0.1:8787/")?.absoluteString == "http://127.0.0.1:8787")
    }

    @Test func refusesWhatCannotBeAServer() {
        for input in ["", "   ", "http://standard.example", "ftp://standard.example", "https://", "https://a b.example",
                      "https://standard.example/other", "https://user:secret@standard.example", "mailto:me@example.com"] {
            #expect(ServerAddress.normalize(input) == nil, "\(input)")
        }
    }

    @Test func readsAccountKeysInAnyNotation() {
        let key = "K7M2Q-9X4TP-ABCDE-FGHJK-LMNPQ"
        #expect(AccountKey.normalize(key) == "K7M2Q9X4TPABCDEFGHJKLMNPQ")
        #expect(AccountKey.normalize(" k7m2q 9x4tp abcde fghjk lmnpq ") == "K7M2Q9X4TPABCDEFGHJKLMNPQ")
        #expect(AccountKey.formatted("k7m2q9x4tpabcdefghjklmnpq") == key)
        #expect(AccountKey.normalize("K7M2Q-9X4TP-ABCDE-FGHJK") == nil) // too short
        #expect(AccountKey.normalize("K7M2Q-9X4TP-ABCDE-FGHJK-LMNP0") == nil) // 0 is never used
        #expect(AccountKey.normalize("K7M2Q-9X4TP-ABCDE-FGHJK-LMNPQ-R") == nil) // too long
    }
}
