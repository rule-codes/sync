#if SQLite
    import IETF_RFC_9562
    import ISO_9075_2
    import ISO_9075_3
    import SQLite
    import SQLite_SQL
    import Sync
    import Sync_SQLite
    import Sync_Test_Support
    import Testing

    @Suite struct `Sync.Identifier Tests` {
        @Test func `identifiers have the same text exactly when they are the same`() {
            #expect(Sync.Laws.identifies("Key", "Key"))
            #expect(Sync.Laws.identifies("Key", "key"))
        }

        @Test func `a key is written as SQLite stores it`() throws {
            let uuid = try IETF.RFC.`9562`.UUID("DEADBEEF-DEAD-BEEF-DEAD-BEEFDEADBEEF")
            #expect(uuid.text == "deadbeef-dead-beef-dead-beefdeadbeef")
            #expect("Key".text == "Key" && "Key".prefix(2).text == "Ke")
            #expect(Sync.Record.Name(_unchecked: "Key").text == "Key")
        }

        @Test func `a parent named by a number is given as a number`() async throws {
            let database = try SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in try db.execute(script: Numbered.tables) }
            let sync = try await Sync.Database(
                database,
                tables: Numbered.Shelf.self,
                Numbered.Book.self,
                home: Sync.Laws.rules.home,
                now: { Time.Instant(secondsSinceUnixEpoch: 1) }
            )
            try await database.write { db throws(ISO.`9075`.`3`.Error) in try db.execute(script: "INSERT INTO shelf (id) VALUES (1); INSERT INTO book (id, shelfID) VALUES (2, 1)") }
            let book = try #require(try await sync.records()["2:book"])
            #expect(book.place.parent == "1:shelf" && book["shelfID"] == .integer(1) && book["id"] == .integer(2))
            #expect(sync.rules.links == ["book": "shelfID"])
            try await database.write { db throws(ISO.`9075`.`3`.Error) in try db.execute(script: "DELETE FROM shelf") }
            #expect(try await sync.records().isEmpty)
        }
    }
#endif
