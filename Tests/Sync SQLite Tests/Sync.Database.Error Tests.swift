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
            try await database.write { db throws(ISO.`9075`.Error) in try db.execute(script: script) }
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
    }
#endif
