#if SQLite
    import ISO_9075_2
    import ISO_9075_3
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync
    import Sync_SQLite
    import Sync_Test_Support
    import Testing

    @Suite struct `Sync.Database.Stamp Tests` {
        typealias Laws = `Sync.Database.Ledger Tests`

        @Table("list") struct Wide {
            let id: String
            var title: String?
            var done: Bool?
            var image: [Byte]?
            var color: String?
            var rank: Int
            var due: Time.Instant?
            var cover: [Byte]?
        }

        @Table("later") struct Later {
            let id: String
            var title: String
        }

        static func wide(_ home: Home) async throws -> Sync.Database {
            try await Sync.Database(home.sync.database, tables: Wide.self, Later.self, privates: Schema.Note.self, home: Sync.Laws.rules.home, now: { home.moment.now })
        }

        static let migration = """
            ALTER TABLE list ADD COLUMN color TEXT DEFAULT 'red'; ALTER TABLE list ADD COLUMN rank INTEGER NOT NULL DEFAULT 7;
            ALTER TABLE list ADD COLUMN due TEXT; ALTER TABLE list ADD COLUMN cover BLOB; CREATE TABLE later (id TEXT NOT NULL PRIMARY KEY, title TEXT NOT NULL);
            """

        @Test func `what an old schema cannot hold is kept, sent on unchanged, and filled in after a migration`() async throws {
            let home = try await Home()
            let due = Time.Instant(secondsSinceUnixEpoch: 86_400)
            let fields: [Sync.Field.Key: Sync.Value?] = [
                "title": .text("one"), "color": .text("blue"), "rank": .integer(3), "due": .instant(due), "cover": .asset(Sync.Asset([Byte](utf8: "new"))),
                "pinned": .boolean(true), "hidden": .boolean(false), "weight": .real(0.5),
            ]
            let later = Laws.record("l:later", ["title": .text("later")])
            try await home.sync.store.apply(Sync.Batch(changes: [.save(Laws.record("a:list", fields)), .save(Laws.record("b:list", ["color": nil])), .save(later)]))
            try await home.run("UPDATE list SET title = 'two' WHERE id = 'a'", at: 2)
            guard case .save(let sent)? = try await home.changes().first else { throw Sync.Unavailable(reason: "nothing is sent") }
            #expect(sent["title"] == .text("two") && sent["color"] == .text("blue") && sent["rank"] == .integer(3) && sent["due"] == .instant(due))
            #expect(sent["pinned"] == .boolean(true) && sent["hidden"] == .boolean(false) && sent["weight"] == .real(0.5))
            #expect(try await home.sync.records()["l:later"] == nil)
            try await home.sync.database.write { db throws(ISO.`9075`.`3`.Error) in try db.execute(script: Self.migration) }
            let wide = try await Self.wide(home)
            #expect(try await home.texts("SELECT color || rank || CAST(cover AS TEXT) || (due IS NOT NULL) FROM list WHERE id = 'a'") == ["blue3new1"])
            #expect(try await home.texts("SELECT coalesce(color, 'none') || rank FROM list WHERE id = 'b'") == ["none7"])
            #expect(try await home.texts("SELECT title FROM later") == ["later"])
            #expect(try await wide.store.changes(limit: .max).count == 1)
            #expect(try await wide.records()["a:list"]?["due"] == .instant(due))
        }

        @Test func `rows that were there before the store are sent once, parents first`() async throws {
            let database = try SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(script: Schema.tables + "INSERT INTO list (id) VALUES ('b'), ('a'); INSERT INTO item (id, listID) VALUES ('0', 'b')")
            }
            #expect(try await Home(database).sent() == ["save a:list", "save b:list", "save 0:item"])
            let again = try await Home(database)
            #expect(try await again.sent() == ["save a:list", "save b:list", "save 0:item"])
            try await again.accept()
            #expect(try await Home(database).sent().isEmpty)
        }

        @Test func `an edit that is not sent yet survives a migration and a restart`() async throws {
            let home = try await Home()
            try await home.sync.store.apply(Sync.Batch(changes: [.save(Laws.record("a:list", ["title": .text("one"), "color": .text("blue")]))]))
            try await home.run("UPDATE list SET title = 'two'", at: 2)
            try await home.sync.database.write { db throws(ISO.`9075`.`3`.Error) in try db.execute(script: Self.migration) }
            let record = try await Self.wide(home).store.changes(limit: .max).first?.change
            guard case .save(let sent)? = record else { throw Sync.Unavailable(reason: "nothing is sent") }
            #expect(sent["title"] == .text("two") && sent["color"] == .text("blue"))
        }

        @Test func `the newest of two assets is kept, and equal bytes are sent once`() async throws {
            let home = try await Home()
            try await home.sync.store.apply(Sync.Batch(changes: [.save(Laws.record("a:list", at: 5, ["image": .asset(Sync.Asset([Byte](utf8: "new")))]))]))
            try await home.sync.store.apply(Sync.Batch(changes: [.save(Laws.record("a:list", at: 4, ["image": .asset(Sync.Asset([Byte](utf8: "old")))]))]))
            #expect(try await home.texts("SELECT CAST(image AS TEXT) FROM list") == ["new"])
            try await home.accept()
            try await home.run("UPDATE list SET image = CAST('new' AS BLOB)", at: 9)
            #expect(try await home.sent().isEmpty)
        }

        @Test func `an unread asset keeps the last bytes over a restart, and local bytes take its place`() async throws {
            let home = try await Home()
            let unread = Sync.Asset(digest: Sync.Asset([Byte](utf8: "new")).digest, content: .unread(last: nil))
            try await home.sync.store.apply(Sync.Batch(changes: [.save(Laws.record("a:list", ["image": .asset(Sync.Asset([Byte](utf8: "old")))]))]))
            try await home.sync.store.apply(Sync.Batch(changes: [.save(Laws.record("a:list", at: 2, ["image": .asset(unread)])), .save(Laws.record("b:list", ["image": .asset(unread)]))]))
            let again = try await Home(home.sync.database)
            guard case .asset(let asset)? = await again.records()["a:list"]?["image"] else { throw Sync.Unavailable(reason: "the asset is gone") }
            #expect(asset == unread && asset.bytes == [Byte](utf8: "old"))
            #expect(await again.records()["b:list"]?["image"] == .asset(unread))
            try await again.run("UPDATE list SET image = CAST('mine' AS BLOB)", at: 3)
            #expect(await again.records()["a:list"]?["image"] == .asset(Sync.Asset([Byte](utf8: "mine"))))
            #expect(await again.records()["b:list"]?["image"] == .asset(Sync.Asset([Byte](utf8: "mine"))))
        }

        @Test func `an unread asset on a row that has none is known by its digest, and the row stays empty`() async throws {
            let home = try await Home()
            let unread = Sync.Asset(digest: Sync.Asset([Byte](utf8: "new")).digest, content: .unread(last: nil))
            try await home.apply([Laws.record("a:list", ["title": .text("one")])])
            try await home.apply([Laws.record("a:list", at: 2, ["image": .asset(unread)])])
            #expect(await home.records()["a:list"]?["image"] == .asset(unread))
            #expect(try await home.texts("SELECT image FROM list") == ["null"])
        }

        @Test func `a stored digest of a length no digest has is read as none`() async throws {
            let home = try await Home()
            let read = Sync.Asset([Byte](utf8: "old"))
            let unread = Sync.Asset(digest: read.digest, content: .unread(last: nil))
            try await home.sync.store.apply(
                Sync.Batch(changes: [.save(Laws.record("a:list", ["image": .asset(read)])), .save(Laws.record("b:list", ["image": .asset(unread)]))])
            )
            try await home.sync.database.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(script: "UPDATE sync_fields SET digest = zeroblob(65) WHERE digest IS NOT NULL")
            }
            let records = try await Home(home.sync.database).records()
            #expect(records["a:list"]?["image"] == .asset(read))
            #expect(records["b:list"] != nil && records["b:list"]?["image"] == nil)
        }

        @Table("list") struct Slim {
            let id: String
            var title: String?
        }

        @Test func `a column the app dropped is no field of the record any more`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id, title, done) VALUES ('a', 'one', 1)")
            for trigger in try await home.texts("SELECT name FROM sqlite_temp_master WHERE type = 'trigger'") { try await home.run("DROP TRIGGER temp.\(quote: trigger)") }
            try await home.sync.database.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(script: "ALTER TABLE list DROP COLUMN done")
            }
            let slim = try await Sync.Database(home.sync.database, tables: Slim.self, privates: Schema.Note.self, home: Sync.Laws.rules.home, now: { home.moment.now })
            let record = try #require(try await slim.records()["a:list"])
            #expect(record["title"] == .text("one") && record.fields["done"] == nil)
        }
    }
#endif
