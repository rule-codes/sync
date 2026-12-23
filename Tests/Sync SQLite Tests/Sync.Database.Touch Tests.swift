#if SQLite
    import ISO_9075
    import ISO_9075_Call_Level_Interface
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync
    import Sync_SQLite
    import Sync_Test_Support
    import Testing

    @Suite struct `Sync.Database.Touch Tests` {
        @Test func `an insert, an update and a delete are each sent once`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id, title) VALUES ('a', 'one')")
            #expect(try await home.sent() == ["save a:list"])
            try await home.accept()
            #expect(try await home.sent().isEmpty)
            try await home.run("UPDATE list SET title = 'two'", at: 2)
            #expect(try await home.sent() == ["save a:list"])
            try await home.accept()
            try await home.run("DELETE FROM list")
            #expect(try await home.sent() == ["delete a:list"])
            try await home.accept()
            #expect(try await home.sent().isEmpty)
        }

        @Test func `only the columns that changed get a new time`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id, title, image) VALUES ('a', 'one', x'01')", at: 1)
            try await home.run("UPDATE list SET title = 'two', image = x'01'", at: 5)
            let record = try #require(try await home.sync.records()["a:list"])
            #expect(record.fields["title"]?.edited.seconds == 5)
            #expect(record.fields["image"]?.edited.seconds == 1)
        }

        @Test func `an update that changes nothing sends nothing`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id, title) VALUES ('a', 'one')")
            try await home.accept()
            try await home.run("UPDATE list SET title = title")
            #expect(try await home.sent().isEmpty)
        }

        @Test func `an edit made by a clock that went back still wins over the edit before it`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id, title) VALUES ('a', 'one')", at: 9)
            try await home.run("UPDATE list SET title = 'two'", at: 3)
            let title = try #require(try await home.sync.records()["a:list"]?.fields["title"])
            #expect(title.value == .text("two") && title.edited > Time.Instant(secondsSinceUnixEpoch: 9))
        }

        @Test func `a rolled-back write queues nothing, and a savepoint only what was kept`() async throws {
            let home = try await Home()
            try await home.sync.database.write(transaction: .opened) { db throws(ISO.`9075`.Error) in
                try db.execute(script: "INSERT INTO list (id) VALUES ('a'); SAVEPOINT one; INSERT INTO list (id) VALUES ('b'); ROLLBACK TO one; RELEASE one")
            }
            #expect(try await home.sent() == ["save a:list"])
            await #expect(throws: (any Swift.Error).self) {
                try await home.sync.database.write(transaction: .opened) { db throws(ISO.`9075`.Error) in
                    _ = try db.execute("DELETE FROM list")
                    throw .execution("stop")
                }
            }
            #expect(try await home.sent() == ["save a:list"])
        }

        @Test func `a row deleted and inserted again is saved, in one write and in two`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id, title) VALUES ('a', 'one')")
            try await home.accept()
            try await home.sync.database.write(transaction: .opened) { db throws(ISO.`9075`.Error) in
                try db.execute(script: "DELETE FROM list; INSERT INTO list (id, title) VALUES ('a', 'two')")
            }
            #expect(try await home.sent() == ["save a:list"])
            try await home.accept()
            try await home.run("DELETE FROM list")
            #expect(try await home.sent() == ["delete a:list"])
            try await home.run("INSERT INTO list (id, title) VALUES ('a', 'three')")
            #expect(try await home.sent() == ["delete a:list", "save a:list"])
        }

        @Test func `a replaced row is saved, and the children it takes with it are deleted`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id, title) VALUES ('a', 'one')")
            try await home.run("INSERT INTO item (id, listID) VALUES ('b', 'a')")
            try await home.accept()
            try await home.run("INSERT OR REPLACE INTO list (id, title) VALUES ('a', 'two')")
            #expect(try await home.sent() == ["save a:list", "delete b:item"])
        }

        @Test func `a renamed key deletes the old record, saves the new one and keeps its children`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id, title) VALUES ('a', 'one')")
            try await home.run("INSERT INTO item (id, listID) VALUES ('b', 'a')")
            try await home.accept()
            try await home.run("UPDATE list SET id = 'c'", at: 2)
            #expect(try await home.sent() == ["save c:list", "save b:item", "delete a:list"])
            #expect(try await home.sync.records()["b:item"]?.place.parent == "c:list")
        }

        @Test(arguments: ["_a", "é", String(repeating: "a", count: 251)])
        func `a key that no service can name is refused`(key: String) async throws {
            let home = try await Home()
            let error = await #expect(throws: ISO.`9075`.Error.self) { try await home.run("INSERT INTO list (id) VALUES (\(.text(key)))") }
            #expect("\(try #require(error))".contains(Sync.Database.Abort.name.rawValue))
        }

        @Test func `a trigger of the app can stand aside while the store applies`() async throws {
            let home = try await Home()
            try await home.run("CREATE TABLE log (title TEXT)")
            try await home.run(
                "CREATE TEMP TRIGGER keep AFTER INSERT ON main.list WHEN NOT \(Sync.Database.Applying()().fragment) BEGIN INSERT INTO log VALUES (NEW.title); END"
            )
            try await home.run("INSERT INTO list (id, title) VALUES ('a', 'mine')")
            let place = Sync.Record.Place(zone: Sync.Laws.rules.home, chosen: home.moment.now)
            let served = Sync.Record(name: "b:list", kind: "list", place: place, fields: ["title": Sync.Field(.text("served"), edited: home.moment.now)])
            try await home.sync.store.apply(Sync.Batch(changes: [.save(served)]))
            #expect(try await home.texts("SELECT title FROM list ORDER BY id") == ["mine", "served"])
            #expect(try await home.texts("SELECT title FROM log") == ["mine"])
        }

        @Test func `each commit of an edit is told to who waits for it`() async throws {
            let home = try await Home()
            var edits = home.sync.edits.makeAsyncIterator()
            try await home.run("INSERT INTO list (id) VALUES ('a')")
            #expect(await edits.next() != nil)
        }
    }
#endif
