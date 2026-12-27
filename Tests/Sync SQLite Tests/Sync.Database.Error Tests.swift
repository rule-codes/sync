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

    import Foundation
    import Path

    @Suite struct `Sync.Database.Error Tests` {
        @Table("a:b") struct Colon {
            let id: String
        }

        @Table("one") struct One {
            let id: String
            var twoID: String?
        }

        @Table("two") struct Two {
            let id: String
            var oneID: String?
        }

        static func failure<each Row: SQL.Keyed.Table & SendableMetatype>(_ script: String, _ tables: repeat (each Row).Type) async throws -> Sync.Database.Error?
        where repeat (each Row).PrimaryKey.QueryOutput: Sync.Identifier, repeat (each Row).Definition.Primary: SQL.Columns.Writable {
            let database = try SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in try db.execute(script: script) }
            return await failure(of: database, repeat each tables)
        }

        static func failure<each Row: SQL.Keyed.Table & SendableMetatype>(of database: SQLite.Database, _ tables: repeat (each Row).Type) async -> Sync.Database.Error?
        where repeat (each Row).PrimaryKey.QueryOutput: Sync.Identifier, repeat (each Row).Definition.Primary: SQL.Columns.Writable {
            do throws(Sync.Database.Error) {
                _ = try await Sync.Database(database, tables: repeat each tables, privates: Schema.Note.self, home: Sync.Laws.rules.home, now: { Time.Instant(secondsSinceUnixEpoch: 1) })
                return nil
            } catch {
                return error
            }
        }

        static let list = #"CREATE TABLE "list" ("id" TEXT NOT NULL PRIMARY KEY); CREATE TABLE "note" ("id" TEXT NOT NULL PRIMARY KEY, "title" TEXT, "listID" TEXT);"#

        @Test func `a table name with a colon is refused`() async throws {
            #expect(try await Self.failure(Self.list + #"CREATE TABLE "a:b" ("id" TEXT NOT NULL PRIMARY KEY)"#, Colon.self) == .name(table: "a:b"))
        }

        @Test(arguments: ["", " ON DELETE RESTRICT", " ON DELETE NO ACTION"])
        func `a parent whose deletion a child would stop is refused`(action: String) async throws {
            let script =
                Self.list + #"CREATE TABLE "one" ("id" TEXT NOT NULL PRIMARY KEY, "twoID" TEXT REFERENCES "two"("id")\#(action)); CREATE TABLE "two" ("id" TEXT NOT NULL PRIMARY KEY, "oneID" TEXT)"#
            #expect(try await Self.failure(script, One.self, Two.self) == .action(table: "one", column: "twoID"))
        }

        @Test func `a foreign key to a table that is not synchronized is refused`() async throws {
            let script = Self.list + #"CREATE TABLE "one" ("id" TEXT NOT NULL PRIMARY KEY, "twoID" TEXT REFERENCES "two"("id") ON DELETE CASCADE); CREATE TABLE "two" ("id" TEXT NOT NULL PRIMARY KEY)"#
            #expect(try await Self.failure(script, One.self) == .reference(table: "one", column: "twoID", to: "two"))
        }

        @Test func `a uniqueness constraint is refused`() async throws {
            #expect(try await Self.failure(Self.list + #"CREATE TABLE "one" ("id" TEXT NOT NULL PRIMARY KEY, "twoID" TEXT UNIQUE)"#, One.self) == .uniqueness(table: "one"))
        }

        @Test func `tables that refer to each other, and one that refers to itself, are refused`() async throws {
            let both =
                #"CREATE TABLE "one" ("id" TEXT NOT NULL PRIMARY KEY, "twoID" TEXT REFERENCES "two"("id") ON DELETE CASCADE); CREATE TABLE "two" ("id" TEXT NOT NULL PRIMARY KEY, "oneID" TEXT REFERENCES "one"("id") ON DELETE CASCADE)"#
            #expect(try await Self.failure(Self.list + both, One.self, Two.self) == .cycle)
            #expect(try await Self.failure(Self.list + #"CREATE TABLE "one" ("id" TEXT NOT NULL PRIMARY KEY, "twoID" TEXT REFERENCES "one"("id") ON DELETE CASCADE)"#, One.self) == .cycle)
        }

        @Table("both") struct Both {
            let id: String
            var oneID: String?
            var listID: String?
        }

        @Table("loop") struct Loop {
            let id: String
            var bothID: String?
        }

        @Table("list") struct List {
            let id: String
        }

        @Test func `a cycle through a table with two foreign keys is refused`() async throws {
            let script =
                Self.list + #"""
                    CREATE TABLE "both" ("id" TEXT NOT NULL PRIMARY KEY, "oneID" TEXT REFERENCES "loop"("id") ON DELETE CASCADE, "listID" TEXT REFERENCES "list"("id") ON DELETE CASCADE);
                    CREATE TABLE "loop" ("id" TEXT NOT NULL PRIMARY KEY, "bothID" TEXT REFERENCES "both"("id") ON DELETE CASCADE)
                    """#
            #expect(try await Self.failure(script, List.self, Both.self, Loop.self) == .cycle)
        }

        @Test func `a schema that cannot be read is an error of the database`() async throws {
            try await `Sync.Database Tests`.inside { folder in
                let path = folder + "/app.sqlite"
                let sound = try SQLite.Database(path: .init(validating: path))
                try await sound.write { db throws(ISO.`9075`.`3`.Error) in try db.execute(script: Self.list) }
                sound.close()
                var file = try Data(contentsOf: URL(fileURLWithPath: path))
                let statement = try #require(file.range(of: Data(#"CREATE TABLE "list""#.utf8)))
                file[statement.lowerBound] = UInt8(ascii: "X")
                try file.write(to: URL(fileURLWithPath: path))

                var configuration = SQLite.Configuration()
                configuration.readonly = true
                let database = try SQLite.Database(path: .init(validating: path), configuration: configuration)
                let error = await Self.failure(of: database, List.self)
                guard case .database(.diagnostic(let diagnostic))? = error else {
                    Issue.record("the error is \(String(describing: error))")
                    return
                }
                #expect(diagnostic.message.contains("malformed"))
                database.close()
            }
        }

        @Test func `a store whose own file cannot be opened is an error of the database`() async throws {
            try await `Sync.Database Tests`.inside { folder in
                try FileManager.default.createDirectory(atPath: folder + "/.app.sqlite.sync", withIntermediateDirectories: false)
                let database = try SQLite.Database(path: .init(validating: folder + "/app.sqlite"))
                let error = await #expect(throws: Sync.Database.Error.self) { try await Home(database) }
                guard case .database? = error else {
                    Issue.record("the error is \(String(describing: error))")
                    return
                }
                database.close()
            }
        }

        @Test func `a closed database is an error of the database`() async throws {
            let database = try SQLite.Database()
            database.close()
            let error = await #expect(throws: Sync.Database.Error.self) {
                try await Sync.Database(
                    database,
                    tables: List.self,
                    privates: Schema.Note.self,
                    home: Sync.Laws.rules.home,
                    now: { Time.Instant(secondsSinceUnixEpoch: 1) }
                )
            }
            guard case .database? = error else {
                Issue.record("the error is \(String(describing: error))")
                return
            }
        }

        @Test func `a store that another writer holds is not attached`() async throws {
            try await `Sync.Database Tests`.inside { folder in
                let home = try await Home(`Sync.Database Tests`.open(folder))
                let isRefused = try await home.sync.database.write(transaction: .opened) { db throws(ISO.`9075`.`3`.Error) in
                    _ = try db.execute("UPDATE sync.sync_state SET revision = revision + 1")
                    do {
                        try `Sync.Database Tests`.open(folder, .zero).close()
                        return false
                    } catch {
                        return true
                    }
                }
                #expect(isRefused)
                home.sync.database.close()
            }
        }

        enum Tone: String, SQL.Query.Bindable {
            case high

            var fragment: ISO.`9075`.`2`.Fragment { "lower(\(parameter))" }
        }

        @Table("sound") struct Sound {
            let id: String
            var tone: Tone
        }

        @Test func `a column whose value is an expression cannot be read, and the store says which`() async throws {
            let database = try SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(script: Self.list + #"CREATE TABLE "sound" ("id" TEXT NOT NULL PRIMARY KEY, "tone" TEXT NOT NULL); INSERT INTO sound VALUES ('a', 'high')"#)
            }
            let sync = try await Sync.Database(
                database,
                tables: Sound.self,
                privates: Schema.Note.self,
                home: Sync.Laws.rules.home,
                now: { Time.Instant(secondsSinceUnixEpoch: 1) }
            )
            let error = await #expect(throws: Sync.Unavailable.self) { try await sync.records() }
            #expect(try #require(error).reason.contains("tone is not a single value"))
        }
    }
#endif
