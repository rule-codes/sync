#if SQLite
    import IETF_RFC_4122
    import Sync
    import Sync_SQLite
    import Testing

    @Suite struct `Sync.Identifier Tests` {
        @Test func `a key is written as SQLite stores it`() throws {
            let uuid = try IETF.RFC.`4122`.UUID("DEADBEEF-DEAD-BEEF-DEAD-BEEFDEADBEEF")
            #expect(uuid.text == "deadbeef-dead-beef-dead-beefdeadbeef")
            #expect("Key".text == "Key" && "Key".prefix(2).text == "Ke")
            #expect(Sync.Record.Name(_unchecked: "Key").text == "Key")
        }
    }
#endif
