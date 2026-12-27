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

    @Suite struct `Sync.Outcome SQLite Tests` {
        typealias Ledger = `Sync.Database.Ledger Tests`
        typealias Batch = `Sync.Batch SQLite Tests`

        @Table("choice") struct Choice {
            let id: String
            var listID: String?
        }

        static func waiting() async throws -> (home: Home, pending: Sync.Pending) {
            let home = try await Home()
            try await home.apply([Ledger.record("b:item", under: "a:list", ["title": .text("one")])])
            try await home.sync.store.apply(Sync.Batch(losses: [Batch.home: .reset]))
            return (home, try #require(try await home.sync.store.changes(limit: .max).first))
        }

        static func choosing(_ column: String, _ rows: String) async throws -> Sync.Database {
            let database = try SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(script: Schema.tables + #"CREATE TABLE "choice" ("id" TEXT NOT NULL PRIMARY KEY, "listID" TEXT \#(column)) STRICT;"# + rows)
            }
            return try await Sync.Database(
                database,
                tables: Schema.List.self,
                Choice.self,
                privates: Schema.Note.self,
                home: Batch.home,
                now: { Time.Instant(secondsSinceUnixEpoch: 1) }
            )
        }

        static func refuse(_ sync: Sync.Database) async throws -> [Sync.Record.Name: Sync.Record] {
            let changes = try await sync.store.changes(limit: .max).filter { $0.change.id.name == "c:choice" }
            #expect(changes.count == 1)
            try await sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.reference(nil))) })
            return try await sync.records()
        }

        @Test func `an answer to a record that moved to another zone since says nothing of the new one`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list"), Batch.record("s:list", in: Batch.shared, at: 1)])
            try await home.run("INSERT INTO item (id, listID) VALUES ('b', 'a')", at: 2)
            let changes = try await home.sync.store.changes(limit: .max)
            try await home.run("UPDATE item SET listID = 's'", at: 3)
            let before = try await home.sent()
            try await home.sync.store.settle(changes.map { Sync.Outcome($0, answer: .accepted(Sync.Record.Version(bytes: [Byte](utf8: "1")))) })
            #expect(try await home.sent() == before && before.contains("save b:item"))
            #expect(await home.records()["b:item"]?.version == nil)
        }

        @Test func `a version is kept as the service gave it, and lost where the service has no such record`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id, title) VALUES ('a', 'one')")
            for refusal: Sync.Outcome.Refusal in [.record, .zone, .rejected] {
                try await home.accept()
                #expect(await home.records()["a:list"]?.version == Sync.Record.Version(bytes: [Byte](utf8: "1")))
                try await home.run("UPDATE list SET title = title || 'x'", at: 2)
                let changes = try await home.sync.store.changes(limit: .max)
                #expect(changes.count == 1)
                try await home.sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(refusal)) })
                #expect(await home.records()["a:list"]?.version == nil)
            }
        }

        @Test func `a child the service knows is deleted there too when its parent is refused`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list"), Ledger.record("b:item", under: "a:list")])
            try await home.run("UPDATE item SET title = 'two'", at: 2)
            try await home.run("INSERT INTO item (id, listID) VALUES ('c', 'a')", at: 2)
            let changes = try await home.sync.store.changes(limit: .max)
            try await home.sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.reference(nil))) })
            #expect(Set(await home.records().keys) == ["a:list"])
            #expect(try await home.sent() == ["delete b:item"])
        }

        @Test func `a row an answer moves under a root shared to read cannot be written any more`() async throws {
            let home = try await Home()
            let root = Batch.record("s:list", in: Batch.shared, at: 1)
            try await home.sync.store.apply(
                Sync.Batch(changes: [.save(Ledger.record("b:item")), .save(Ledger.record("c:part", under: "b:item")), .save(root)], shares: [Sync.Share(root: root.id, access: .read)])
            )
            try await home.run("UPDATE item SET title = 'mine'", at: 2)
            let changes = try await home.sync.store.changes(limit: .max)
            let served = Batch.record("b:item", in: Batch.shared, under: "s:list", at: 3)
            try await home.sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.changed(served))) })
            #expect(await home.records()["b:item"]?.place.parent == "s:list")
            await #expect(throws: ISO.`9075`.`3`.Error.self) { try await home.run("UPDATE part SET title = 'again'", at: 4) }
        }

        @Test func `a change refused for a newer record merges with it`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list", ["title": .text("one")])])
            try await home.run("UPDATE list SET done = 1", at: 2)
            let changes = try await home.sync.store.changes(limit: .max)
            let served = Ledger.record("a:list", at: 3, ["title": .text("two")])
            try await home.sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.changed(served))) })
            let record = try #require(await home.records()["a:list"])
            #expect(record["title"] == .text("two") && record["done"] == .boolean(true) && record.version == served.version)
            #expect(try await home.sent() == ["save a:list"])
        }

        @Test func `a newer record under a parent that is not here waits for the parent`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list"), Ledger.record("b:item", under: "a:list")])
            try await home.run("UPDATE item SET title = 'mine'", at: 2)
            let changes = try await home.sync.store.changes(limit: .max)
            let served = Ledger.record("b:item", under: "z:list", at: 3)
            try await home.sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.changed(served))) })
            #expect(await home.records()["b:item"]?.place.parent == "a:list")
            try await home.apply([Ledger.record("z:list", at: 3)])
            #expect(await home.records()["b:item"]?.place.parent == "z:list")
            #expect(await home.records()["b:item"]?["title"] == .text("mine"))
        }

        @Test func `a refused write goes back to a record whose parent is not here once the parent comes`() async throws {
            let home = try await Home()
            try await home.apply([Batch.record("a:list", in: Batch.shared, at: 1), Batch.record("b:item", in: Batch.shared, under: "a:list", at: 1)])
            try await home.run("UPDATE item SET title = 'mine'", at: 2)
            let changes = try await home.sync.store.changes(limit: .max)
            let served = Batch.record("b:item", in: Batch.shared, under: "z:list", at: 3, title: "theirs")
            try await home.sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.permission(served))) })
            #expect(Set(await home.records().keys) == ["a:list"])
            #expect(try await home.sent().isEmpty)
            try await home.apply([Batch.record("z:list", in: Batch.shared, at: 3)])
            #expect(await home.records()["b:item"]?["title"] == .text("theirs"))
        }

        @Test func `a deletion refused with its batch is given again, and one refused for good brings the record back`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list", ["title": .text("one")])])
            try await home.run("DELETE FROM list", at: 2)
            let changes = try await home.sync.store.changes(limit: .max)
            try await home.sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.batch)) })
            #expect(try await home.sent() == ["delete a:list"])
            let served = Ledger.record("a:list", ["title": .text("one")])
            try await home.sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.reference(served))) })
            #expect(try await home.sent().isEmpty)
            #expect(await home.records()["a:list"]?["title"] == .text("one"))
        }

        @Test func `a record that waits is settled when the service takes it, and keeps the version`() async throws {
            let (home, pending) = try await Self.waiting()
            let version = Sync.Record.Version(bytes: [Byte](utf8: "8"))
            try await home.sync.store.settle([Sync.Outcome(pending, answer: .accepted(version))])
            #expect(try await home.sent().isEmpty)
            try await home.apply([Ledger.record("a:list")])
            #expect(await home.records()["b:item"]?.version == version)
            #expect(try await home.sent().isEmpty)
        }

        @Test func `an answer to an older send of a record that waits leaves the newer one unsent`() async throws {
            for answer: Sync.Outcome.Answer in [.accepted(nil), .refused(.rejected)] {
                let (home, pending) = try await Self.waiting()
                try await home.sync.store.apply(Sync.Batch(losses: [Batch.home: .reset]))
                try await home.sync.store.settle([Sync.Outcome(pending, answer: answer)])
                #expect(try await home.sent() == ["save b:item"])
            }
        }

        @Test(arguments: [Sync.Outcome.Refusal.batch, .record, .zone])
        func `a record that waits is given again after a refusal that can pass`(refusal: Sync.Outcome.Refusal) async throws {
            let (home, pending) = try await Self.waiting()
            try await home.sync.store.settle([Sync.Outcome(pending, answer: .refused(refusal))])
            #expect(try await home.sync.store.changes(limit: .max) == [pending])
        }

        @Test func `a record that waits and is unknown to the service loses its version`() async throws {
            let (home, pending) = try await Self.waiting()
            try await home.sync.store.apply(Sync.Batch(losses: [Batch.home: .reset]))
            try await home.sync.store.settle([Sync.Outcome(pending, answer: .accepted(Sync.Record.Version(bytes: [Byte](utf8: "8"))))])
            let again = try await home.sync.store.changes(limit: .max)
            guard case .save(let kept)? = again.first?.change else { throw Sync.Unavailable(reason: "nothing is sent") }
            #expect(kept.version != nil)
            try await home.sync.store.settle(again.map { Sync.Outcome($0, answer: .refused(.record)) })
            guard case .save(let lost)? = try await home.changes().first else { throw Sync.Unavailable(reason: "nothing is sent") }
            #expect(lost.version == nil)
        }

        @Test(arguments: [Sync.Outcome.Refusal.permission(nil), .reference(nil)])
        func `a record that waits is dropped when the service refuses its place`(refusal: Sync.Outcome.Refusal) async throws {
            let (home, pending) = try await Self.waiting()
            try await home.sync.store.settle([Sync.Outcome(pending, answer: .refused(refusal))])
            #expect(try await home.sent().isEmpty)
            try await home.apply([Ledger.record("a:list")])
            #expect(Set(await home.records().keys) == ["a:list"])
        }

        @Test func `a record that waits and is rejected is kept and not sent`() async throws {
            let (home, pending) = try await Self.waiting()
            try await home.sync.store.settle([Sync.Outcome(pending, answer: .refused(.rejected))])
            #expect(try await home.sent().isEmpty)
            try await home.apply([Ledger.record("a:list")])
            #expect(Set(await home.records().keys) == ["a:list", "b:item"])
        }

        @Test func `a record that waits takes the newer one of the service`() async throws {
            let (home, pending) = try await Self.waiting()
            let served = Ledger.record("b:item", under: "a:list", at: 4, ["title": .text("newer")])
            try await home.sync.store.settle([Sync.Outcome(pending, answer: .refused(.changed(served)))])
            #expect(try await home.sent().isEmpty)
            try await home.apply([Ledger.record("a:list")])
            #expect(await home.records()["b:item"]?["title"] == .text("newer"))
        }

        @Test func `an answer to a record that is gone changes nothing`() async throws {
            let home = try await Home()
            let pending = Sync.Pending(.save(Ledger.record("b:item", under: "a:list")), revision: 1)
            try await home.sync.store.settle([Sync.Outcome(pending, answer: .accepted(nil))])
            try await home.apply([Ledger.record("a:list")])
            #expect(Set(await home.records().keys) == ["a:list"])
        }

        @Test func `a child whose column has no default is left without a parent`() async throws {
            let sync = try await Self.choosing(#"REFERENCES "list"("id") ON DELETE SET DEFAULT"#, "INSERT INTO list (id) VALUES ('a'); INSERT INTO choice VALUES ('c', 'a')")
            let record = try await Self.refuse(sync)["c:choice"]
            #expect(record != nil && record?.place.parent == nil)
        }

        @Test func `a child that can be under no other parent is deleted`() async throws {
            let needed = #"NOT NULL REFERENCES "list"("id") ON DELETE SET NULL"#
            let missing = #"NOT NULL DEFAULT 'first' REFERENCES "list"("id") ON DELETE SET DEFAULT"#
            for (column, parent) in [(needed, "a"), (missing, "a"), (missing, "first")] {
                let sync = try await Self.choosing(column, "INSERT INTO list (id) VALUES ('\(parent)'); INSERT INTO choice VALUES ('c', '\(parent)')")
                #expect(try await Set(Self.refuse(sync).keys.map(\.underlying)) == ["\(parent):list"])
            }
        }

        @Test func `a refused write goes back to a record that refers to a row not yet here once that row comes`() async throws {
            let moment = Moment()
            let sync = try await Linked.open(moment)
            let fields: [Sync.Field.Key: Sync.Value?] = ["id": .text("m"), "title": .text("theirs"), "itemID": .text("i"), "tagID": .text("t")]
            try await sync.apply([Ledger.record("i:item"), Ledger.record("t:tag"), Ledger.record("m:mark", fields)])
            moment.set(2)
            try await sync.database.write(transaction: .opened) { db throws(ISO.`9075`.`3`.Error) in _ = try db.execute("UPDATE mark SET title = 'mine'") }
            let served = Ledger.record("m:mark", at: 3, fields.merging(["tagID": .text("u")]) { $1 })
            let changes = try await sync.store.changes(limit: .max)
            try await sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.permission(served))) })
            #expect(try await Set(sync.records().keys) == ["i:item", "t:tag"])
            try await sync.apply([Ledger.record("u:tag")])
            #expect(try await sync.records()["m:mark"]?["title"] == .text("theirs"))
            #expect(try await sync.store.changes(limit: .max).isEmpty)
        }
    }
#endif
