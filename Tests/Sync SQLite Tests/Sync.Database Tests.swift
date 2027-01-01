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
    import Standard_Library_Extensions_Test_Support
    import Testing

    import Foundation
    import Path
    import Synchronization

    @Suite struct `Sync.Database Tests` {
        static func inside<Value>(_ body: (String) async throws -> Value) async throws -> Value {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)").path
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: folder) }
            return try await body(folder)
        }

        static func open(_ folder: String, _ timeout: Duration? = nil) throws -> SQLite.Database {
            var configuration = SQLite.Configuration()
            configuration.busyTimeout = timeout
            configuration.prepare { db throws(ISO.`9075`.`3`.Error) in try Sync.Database.attach(db) }
            return try SQLite.Database(path: Path::Path(validating: folder + "/app.sqlite"), configuration: configuration)
        }

        @Test func `the store of a file is a file beside it, and an unsent change survives a restart`() async throws {
            try await Self.inside { folder in
                let home = try await Home(Self.open(folder))
                try await home.run("INSERT INTO list (id, title) VALUES ('a', 'one')")
                home.sync.database.close()
                #expect(FileManager.default.fileExists(atPath: folder + "/.app.sqlite.sync"))
                let again = try await Home(Self.open(folder))
                #expect(try await again.sent() == ["save a:list"])
                again.sync.database.close()
            }
        }

        @Test func `the log of the attached file is there before a connection that only reads opens it`() async throws {
            try await Self.inside { folder in
                // SAFETY: a preparation is a synchronous call, which cannot wait for an actor; the lock is held for one append.
                let logs = Mutex<[Bool]>([])
                var configuration = SQLite.Configuration()
                configuration.prepare { db throws(ISO.`9075`.`3`.Error) in
                    try Sync.Database.attach(db)
                    logs.withLock { $0.append(FileManager.default.fileExists(atPath: folder + "/.app.sqlite.sync-wal")) }
                }
                let database = try SQLite.Database(path: Path::Path(validating: folder + "/app.sqlite"), configuration: configuration)
                #expect(logs.withLock { $0.first } == true)
                database.close()
            }
        }

        @Test func `a store in memory makes no file`() async throws {
            let home = try await Home()
            try await home.run("INSERT INTO list (id) VALUES ('a')")
            #expect(try await home.sent().count == 1)
            #expect(try await home.texts("SELECT file FROM pragma_database_list WHERE name IN ('main', 'sync')") == ["", ""])
        }

        @Test func `two processes write the same files, and each waits for the other`() async throws {
            try await Self.inside { folder in
                let (one, two) = (try await Home(Self.open(folder)), try await Home(Self.open(folder)))
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for (home, name) in [(one, "one"), (two, "two")] {
                        group.addTask {
                            for index in 0..<50 {
                                try await home.run("INSERT INTO list (id) VALUES (\(.text("\(name)\(index)")))")
                                _ = try await home.sync.store.changes(limit: 1)
                            }
                        }
                    }
                    try await group.waitForAll()
                }
                #expect(try await one.sent().count == 100)
                #expect(try await two.sent().count == 100)
                for home in [one, two] { home.sync.database.close() }
            }
        }

        @Test func `a commit that reached one of the two files is repaired at the next start`() async throws {
            let home = try await Home()
            try await home.sync.store.apply(
                Sync.Batch(changes: [.save(`Sync.Database.Ledger Tests`.record("a:list"))], position: Sync.Position(bytes: [Byte](utf8: "7")))
            )
            try await home.run("DROP TRIGGER sync_delete_list")
            try await home.run("DROP TRIGGER sync_insert_list")
            try await home.run("DELETE FROM list")
            try await home.run("INSERT INTO list (id) VALUES ('b')")
            let again = try await Home(home.sync.database)
            #expect(try await again.sync.store.position() == nil)
            #expect(try await again.sent() == ["save b:list"])
            #expect(Set(await again.records().keys) == ["b:list"])
        }

        @Test func `a write made while the store was closed is taken at the start, and a deletion is no loss`() async throws {
            let home = try await Home()
            let position = Sync.Position(bytes: [Byte](utf8: "7"))
            try await home.sync.store.apply(Sync.Batch(changes: [.save(`Sync.Database.Ledger Tests`.record("a:list"))], position: position))
            try await home.run("DELETE FROM list")
            let again = try await Home(home.sync.database)
            #expect(try await again.sent() == ["delete a:list"])
            #expect(try await again.sync.store.position() == position)
        }

        @Test func `a record that waited comes in at the start when its parent was written without the store`() async throws {
            let home = try await Home()
            try await home.apply([`Sync.Database.Ledger Tests`.record("b:item", under: "a:list")])
            try await home.run("DROP TRIGGER sync_insert_list")
            try await home.run("INSERT INTO list (id) VALUES ('a')")
            let again = try await Home(home.sync.database)
            #expect(Set(await again.records().keys) == ["a:list", "b:item"])
        }

        @Test func `a record that comes in at the start under a root shared to read cannot be written`() async throws {
            typealias Batch = `Sync.Batch SQLite Tests`
            let home = try await Home()
            let narrow = try await Sync.Database(home.sync.database, tables: Schema.List.self, privates: Schema.Note.self, home: Batch.home, now: { home.moment.now })
            let root = Batch.record("a:list", in: Batch.shared, at: 1)
            let (child, below) = (Batch.record("b:item", in: Batch.shared, under: "a:list", at: 1), Batch.record("c:part", in: Batch.shared, under: "b:item", at: 1))
            try await narrow.store.apply(Sync.Batch(changes: [.save(root), .save(child), .save(below)], shares: [Sync.Share(root: root.id, access: .read)]))
            let again = try await Home(home.sync.database)
            #expect(await again.records()["c:part"] != nil)
            let error = await #expect(throws: ISO.`9075`.`3`.Error.self) { try await again.run("UPDATE part SET title = 'mine'") }
            #expect("\(try #require(error))".contains(Sync.Database.Abort.permission.rawValue))
        }

        @Test(arguments: ["sync_now", "sync_applying"])
        func `a function of the store takes no argument, and no index can rest on it`(name: String) async throws {
            let home = try await Home()
            await #expect(throws: ISO.`9075`.`3`.Error.self) { try await home.texts("SELECT \(quote: name)(1)") }
            await #expect(throws: ISO.`9075`.`3`.Error.self) { try await home.run("CREATE INDEX main.moment ON list (\(quote: name)())") }
            #expect(try await home.texts("SELECT \(quote: name)()").count == 1)
        }

        @Test func `every connection reads a row beside what the store knows of it`() async throws {
            try await Self.inside { folder in
                let service = Sync.Service()
                let home = try await Home(Self.open(folder))
                let device = home.device(service, "ada")
                try await home.run("INSERT INTO list (id, title) VALUES ('a', 'one'), ('b', 'two')")
                try await device.sync()
                _ = try await device.sharing.share(try #require(await home.records()["a:list"]).id, access: .read)
                try await device.sync()
                let titles = try await home.sync.database.read { db throws(ISO.`9075`.`3`.Error) in
                    try Schema.List.join(Sync.Database.Metadata.all) { $1.name.eq(Sync.Database.name(of: $0)) }.where { $1.isShared }.select { list, _ in list.title }.fetch.all(db)
                }
                #expect(titles == ["one"])
                home.sync.database.close()
            }
        }

        @Test(.hang) @MainActor func `a query that follows what is shared answers again when a share is made`() async throws {
            let home = try await Home()
            let device = home.device(Sync.Service(), "ada")
            try await home.run("INSERT INTO list (id, title) VALUES ('a', 'one'), ('b', 'two')")
            try await device.sync()
            let shared = try await home.sync.database.observe { db throws(ISO.`9075`.`3`.Error) in
                try Sync.Database.Metadata.where { $0.isShared }.select { $0.name }.fetch.all(db)
            }
            var answers = shared.makeAsyncIterator()
            #expect(try await answers.next() == [])
            _ = try await device.sharing.share(try #require(await home.records()["a:list"]).id, access: .read)
            try await device.sync()
            #expect(try await answers.next() == ["a:list"])
        }

        @Test func `a generated column is not sent, and follows what is received`() async throws {
            let database = try SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(
                    script: Schema.tables
                        + #"CREATE TABLE "loud" ("id" TEXT NOT NULL PRIMARY KEY, "title" TEXT, "upper" TEXT AS (upper("title"))) STRICT; INSERT INTO loud (id, title) VALUES ('a', 'one')"#
                )
            }
            let sync = try await Sync.Database(
                database,
                tables: Schema.List.self,
                Loud.self,
                privates: Schema.Note.self,
                home: Sync.Laws.rules.home,
                now: { Time.Instant(secondsSinceUnixEpoch: 1) }
            )
            let sent = try #require(try await sync.records()["a:loud"])
            #expect(sent["title"] == .text("one") && sent.fields["upper"] == nil)
            try await sync.store.apply(Sync.Batch(changes: [.save(`Sync.Database.Ledger Tests`.record("a:loud", at: 2, ["title": .text("two")]))]))
            let row = try await database.read { db throws(ISO.`9075`.`3`.Error) in try Loud.all.fetch.one(db) }
            #expect(row?.upper == "TWO")
        }

        @Table("loud") struct Loud {
            let id: String
            var title: String?
            @Column(generated: .virtual)
            let upper: String?
        }

        @Test func `a default scope of the app hides no row from the store`() async throws {
            let database = try SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(
                    script: Schema.tables
                        + #"CREATE TABLE "scoped" ("id" TEXT NOT NULL PRIMARY KEY, "title" TEXT, "isDeleted" INTEGER NOT NULL DEFAULT 0) STRICT; INSERT INTO scoped VALUES ('a', 'one', 1)"#
                )
            }
            let sync = try await Sync.Database(
                database,
                tables: Schema.List.self,
                Scoped.self,
                privates: Schema.Note.self,
                home: Sync.Laws.rules.home,
                now: { Time.Instant(secondsSinceUnixEpoch: 1) }
            )
            #expect(try await sync.records()["a:scoped"]?["title"] == .text("one"))
            let served = `Sync.Database.Ledger Tests`.record("a:scoped", at: 2, ["title": .text("two")])
            try await sync.store.apply(Sync.Batch(changes: [.save(served)]))
            #expect(try await sync.records()["a:scoped"]?["title"] == .text("two"))
            try await sync.store.apply(Sync.Batch(losses: [Sync.Laws.rules.home: .deleted]))
            #expect(try await sync.records().isEmpty)
        }

        @Table("scoped") struct Scoped {
            let id: String
            var title: String?
            var isDeleted: Bool

            static var all: SQL.Where<Self> { unscoped.where { !$0.isDeleted } }
        }

        @Test func `only a root the service has can be shared, by the rules of the tables`() async throws {
            let home = try await Home()
            let device = home.device(Sync.Service(), "ada")
            try await home.run("INSERT INTO list (id) VALUES ('a')")
            try await home.run("INSERT INTO item (id, listID) VALUES ('b', 'a')")
            try await home.run("INSERT INTO note (id, listID) VALUES ('n', 'a')")
            let sharing = device.sharing.obeying(home.sync.rules) { id in
                do throws(Sync.Unavailable) {
                    return try await home.sync.record(id)
                } catch {
                    Issue.record("the store could not be read")
                    return nil
                }
            }
            func id(_ name: Sync.Record.Name) -> Sync.Record.ID { Sync.Record.ID(name: name, zone: home.sync.rules.home) }
            await #expect(throws: Sync.Sharing.Refusal.unsent) { try await sharing.share(id("a:list"), access: .read) }
            try await device.sync()
            await #expect(throws: Sync.Sharing.Refusal.child) { try await sharing.share(id("b:item"), access: .read) }
            await #expect(throws: Sync.Sharing.Refusal.kept) { try await sharing.share(id("n:note"), access: .read) }
            await #expect(throws: Sync.Sharing.Refusal.unknown) { try await sharing.share(id("z:list"), access: .read) }
            _ = try await sharing.share(id("a:list"), access: .read)
            try await sharing.end(id("a:list"))
            await #expect(throws: Sync.Sharing.Refusal.unshared) { try await device.sharing.end(id("a:list")) }
        }

        @Test func `a record is named by its key and its table`() {
            #expect(Sync.Database.name(of: Schema.List(id: "a")) == "a:list")
        }
    }
#endif
