#if SQLite
    import ISO_9075_2
    import ISO_9075_3
    import SQL
    import SQLite
    import SQLite_SQL
    import Sync
    import Sync_SQLite
    import Sync_Test_Support
    import Testing

    @Suite struct `Sync.Database.Contents Tests` {
        typealias Laws = `Sync.Database.Ledger Tests`

        private static func unfollowed(_ home: Home, _ script: String) async throws {
            for trigger in try await home.texts("SELECT name FROM sqlite_temp_master WHERE type = 'trigger'") { try await home.run("DROP TRIGGER temp.\(quote: trigger)") }
            try await home.sync.database.write { db throws(ISO.`9075`.`3`.Error) in try db.execute(script: script) }
        }

        private static func again(_ home: Home, at second: Int64) async throws -> Home {
            let again = try await Home(home.sync.database)
            again.moment.set(second)
            return again
        }

        @Test func `a row changed while nothing followed the database is sent at the next start, only its changed field as new`() async throws {
            let home = try await Home()
            let long = String(repeating: "long ", count: 20)
            try await home.apply([
                Laws.record("a:list", at: 5, ["title": .text("one"), "done": .integer(0)]), Laws.record("b:list", at: 5, ["title": .text("\(long)1")]),
                Laws.record("c:list", at: 5, ["title": .text("kept"), "image": .asset(Sync.Asset([Byte](utf8: long)))]), Laws.record("d:list", at: 5, ["title": .text("gone")]),
            ])
            try await Self.unfollowed(home, "UPDATE list SET title = 'two' WHERE id = 'a'; UPDATE list SET title = '\(long)2' WHERE id = 'b'; UPDATE list SET title = NULL WHERE id = 'd'")
            let next = try await Self.again(home, at: 9)
            #expect(try await Set(next.sent()) == ["save a:list", "save b:list", "save d:list"])
            let record = try #require(await next.records()["a:list"])
            #expect(record["title"] == .text("two") && record["done"] == .boolean(false))
            #expect(try #require(record.fields["title"]).edited > Time.Instant(secondsSinceUnixEpoch: 5))
            #expect(record.fields["done"]?.edited == Time.Instant(secondsSinceUnixEpoch: 5))
            try await next.accept()
            #expect(try await Self.again(next, at: 10).sent().isEmpty)
        }

        @Test func `a row moved while nothing followed the database is sent under its new parent`() async throws {
            let home = try await Home()
            try await home.apply([Laws.record("a:list"), Laws.record("b:list"), Laws.record("i:item", under: "a:list")])
            try await Self.unfollowed(home, "UPDATE item SET listID = 'b'")
            let next = try await Self.again(home, at: 9)
            #expect(try await next.sent() == ["save i:item"])
            #expect(await next.records()["i:item"]?.place.parent == "b:list")
        }

        @Test func `what sync itself wrote, moved or cleared is no change at the next start`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id) VALUES ('a'), ('b')", at: 1)
            try await home.run("INSERT INTO item (id, title, listID) VALUES ('i', 'one', 'a')", at: 1)
            try await home.run("INSERT INTO tag (id, listID) VALUES ('t', 'a')", at: 1)
            try await home.run("UPDATE list SET id = 'c' WHERE id = 'b'", at: 2)
            try await home.accept()
            try await home.apply([Laws.record("i:item", under: "c:list", at: 3, ["title": .text("two")]), Laws.record("n:list", at: 3, ["title": .text("new")])])
            try await home.sync.store.apply(Sync.Batch(changes: [.delete(Sync.Record.ID(name: "a:list", zone: Sync.Laws.rules.home))]))
            #expect(try await home.texts("SELECT coalesce(listID, 'none') FROM tag") == ["none"])
            let sent = try await home.sent()
            #expect(try await Self.again(home, at: 9).sent() == sent)
        }

        @Test func `a row moved to a parent that also came while nothing followed the database keeps that parent`() async throws {
            let home = try await Home()
            try await home.apply([Laws.record("a:list"), Laws.record("i:item", under: "a:list")])
            try await Self.unfollowed(home, "INSERT INTO list (id) VALUES ('n'); UPDATE item SET listID = 'n'")
            let next = try await Self.again(home, at: 9)
            #expect(try await next.sent() == ["save n:list", "save i:item"])
            #expect(await next.records()["i:item"]?.place.parent == "n:list")
        }

        @Test func `a parent deleted while nothing followed the database comes back, and what its deletion cleared is not sent`() async throws {
            let home = try await Home()
            try await home.apply([Laws.record("a:list"), Laws.record("t:tag", under: "a:list")])
            try await Self.unfollowed(home, "PRAGMA foreign_keys = ON; DELETE FROM list")
            #expect(try await home.texts("SELECT coalesce(listID, 'none') FROM tag") == ["none"])
            let next = try await Self.again(home, at: 9)
            #expect(try await next.sent().isEmpty)
            #expect(try await next.sync.store.position() == nil)
        }

        @Test func `an edit no one saw loses to a newer edit of another device, and wins over what was held`() async throws {
            let home = try await Home()
            try await home.apply([Laws.record("a:list", at: 5, ["title": .text("one")]), Laws.record("b:list", at: 5, ["title": .text("one")])])
            try await Self.unfollowed(home, "UPDATE list SET title = 'mine'")
            let next = try await Self.again(home, at: 9)
            try await next.apply([Laws.record("a:list", at: 7, ["title": .text("theirs")]), Laws.record("b:list", at: 5, ["title": .text("one")])])
            #expect(try await next.texts("SELECT title FROM list ORDER BY id") == ["theirs", "mine"])
        }

        @Test func `a column that was dropped and added again takes the value kept for it`() async throws {
            let home = try await Home()
            try await home.apply([Laws.record("a:list", at: 5, ["title": .text("one")])])
            try await Self.unfollowed(home, "ALTER TABLE list ADD COLUMN color TEXT; UPDATE list SET color = 'red'")
            let wide = "INSERT INTO sync_contents (kind, row, key, content) VALUES ('list', 'a', 'color', 'red')"
            try await home.run("\(raw: wide)")
            let narrow = try await Self.again(home, at: 9)
            #expect(try await narrow.texts("SELECT count(*) FROM sync_contents WHERE key = 'color'") == ["0"])
            #expect(try await narrow.sent().isEmpty)
        }

        @Test func `what sync wrote is no change where a column ignores case or a trigger of the app writes after it`() async throws {
            let database = try SQLite.Database()
            let script = Schema.tables.replacing(#""title" TEXT, "done""#, with: #""title" TEXT COLLATE NOCASE, "done""#)
            try await database.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(script: script + "CREATE TEMP TRIGGER app AFTER INSERT ON main.item BEGIN UPDATE item SET title = 'app' WHERE id = NEW.id; END;")
            }
            let home = try await Home(database)
            try await home.apply([Laws.record("a:list", at: 5, ["title": .text("one")])])
            try await home.apply([Laws.record("a:list", at: 6, ["title": .text("ONE")])])
            try await home.run("INSERT INTO item (id, title, listID) VALUES ('i', 'one', 'a')", at: 7)
            try await home.accept()
            #expect(try await home.texts("SELECT title FROM list") == ["ONE"])
            #expect(try await home.texts("SELECT title FROM item") == ["app"])
            #expect(try await Self.again(home, at: 9).sent().isEmpty)
        }
    }
#endif
