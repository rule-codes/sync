#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Byte
    import IETF_RFC_9562
    import ISO_9075_3
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync
    import Sync_SQLite
    import Testing
    import Time

    extension Allocations {
        @Table("list") struct Shelf: Hashable, Sendable {
            let id: String
            var title: String?
        }

        struct Unread: SQL.Query.Decoder {
            func decode(_: [Byte].Type) throws(SQL.Query.Decoding.Error) -> [Byte]? { nil }

            func decode(_: Double.Type) throws(SQL.Query.Decoding.Error) -> Double? { nil }

            func decode(_: Int64.Type) throws(SQL.Query.Decoding.Error) -> Int64? { nil }

            func decode(_: String.Type) throws(SQL.Query.Decoding.Error) -> String? { nil }

            func decode(_: Time.Instant.Type) throws(SQL.Query.Decoding.Error) -> Time.Instant? { nil }

            func decode(_: IETF.RFC.`9562`.UUID.Type) throws(SQL.Query.Decoding.Error) -> IETF.RFC.`9562`.UUID? { nil }
        }

        static let script = #"CREATE TABLE "list" ("id" TEXT NOT NULL PRIMARY KEY, "title" TEXT) STRICT;"#

        static func file() async throws -> SQLite.Database {
            let database = try SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in try db.execute(script: script) }
            return database
        }

        static func opened(on database: SQLite.Database) async throws -> Sync.Database {
            try await Sync.Database(database, tables: Shelf.self, home: Sync.Zone(name: "home"), now: { Time.Instant(secondsSinceUnixEpoch: 0) })
        }

        static func opened() async throws -> Sync.Database {
            try await opened(on: try await file())
        }

        static let root = Sync.Record.ID(name: Sync.Record.Name(_unchecked: "a:list"), zone: Sync.Zone(name: "home"))

        // CEILING: The text is made from the UUID's description and then again in lowercase, each a string of 36 characters.
        @Test
        func `IETF.RFC.9562.UUID.text of the DNS namespace`() {
            let id = IETF.RFC.`9562`.UUID.dns
            Self.record("IETF.RFC.`9562`.UUID.text", expected: 2) {
                Benchmark.consume(id.text)
            }
        }

        @Test
        func `Sync.Database.Applying.invoke(_:) outside an apply`() {
            let function = Sync.Database.Applying()
            var decoder = Unread()
            Self.record("Sync.Database.Applying.invoke(_:)", expected: 0) {
                do { Benchmark.consume(try function.invoke(&decoder)) } catch {}
            }
        }

        @Test
        func `Sync.Database.Inheritance.init(container:archive:) keeps what it is given`() {
            let archive = Sync.Archive(
                record: { _ throws(Sync.Unavailable) in nil },
                share: { input throws(Sync.Unavailable) in Sync.Share(root: input.root, access: .read, data: input.archive) },
                position: { _ throws(Sync.Unavailable) in nil },
                zone: { input throws(Sync.Unavailable) in Sync.Zone(name: input.name) }
            )
            Self.record("Sync.Database.Inheritance.init(container:archive:)", expected: 0) {
                Benchmark.consume(Sync.Database.Inheritance(container: nil, archive: archive))
            }
        }

        // CEILING: The expression is a fragment built from its parts for this one statement.
        @Test
        func `Sync.Database.Metadata.Definition.isShared of the metadata's columns`() {
            Self.record("Sync.Database.Metadata.Definition.isShared", expected: 15) {
                Benchmark.consume(Sync.Database.Metadata.columns.isShared)
            }
        }

        // CEILING: The expression is a fragment built from its parts for this one statement.
        @Test
        func `Sync.Database.name(of:) of a table's columns`() {
            Self.record("Sync.Database.name(of: Columns)", expected: 7) {
                Benchmark.consume(Sync.Database.name(of: Shelf.columns))
            }
        }

        // CEILING: The name is one string.
        @Test
        func `Sync.Database.name(of:) of a row`() {
            let row = Shelf(id: "a", title: nil)
            Self.record("Sync.Database.name(of: Row)", expected: 1) {
                Benchmark.consume(Sync.Database.name(of: row))
            }
        }

        // CEILING: The main file's name is read and the attached files are asked, each by a statement of its own.
        @Test(.timeLimit(.minutes(1)))
        func `Sync.Database.attach(_:) of a connection that has the file`() async throws {
            let database = try SQLite.Database()
            try await database.write(transaction: .omitted) { db throws(ISO.`9075`.`3`.Error) in
                try Sync.Database.attach(db)
                Self.record("Sync.Database.attach(_:)", expected: 16) {
                    do { try Sync.Database.attach(db) } catch {}
                }
            }
        }

        // CEILING: Opening reads each table's schema and runs the statements that install the store's tables and triggers.
        @Test(.timeLimit(.minutes(1)))
        func `Sync.Database.init(_:tables:privates:home:inheriting:now:) of one table`() async throws {
            let database = try await Self.file()
            Self.record("Sync.Database.init(_:tables:privates:home:inheriting:now:)", expected: 5978) {
                do { Benchmark.consume(try await Self.opened(on: database)) } catch {}
            }
        }

        @Test(.timeLimit(.minutes(1)))
        func `Sync.Database.rules of an open store`() async throws {
            let sync = try await Self.opened()
            Self.record("Sync.Database.rules", expected: 0) {
                Benchmark.consume(sync.rules)
            }
        }

        // CEILING: The stream, its storage and the observation of the journal are each made for this one listener.
        @Test(.timeLimit(.minutes(1)))
        func `Sync.Database.edits of an open store`() async throws {
            let sync = try await Self.opened()
            Self.record("Sync.Database.edits", expected: 19) {
                Benchmark.consume(sync.edits)
            }
        }

        // CEILING: The store holds five closures, each with the database.
        @Test(.timeLimit(.minutes(1)))
        func `Sync.Database.store of an open store`() async throws {
            let sync = try await Self.opened()
            Self.record("Sync.Database.store", expected: 5) {
                Benchmark.consume(sync.store)
            }
        }

        // CEILING: The call crosses to the database's thread, reconciles the journal and reads the entries in one transaction.
        @Test(.timeLimit(.minutes(1)))
        func `Sync.Database.records() of an empty store`() async throws {
            let sync = try await Self.opened()
            Self.record("Sync.Database.records()", expected: 111) {
                do { Benchmark.consume(try await sync.records()) } catch {}
            }
        }

        // CEILING: The call crosses to the database's thread, reconciles the journal and reads the entry in one transaction.
        @Test(.timeLimit(.minutes(1)))
        func `Sync.Database.record(_:) of a record that is not there`() async throws {
            let sync = try await Self.opened()
            let root = Self.root
            Self.record("Sync.Database.record(_:)", expected: 243) {
                do { Benchmark.consume(try await sync.record(root)) } catch {}
            }
        }

        // CEILING: The call crosses to the database's thread, reconciles the journal and reads the grants in one transaction.
        @Test(.timeLimit(.minutes(1)))
        func `Sync.Database.shares() of an empty store`() async throws {
            let sync = try await Self.opened()
            Self.record("Sync.Database.shares()", expected: 78) {
                do { Benchmark.consume(try await sync.shares()) } catch {}
            }
        }
    }
#endif
