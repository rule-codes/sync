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

    @Suite struct `Sync.Batch SQLite Tests` {
        typealias Ledger = `Sync.Database.Ledger Tests`

        @Table("later") struct Later {
            let id: String
            var title: String
        }

        static let home = Sync.Laws.rules.home
        static let shared = Sync.Zone(name: "home", owner: .other("ben"))

        static func record(_ name: Sync.Record.Name, in zone: Sync.Zone, under parent: Sync.Record.Name? = nil, at second: Int64, title: String? = nil) -> Sync.Record {
            let moment = Time.Instant(secondsSinceUnixEpoch: second)
            let place = Sync.Record.Place(zone: zone, parent: parent, chosen: moment)
            let fields: [Sync.Field.Key: Sync.Field] = title.map { ["title": Sync.Field(.text($0), edited: moment)] } ?? [:]
            return Sync.Record(
                name: name,
                kind: Sync.Record.Kind(_unchecked: Home.kind(name)),
                place: place,
                fields: fields,
                version: Sync.Record.Version(bytes: [Byte](utf8: "\(second)"))
            )
        }

        static func later(_ home: Home) async throws -> Sync.Database {
            try await home.sync.database.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(script: #"CREATE TABLE "later" ("id" TEXT NOT NULL PRIMARY KEY, "title" TEXT NOT NULL) STRICT"#)
            }
            return try await Sync.Database(
                home.sync.database,
                tables: Schema.List.self,
                Later.self,
                privates: Schema.Note.self,
                home: Self.home,
                now: { home.moment.now }
            )
        }

        @Test func `a deleted zone takes the records that wait in it, and no others`() async throws {
            let home = try await Home()
            let elsewhere = Self.record("c:item", in: Self.shared, under: "z:list", at: 1)
            try await home.apply([Ledger.record("b:item", under: "a:list"), elsewhere])
            try await home.sync.store.apply(Sync.Batch(losses: [Self.home: .deleted]))
            try await home.apply([Ledger.record("a:list"), Self.record("z:list", in: Self.shared, at: 1)])
            #expect(Set(await home.records().keys) == ["a:list", "z:list", "c:item"])
        }

        @Test func `a reset zone sends the records that wait in it again, as new ones`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("b:item", under: "a:list", ["title": .text("one")]), Ledger.record("c:item", under: "a:list")])
            try await home.sync.store.apply(Sync.Batch(losses: [Self.home: .reset]))
            let pending = try await home.sync.store.changes(limit: .max)
            #expect(Set(pending.map(\.change.id.name)) == ["b:item", "c:item"])
            #expect(pending.map(\.revision).max() != pending.map(\.revision).min())
            for case .save(let record) in pending.map(\.change) { #expect(record.version == nil && record["listID"] == .text("a")) }
            try await home.apply([Ledger.record("a:list", at: 2)])
            #expect(try await home.texts("SELECT coalesce(title, '-') || listID FROM item ORDER BY id") == ["onea", "-a"])
            #expect(try await Set(home.sent()) == ["save b:item", "save c:item"])
        }

        @Test func `a record that waits unsent keeps its newer edit when the service sends the record again`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("b:item", under: "a:list", at: 5, ["title": .text("mine")])])
            try await home.sync.store.apply(Sync.Batch(losses: [Self.home: .reset]))
            try await home.apply([Ledger.record("b:item", under: "a:list", at: 2, ["title": .text("theirs")])])
            guard case .save(let sent)? = try await home.changes().first else { throw Sync.Unavailable(reason: "nothing is sent") }
            #expect(sent["title"] == .text("mine"))
            try await home.apply([Ledger.record("b:item", under: "a:list", at: 7, ["title": .text("newest")])])
            #expect(try await home.sent().isEmpty)
            try await home.apply([Ledger.record("a:list")])
            #expect(await home.records()["b:item"]?["title"] == .text("newest"))
        }

        @Test func `a row that comes to refer to a row not yet here is set aside with its children, and all come back with it`() async throws {
            let moment = Moment()
            let sync = try await Linked.open(moment)
            let mark = Ledger.record("m:mark", ["id": .text("m"), "itemID": .text("i"), "tagID": .text("t")])
            try await sync.apply([Ledger.record("i:item"), Ledger.record("t:tag"), mark, Ledger.record("r:remark", under: "m:mark", ["title": .text("kept")])])
            #expect(try await sync.records().count == 4)
            try await sync.apply([Ledger.record("m:mark", at: 2, ["id": .text("m"), "itemID": .text("i"), "tagID": .text("u")])])
            #expect(try await Set(sync.records().keys) == ["i:item", "t:tag"])
            #expect(try await sync.store.changes(limit: .max).isEmpty)
            try await sync.apply([Ledger.record("u:tag")])
            #expect(try await Set(sync.records().keys) == ["i:item", "t:tag", "u:tag", "m:mark", "r:remark"])
            #expect(try await sync.records()["r:remark"]?["title"] == .text("kept"))
            #expect(try await sync.store.changes(limit: .max).isEmpty)
        }

        @Test func `an unsent edit of a row that is set aside is still sent`() async throws {
            let moment = Moment()
            let sync = try await Linked.open(moment)
            let fields: [Sync.Field.Key: Sync.Value?] = ["id": .text("m"), "itemID": .text("i"), "tagID": .text("t")]
            try await sync.apply([Ledger.record("i:item"), Ledger.record("t:tag"), Ledger.record("m:mark", fields)])
            moment.set(3)
            try await sync.database.write(transaction: .opened) { db throws(ISO.`9075`.`3`.Error) in _ = try db.execute("UPDATE mark SET title = 'mine'") }
            try await sync.apply([Ledger.record("m:mark", at: 2, fields.merging(["tagID": .text("u")]) { $1 })])
            for _ in 0..<2 {
                guard case .save(let sent)? = try await sync.store.changes(limit: .max).first?.change else { throw Sync.Unavailable(reason: "nothing is sent") }
                #expect(sent["title"] == .text("mine") && sent["tagID"] == .text("u"))
                try await sync.apply([Ledger.record("u:tag")])
            }
            #expect(try await sync.records()["m:mark"]?["title"] == .text("mine"))
        }

        @Test func `an edit of a row that is set aside is sent after the edits made before it`() async throws {
            let moment = Moment()
            let sync = try await Linked.open(moment)
            let fields: [Sync.Field.Key: Sync.Value?] = ["id": .text("m"), "itemID": .text("i"), "tagID": .text("t")]
            try await sync.apply([Ledger.record("i:item"), Ledger.record("t:tag"), Ledger.record("m:mark", fields)])
            for statement: ISO.`9075`.`2`.Fragment in ["INSERT INTO list (id) VALUES ('z')", "UPDATE mark SET title = 'mine'"] {
                moment.set(3)
                try await sync.database.write(transaction: .opened) { db throws(ISO.`9075`.`3`.Error) in _ = try db.execute(statement) }
                #expect(try await !sync.store.changes(limit: .max).isEmpty)
            }
            try await sync.apply([Ledger.record("m:mark", at: 2, fields.merging(["tagID": .text("u")]) { $1 })])
            #expect(try await sync.store.changes(limit: .max).map(\.change.id.name) == ["z:list", "m:mark"])
        }

        @Test func `a child that a deletion would set free waits with its parent, and is still under it after`() async throws {
            let sync = try await Linked.open(Moment())
            let fields: [Sync.Field.Key: Sync.Value?] = ["id": .text("m"), "itemID": .text("i"), "tagID": .text("t")]
            let rows = [Ledger.record("t:tag"), Ledger.record("m:mark", fields), Ledger.record("p:pin", under: "m:mark")]
            try await sync.apply([Ledger.record("i:item")] + rows)
            try await sync.apply([Ledger.record("m:mark", at: 2, fields.merging(["tagID": .text("u")]) { $1 })])
            #expect(try await Set(sync.records().keys) == ["i:item", "t:tag"])
            try await sync.apply([Ledger.record("u:tag")])
            #expect(try await sync.records()["p:pin"]?["markID"] == .text("m"))
            let left = try await sync.database.read { db throws(ISO.`9075`.`3`.Error) in try Linked.Pin.all.fetch.all(db) }
            #expect(left == [Linked.Pin(id: "p", markID: "m")])
            try await sync.store.apply(Sync.Batch(changes: [.delete(Sync.Record.ID(name: "i:item", zone: Self.home))]))
            #expect(try await Set(sync.records().keys) == ["t:tag", "u:tag"])
            try await sync.apply([Ledger.record("i:item", at: 2)])
            let back = try await sync.database.read { db throws(ISO.`9075`.`3`.Error) in try Linked.Pin.all.fetch.all(db) }
            #expect(back == left)
        }

        @Test func `a deleted row sets aside the rows that need it, with their children`() async throws {
            let sync = try await Linked.open(Moment())
            let mark = Ledger.record("m:mark", ["id": .text("m"), "itemID": .text("i"), "tagID": .text("t")])
            try await sync.apply([Ledger.record("i:item"), Ledger.record("t:tag"), mark, Ledger.record("r:remark", under: "m:mark")])
            try await sync.store.apply(Sync.Batch(changes: [.delete(Sync.Record.ID(name: "i:item", zone: Self.home))]))
            #expect(try await Set(sync.records().keys) == ["t:tag"])
            try await sync.apply([Ledger.record("i:item", at: 2)])
            #expect(try await Set(sync.records().keys) == ["i:item", "t:tag", "m:mark", "r:remark"])
        }

        @Test func `a child placed later than its parent stays in its zone, until its own parent moves`() async throws {
            let home = try await Home()
            let other = Sync.Zone(name: "other")
            try await home.apply([Ledger.record("a:list"), Ledger.record("b:item", under: "a:list"), Self.record("c:part", in: other, under: "b:item", at: 9)])
            #expect(await home.records()["c:part"]?.place.zone == other)
            #expect(try await home.sent().isEmpty)
            try await home.apply([Self.record("a:list", in: Self.shared, at: 5)])
            #expect(Set(await home.records().values.map(\.place.zone)) == [Self.shared])
            #expect(try await Set(home.sent()) == ["delete c:part", "delete b:item", "save b:item", "save c:part"])
            for name: Sync.Record.Name in ["b:item", "c:part"] { #expect(await home.records()[name]?.version == nil) }
        }

        @Test func `a child that comes later into a zone its parent was deleted from follows the parent`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list")])
            try await home.run("DELETE FROM list", at: 2)
            try await home.apply([Self.record("a:list", in: Self.shared, at: 5)])
            try await home.apply([Ledger.record("b:item", under: "a:list", at: 9)])
            #expect(await home.records()["b:item"]?.place.zone == Self.shared)
        }

        @Test func `a share that is left takes its rows, and only the root of another account can be left`() async throws {
            let home = try await Home()
            let (root, child) = (Self.record("a:list", in: Self.shared, at: 1), Self.record("b:item", in: Self.shared, under: "a:list", at: 1))
            try await home.apply([root, child, Ledger.record("m:list")])
            try await home.sync.store.apply(Sync.Batch(shares: [Sync.Share(root: root.id, access: .write), Sync.Share(root: Sync.Record.ID(name: "z:list", zone: Self.shared), access: .read)]))
            for id in [child.id, Sync.Record.ID(name: "m:list", zone: Self.home), Sync.Record.ID(name: "z:list", zone: Self.shared)] {
                try await home.sync.store.apply(Sync.Batch(changes: [.leave(id)]))
                #expect(await home.records().count == 3)
            }
            #expect(try await home.sync.shares().map(\.root) == [root.id])
            try await home.sync.store.apply(Sync.Batch(changes: [.leave(Sync.Record.ID(name: "a:list", zone: Sync.Zone(name: "home", owner: .other("eve"))))]))
            #expect(await home.records().count == 3)
            try await home.sync.store.apply(Sync.Batch(changes: [.leave(root.id)]))
            #expect(Set(await home.records().keys) == ["m:list"])
            #expect(try await home.sent().isEmpty)
            #expect(try await home.sync.shares().isEmpty)
        }

        @Test func `a row the table refuses waits, and comes in once the service has one the table takes`() async throws {
            let home = try await Home()
            let sync = try await Self.later(home)
            try await sync.apply([Ledger.record("l:later")])
            #expect(try await sync.records().isEmpty)
            try await sync.apply([Ledger.record("l:later", at: 2, ["title": .text("one")])])
            #expect(try await sync.records()["l:later"]?["title"] == .text("one"))
            try await sync.apply([Ledger.record("l:later", at: 3, ["title": nil])])
            #expect(try await sync.records()["l:later"]?["title"] == .text("one"))
            try await sync.apply([Ledger.record("l:later", at: 4, ["title": .text("two")])])
            #expect(try await sync.records()["l:later"]?["title"] == .text("two"))
        }

        @Test func `a batch that does not fit on the disk is not taken in part`() async throws {
            let home = try await Home()
            try await home.sync.database.write { db throws(ISO.`9075`.`3`.Error) in _ = try db.fetchAll("PRAGMA main.max_page_count = 1") { _ in () } }
            let large = Ledger.record("b:list", ["title": .text(String(repeating: "a", count: 100_000))])
            let position = Sync.Position(bytes: [Byte](utf8: "7"))
            await #expect(throws: Sync.Unavailable.self) {
                try await home.sync.store.apply(Sync.Batch(changes: [.save(Ledger.record("a:list")), .save(large)], position: position))
            }
            #expect(await home.records().isEmpty)
            #expect(try await home.sync.store.position() == nil)
        }

        @Test func `a change to a kind the database no longer has waits until it has the kind again`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("t:tag", ["title": .text("one")])])
            let narrow = try await Sync.Database(home.sync.database, tables: Schema.List.self, privates: Schema.Note.self, home: Self.home, now: { home.moment.now })
            try await narrow.apply([Ledger.record("t:tag", at: 2, ["title": .text("two")])])
            #expect(try await narrow.records().isEmpty)
            #expect(try await narrow.store.changes(limit: .max).isEmpty)
            let again = try await Home(home.sync.database)
            #expect(await again.records()["t:tag"]?["title"] == .text("two"))
            #expect(try await again.sent().isEmpty)
        }

        @Test func `a deletion of a kind the database no longer has is taken`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("t:tag", ["title": .text("one")])])
            let narrow = try await Sync.Database(home.sync.database, tables: Schema.List.self, privates: Schema.Note.self, home: Self.home, now: { home.moment.now })
            try await narrow.store.apply(Sync.Batch(changes: [.delete(Sync.Record.ID(name: "t:tag", zone: Self.home))]))
            #expect(try await narrow.record(Sync.Record.ID(name: "t:tag", zone: Self.home)) == nil)
            #expect(try await narrow.store.changes(limit: .max).isEmpty)
        }

        @Test func `a known row served in another zone under an unknown parent keeps its place and its version`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list"), Ledger.record("b:item", under: "a:list")])
            try await home.apply([Self.record("b:item", in: Self.shared, under: "z:list", at: 2, title: "two")])
            let record = try #require(await home.records()["b:item"])
            #expect(record.place.zone == Self.home && record.place.parent == "a:list" && record["title"] == .text("two"))
            #expect(record.version == Sync.Record.Version(bytes: [Byte](utf8: "1")))
            try await home.apply([Self.record("z:list", in: Self.shared, at: 2)])
            #expect(await home.records()["b:item"]?.place.parent == "z:list")
        }

        @Test func `a record served in the zone its row left is deleted there`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list"), Self.record("s:list", in: Self.shared, at: 1), Ledger.record("b:item", under: "a:list")])
            try await home.run("UPDATE item SET listID = 's'", at: 5)
            try await home.accept()
            try await home.apply([Ledger.record("b:item", under: "a:list", at: 2)])
            #expect(try await Set(home.sent()) == ["delete b:item", "save b:item"])
            #expect(await home.records()["b:item"]?.place.zone == Self.shared)
        }

        @Test func `a lost zone takes its deletions and its shares, and leaves those of others`() async throws {
            let home = try await Home()
            let shared = Self.record("s:list", in: Self.shared, at: 1)
            try await home.apply([Ledger.record("a:list"), shared, Self.record("i:item", in: Self.shared, under: "s:list", at: 1)])
            try await home.sync.store.apply(Sync.Batch(shares: [Sync.Share(root: shared.id, access: .write)]))
            try await home.run("DELETE FROM list WHERE id = 'a'")
            try await home.run("DELETE FROM item")
            #expect(try await home.sent() == ["delete a:list", "delete i:item"])
            try await home.sync.store.apply(Sync.Batch(losses: [Self.home: .deleted]))
            #expect(try await home.sent() == ["delete i:item"])
            #expect(try await home.sync.shares().count == 1)
            try await home.sync.store.apply(Sync.Batch(losses: [Self.shared: .deleted]))
            #expect(try await home.sent().isEmpty)
            #expect(try await home.sync.shares().isEmpty)
            #expect(await home.records().isEmpty)
        }

        @Test func `a reset zone sends its records as new ones`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list"), Ledger.record("b:item", under: "a:list")])
            try await home.sync.store.apply(Sync.Batch(losses: [Self.home: .reset]))
            #expect(try await home.sent() == ["save a:list", "save b:item"])
            #expect(await home.records().values.allSatisfy { $0.version == nil })
        }

        @Test func `an older record of a row that was deleted and made again is passed over`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list", ["title": .text("one")])])
            try await home.run("DELETE FROM list", at: 2)
            #expect(try await home.sent() == ["delete a:list"])
            try await home.run("INSERT INTO list (id, title) VALUES ('a', 'two')", at: 3)
            try await home.apply([Ledger.record("a:list", at: 9, ["title": .text("late")])])
            #expect(await home.records()["a:list"]?["title"] == .text("two"))
            #expect(try await home.sent() == ["delete a:list", "save a:list"])
        }

        @Test func `an edit made in the zone a row left still reaches the row`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list"), Self.record("s:list", in: Self.shared, at: 1), Ledger.record("b:item", under: "a:list")])
            try await home.run("UPDATE item SET listID = 's'", at: 5)
            var served = Ledger.record("b:item", under: "a:list")
            served.set(.text("late"), for: "title", at: Time.Instant(secondsSinceUnixEpoch: 9))
            try await home.apply([served])
            let record = await home.records()["b:item"]
            #expect(record?["title"] == .text("late") && record?.place.zone == Self.shared)
            #expect(try await home.sent().count { $0 == "delete b:item" } == 1)
        }

        @Test func `a newer record ends the unsent edit it overrules, and an older one is answered with the row`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list", ["id": .text("a"), "title": .text("one")])])
            try await home.run("UPDATE list SET title = 'two'", at: 2)
            let newer = Ledger.record("a:list", at: 5, ["id": .text("a"), "title": .text("three")])
            try await home.apply([newer])
            #expect(try await home.sent().isEmpty)
            try await home.apply([Ledger.record("a:list", at: 3, ["id": .text("a"), "title": .text("old")])])
            #expect(try await home.sent() == ["save a:list"])
            #expect(await home.records()["a:list"]?["title"] == .text("three"))
        }

        @Test func `a child placed at the moment its parent moved stays in its zone`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list"), Ledger.record("b:item", under: "a:list", at: 5)])
            try await home.apply([Self.record("a:list", in: Self.shared, at: 5)])
            #expect(await home.records()["b:item"]?.place.zone == Self.home)
        }

        static func vacated() async throws -> Home {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list")])
            try await home.run("DELETE FROM list", at: 2)
            let changes = try await home.sync.store.changes(limit: .max)
            try await home.run("INSERT INTO list (id) VALUES ('a')", at: 2)
            for _ in 0..<2 { try await home.sync.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.reference(nil))) }) }
            try await home.apply([Self.record("a:list", in: Self.shared, at: 5)])
            return home
        }

        @Test func `the first child that follows out of a zone deletes the parent left there, and ends the following`() async throws {
            let home = try await Self.vacated()
            try await home.apply([Ledger.record("b:item", under: "a:list", at: 9)])
            #expect(await home.records()["b:item"]?.place.zone == Self.shared)
            #expect(try await Set(home.sent()).isSuperset(of: ["delete a:list", "delete b:item", "save b:item"]))
            try await home.accept()
            try await home.apply([Ledger.record("c:item", under: "a:list", at: 99)])
            #expect(await home.records()["c:item"]?.place.zone == Self.home)
        }

        @Test func `a deletion the service tells ends the one that waits here, and the following out of that zone`() async throws {
            let home = try await Self.vacated()
            try await home.sync.store.apply(Sync.Batch(changes: [.delete(Sync.Record.ID(name: "a:list", zone: Self.home))]))
            try await home.apply([Ledger.record("c:item", under: "a:list", at: 99)])
            #expect(await home.records()["c:item"]?.place.zone == Self.home)
            try await home.apply([Ledger.record("d:list")])
            try await home.run("DELETE FROM list WHERE id = 'd'", at: 2)
            #expect(try await home.sent().contains("delete d:list"))
            try await home.sync.store.apply(Sync.Batch(changes: [.delete(Sync.Record.ID(name: "d:list", zone: Self.home))]))
            #expect(try await !home.sent().contains("delete d:list"))
        }

        @Test func `a record made again has nothing of the one deleted before it`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list", ["title": .text("one"), "later": .text("kept")])])
            try await home.sync.store.apply(Sync.Batch(changes: [.delete(Sync.Record.ID(name: "a:list", zone: Self.home))]))
            try await home.apply([Ledger.record("a:list", at: 2)])
            let record = try #require(await home.records()["a:list"])
            #expect(record.fields["title"] == nil && record.fields["later"] == nil)
        }

        @Test func `a shared row that moves under a parent in another zone ends its share`() async throws {
            let home = try await Home()
            let item = Ledger.record("i:item")
            try await home.apply([item, Self.record("s:list", in: Self.shared, at: 1)])
            try await home.sync.store.apply(Sync.Batch(shares: [Sync.Share(root: item.id, access: .write)]))
            try await home.run("UPDATE item SET listID = 's'", at: 2)
            #expect(try await home.sent() == ["delete i:item", "save i:item"])
            #expect(try await home.sync.shares().isEmpty)
        }

        @Test func `a child set free by a deletion the service tells is sent with no parent`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list"), Ledger.record("t:tag", under: "a:list")])
            try await home.sync.store.apply(Sync.Batch(changes: [.delete(Sync.Record.ID(name: "a:list", zone: Self.home))]))
            #expect(try await home.sent() == ["save t:tag"])
            #expect(await home.records()["t:tag"]?.place.parent == nil)
        }

        @Test func `a row deleted twice is deleted once at the service`() async throws {
            let home = try await Home()
            try await home.apply([Ledger.record("a:list")])
            for moment: Int64 in [2, 3] {
                try await home.run("DELETE FROM list", at: moment)
                #expect(try await home.sent() == ["delete a:list"])
                try await home.run("INSERT INTO list (id) VALUES ('a')", at: moment)
                #expect(try await home.sent() == ["delete a:list", "save a:list"])
            }
        }

        @Test func `an asset that waits is given as it came, read or not`() async throws {
            let home = try await Home()
            let (new, old) = ([Byte](utf8: "new"), [Byte](utf8: "old"))
            let unread = Sync.Asset(digest: Sync.Asset(new).digest, content: .unread(last: old))
            for asset in [Sync.Asset(new), unread] {
                try await home.apply([Ledger.record("b:item", under: "a:list", ["image": .asset(asset)])])
                for _ in 0..<2 { try await home.sync.store.apply(Sync.Batch(losses: [Self.home: .reset])) }
                guard case .save(let sent)? = try await home.changes().first, case .asset(let found)? = sent["image"] else { throw Sync.Unavailable(reason: "no asset is sent") }
                #expect(found.digest == asset.digest && found.content == asset.content)
                try await home.sync.store.apply(Sync.Batch(losses: [Self.home: .deleted]))
            }
        }
    }
#endif
