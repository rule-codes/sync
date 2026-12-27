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

    @Suite struct `Sync.Database.Ledger Tests` {
        @Table("tagging") struct Tagging {
            let id: String
            let itemID: String
            let tagID: String
        }

        @Table("choice") struct Choice {
            let id: String
            let listID: String
        }

        static func record(_ name: Sync.Record.Name, under parent: Sync.Record.Name? = nil, at second: Int64 = 1, _ fields: [Sync.Field.Key: Sync.Value?] = [:]) -> Sync.Record {
            let moment = Time.Instant(secondsSinceUnixEpoch: second)
            return Sync.Record(
                name: name,
                kind: Sync.Record.Kind(_unchecked: Home.kind(name)),
                place: Sync.Record.Place(zone: Sync.Laws.rules.home, parent: parent, chosen: moment),
                fields: fields.mapValues { Sync.Field($0, edited: moment) },
                version: Sync.Record.Version(bytes: [Byte](utf8: "\(second)"))
            )
        }

        @Test func `parents are given before their children, also when the child came first`() async throws {
            let home = try await Home()
            try await home.sync.database.write(transaction: .opened) { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(
                    script: """
                        PRAGMA defer_foreign_keys = 1; INSERT INTO part (id, itemID) VALUES ('c', 'b'); INSERT INTO item (id, listID) VALUES ('b', 'a');
                        INSERT INTO list (id) VALUES ('z'), ('a')
                        """
                )
            }
            let sent = try await home.sent()
            #expect(sent.count == 4)
            #expect(try #require(sent.firstIndex(of: "save a:list")) < #require(sent.firstIndex(of: "save b:item")))
            #expect(try #require(sent.firstIndex(of: "save b:item")) < #require(sent.firstIndex(of: "save c:part")))
            for limit: Cardinal in [1, 2, 3] {
                #expect(try await home.sync.store.changes(limit: limit).map(\.change) == Array(home.changes().prefix(Int(limit.rawValue))))
            }
        }

        @Test func `children are deleted before their parents`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id) VALUES ('a')")
            try await home.run("INSERT INTO item (id, listID) VALUES ('b', 'a')")
            try await home.run("INSERT INTO part (id, itemID) VALUES ('c', 'b')")
            try await home.accept()
            try await home.run("DELETE FROM list")
            #expect(try await home.sent() == ["delete c:part", "delete b:item", "delete a:list"])
        }

        @Test func `the order of a batch holds with kinds the database no longer has`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id) VALUES ('a'), ('b'), ('c')")
            try await home.run("INSERT INTO tag (id) VALUES ('x'), ('y')")
            #expect(try await home.sent().count == 5)
            let narrow = try await Sync.Database(home.sync.database, tables: Schema.List.self, privates: Schema.Note.self, home: Sync.Laws.rules.home, now: { home.moment.now })
            for _ in 0..<3 {
                #expect(try await narrow.store.changes(limit: .max).map(\.change.id.name) == ["a:list", "b:list", "c:list"])
            }
        }

        @Test func `a record that comes before its parent waits, also over a restart, and a deletion ends the wait`() async throws {
            let home = try await Home()
            try await home.sync.store.apply(Sync.Batch(changes: [.save(Self.record("b:item", under: "a:list")), .save(Self.record("c:item", under: "a:list"))]))
            #expect(await home.records().isEmpty)
            let again = try await Home(home.sync.database)
            try await again.sync.store.apply(Sync.Batch(changes: [.delete(Sync.Record.ID(name: "c:item", zone: Sync.Laws.rules.home))]))
            try await again.sync.store.apply(Sync.Batch(changes: [.save(Self.record("a:list"))]))
            #expect(Set(await again.records().keys) == ["a:list", "b:item"])
            #expect(try await again.sent().isEmpty)
        }

        @Test func `a known row moved under an unknown parent stays where it is until the parent comes`() async throws {
            let home = try await Home()
            try await home.sync.store.apply(Sync.Batch(changes: [.save(Self.record("a:list")), .save(Self.record("b:item", under: "a:list"))]))
            try await home.sync.store.apply(Sync.Batch(changes: [.save(Self.record("b:item", under: "z:list", at: 2, ["title": .text("two")]))]))
            #expect(try await home.texts("SELECT listID || title FROM item") == ["atwo"])
            try await home.sync.store.apply(Sync.Batch(changes: [.save(Self.record("z:list", at: 2))]))
            #expect(try await home.texts("SELECT listID || title FROM item") == ["ztwo"])
            #expect(try await home.sent().isEmpty)
        }

        @Test func `a refused reference follows the action of the foreign key`() async throws {
            let database = try SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(
                    script: Schema.tables + """
                        CREATE TABLE "choice" ("id" TEXT NOT NULL PRIMARY KEY, "listID" TEXT NOT NULL DEFAULT 'first' REFERENCES "list"("id") ON DELETE SET DEFAULT) STRICT;
                        INSERT INTO list (id) VALUES ('first'), ('a');
                        INSERT INTO choice (id, listID) VALUES ('c', 'a'); INSERT INTO tag (id, listID) VALUES ('t', 'a'); INSERT INTO item (id, listID) VALUES ('i', 'a');
                        """
                )
            }
            let moment = Time.Instant(secondsSinceUnixEpoch: 1)
            let sync = try await Sync.Database(
                database,
                tables: Schema.List.self,
                Schema.Item.self,
                Schema.Tag.self,
                Choice.self,
                privates: Schema.Note.self,
                home: Sync.Laws.rules.home,
                now: { moment }
            )
            let changes = try await sync.store.changes(limit: .max).filter { Home.kind($0.change.id.name) != "list" }
            #expect(changes.count == 3)
            try await sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.reference(nil))) })
            let records = try await sync.records()
            #expect(records["c:choice"]?.place.parent == "first:list")
            #expect(records["t:tag"]?.place.parent == nil && records["t:tag"] != nil)
            #expect(records["i:item"] == nil)
        }

        @Test func `a row with two foreign keys has no parent, waits for both rows and goes with either`() async throws {
            let database = try SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(
                    script: Schema.tables + """
                        CREATE TABLE "tagging" ("id" TEXT NOT NULL PRIMARY KEY, "itemID" TEXT NOT NULL REFERENCES "item"("id") ON DELETE CASCADE,
                        "tagID" TEXT NOT NULL REFERENCES "tag"("id") ON DELETE CASCADE) STRICT;
                        """
                )
            }
            let moment = Time.Instant(secondsSinceUnixEpoch: 1)
            let sync = try await Sync.Database(
                database,
                tables: Schema.List.self,
                Schema.Item.self,
                Schema.Tag.self,
                Tagging.self,
                privates: Schema.Note.self,
                home: Sync.Laws.rules.home,
                now: { moment }
            )
            let tagging = Self.record("x:tagging", ["id": .text("x"), "itemID": .text("i"), "tagID": .text("t")])
            try await sync.store.apply(Sync.Batch(changes: [.save(tagging), .save(Self.record("i:item"))]))
            #expect(try await Set(sync.records().keys) == ["i:item"])
            try await sync.store.apply(Sync.Batch(changes: [.save(Self.record("t:tag"))]))
            #expect(try await sync.records()["x:tagging"].map { $0.place.parent == nil } == true)
            try await sync.store.apply(Sync.Batch(changes: [.delete(Sync.Record.ID(name: "i:item", zone: Sync.Laws.rules.home))]))
            #expect(try await Set(sync.records().keys) == ["t:tag"])
            #expect(try await sync.store.changes(limit: .max).isEmpty)
        }

        @Test func `a rejected record is kept and not sent until it is edited`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id, title) VALUES ('a', 'one')")
            let changes = try await home.sync.store.changes(limit: .max)
            try await home.sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.rejected)) })
            #expect(try await home.sent().isEmpty)
            #expect(await home.records().count == 1)
            try await home.run("UPDATE list SET title = 'two'", at: 2)
            #expect(try await home.sent() == ["save a:list"])
        }

        @Test func `a private row that moved to a list another device deleted is set aside on both, and its edit is still sent`() async throws {
            let service = Sync.Service()
            let (one, two) = (try await Home(), try await Home())
            let (first, second) = (one.device(service, "ada"), two.device(service, "ada"))
            try await one.run("INSERT INTO list (id) VALUES ('a'), ('b')", at: 1)
            try await one.run("INSERT INTO note (id, title, listID) VALUES ('n', 'one', 'a')", at: 1)
            try await first.sync()
            try await second.sync()
            try await one.run("UPDATE note SET listID = 'b'", at: 2)
            try await two.run("DELETE FROM list WHERE id = 'b'", at: 3)
            try await second.sync()
            try await first.pull()
            #expect(try await one.sent() == ["save n:note"])
            #expect(Set(await one.records().keys) == ["a:list"])
            try await first.sync()
            try await second.sync()
            #expect(try await one.sent().isEmpty)
            #expect(await two.records().keys.map { $0 } == ["a:list"])
            try await one.run("INSERT INTO list (id) VALUES ('b')", at: 4)
            for device in [first, second, first] { try await device.sync() }
            for home in [one, two] { #expect(try await home.texts("SELECT title || listID FROM note") == ["oneb"]) }
        }

        @Test func `a child whose parent is in another zone follows it there, also after a refused deletion`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id) VALUES ('a')")
            try await home.accept()
            try await home.run("DELETE FROM list")
            let changes = try await home.sync.store.changes(limit: .max)
            try await home.run("INSERT INTO list (id) VALUES ('a')", at: 2)
            try await home.sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.reference(nil))) })
            let shared = Sync.Zone(name: "shared", owner: .other("ben"))
            let moment = Time.Instant(secondsSinceUnixEpoch: 9)
            let parent = Sync.Record(
                name: "a:list",
                kind: "list",
                place: Sync.Record.Place(zone: shared, parent: nil, chosen: moment),
                fields: [:],
                version: Sync.Record.Version(bytes: [Byte](utf8: "9"))
            )
            try await home.sync.store.apply(Sync.Batch(changes: [.save(Self.record("b:item", under: "a:list"))]))
            try await home.sync.store.apply(Sync.Batch(changes: [.save(parent)]))
            #expect(try await home.sync.records()["b:item"]?.place.zone == shared)
        }

        @Test func `leaving an account keeps the rows, and the next one gets each of them once`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id) VALUES ('a')")
            try await home.run("INSERT INTO item (id, listID) VALUES ('b', 'a')")
            try await home.accept()
            try await home.sync.store.account(.left(.kept))
            try await home.run("INSERT INTO item (id, listID) VALUES ('c', 'a')")
            #expect(try await home.sent() == ["save c:item"])
            try await home.sync.store.account(.signedIn)
            #expect(Set(try await home.sent()) == ["save a:list", "save b:item", "save c:item"])
            try await home.sync.store.account(.left(.removed))
            #expect(try await home.texts("SELECT id FROM list UNION ALL SELECT id FROM item").isEmpty)
        }

        @Test func `a limit of none gives no changes`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id) VALUES ('a')")
            #expect(try await home.sync.store.changes(limit: 0).isEmpty)
        }

        @Table("word") struct Word {
            let id: String
        }

        @Test func `a table of a key alone is sent and received`() async throws {
            let database = try SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in try db.execute(script: Schema.tables + #"CREATE TABLE "word" ("id" TEXT NOT NULL PRIMARY KEY) STRICT"#) }
            let sync = try await Sync.Database(
                database,
                tables: Schema.List.self,
                Word.self,
                privates: Schema.Note.self,
                home: Sync.Laws.rules.home,
                now: { Time.Instant(secondsSinceUnixEpoch: 1) }
            )
            try await database.write(transaction: .opened) { db throws(ISO.`9075`.`3`.Error) in _ = try db.execute("INSERT INTO word VALUES ('a')") }
            try await sync.apply([Self.record("b:word")])
            #expect(try await sync.store.changes(limit: .max).map(\.change.id.name) == ["a:word"])
            #expect(try await Set(sync.records().keys) == ["a:word", "b:word"])
        }

        @Test(arguments: [Sync.Account.Rows.kept, .removed])
        func `leaving an account leaves nothing in the store that is only of that account`(rows: Sync.Account.Rows) async throws {
            let home = try await `Sync.Batch SQLite Tests`.vacated()
            let shared = `Sync.Batch SQLite Tests`.shared
            let share = Sync.Share(root: Sync.Record.ID(name: "a:list", zone: shared), access: .write)
            try await home.sync.store.apply(Sync.Batch(changes: [.save(Self.record("w:item", under: "z:list", ["title": .text("one")])), .save(Self.record("d:list"))], shares: [share]))
            try await home.run("DELETE FROM list WHERE id = 'd'", at: 9)
            #expect(try await home.sent().contains("delete d:list"))
            let left = ["SELECT name FROM sync.sync_vacancies", "SELECT name FROM sync.sync_waiting", "SELECT DISTINCT name FROM sync.sync_fields WHERE isWaiting"]
            #expect(try await home.texts(ISO.`9075`.`2`.Fragment(left.joined(separator: " UNION ALL "))) == ["a:list", "w:item", "w:item"])
            try await home.sync.store.account(.left(rows))
            #expect(try await home.texts(ISO.`9075`.`2`.Fragment(left.joined(separator: " UNION ALL "))).isEmpty)
            #expect(try await home.sent().isEmpty)
            #expect(try await home.sync.shares().isEmpty)
            #expect(try await home.texts("SELECT DISTINCT name FROM sync.sync_fields") == (rows == .kept ? ["a:list"] : []))
        }

        @Test func `rows that were there before the store are sent after every row they refer to`() async throws {
            let database = try SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(
                    script: Schema.tables + Linked.tables
                        + "INSERT INTO list (id) VALUES ('a'); INSERT INTO item (id) VALUES ('i'); INSERT INTO tag (id, listID) VALUES ('t', 'a'); INSERT INTO mark VALUES ('m', 'one', 'i', 't')"
                )
            }
            let sync = try await Linked.open(Moment(), database)
            #expect(try await sync.store.changes(limit: .max).map(\.change.id.name) == ["a:list", "i:item", "t:tag", "m:mark"])
        }
    }
#endif
