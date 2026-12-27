#if SQLite
    import ISO_9075_2
    import ISO_9075_3
    import SQL
    import SQLite
    import SQLite_SQL
    import Sync
    import Sync_SQLite
    import Sync_Test_Support

    struct Home: Sendable {
        let sync: Sync.Database
        let moment: Moment

        init(_ database: SQLite.Database? = nil, inheriting inheritance: Sync.Database.Inheritance? = nil) async throws {
            let moment = Moment()
            let database = try database ?? SQLite.Database()
            try await database.write { db throws(ISO.`9075`.`3`.Error) in
                if try db.fetchAll("SELECT 1 FROM sqlite_master WHERE name = 'list'", decode: { _ in () }).isEmpty { try db.execute(script: Schema.tables) }
            }
            sync = try await Sync.Database(
                database,
                tables: Schema.List.self,
                Schema.Item.self,
                Schema.Part.self,
                Schema.Tag.self,
                privates: Schema.Note.self,
                home: Sync.Laws.rules.home,
                inheriting: inheritance,
                now: { moment.now }
            )
            self.moment = moment
        }
    }

    extension Sync.Database {
        func apply(_ records: [Sync.Record]) async throws { try await store.apply(Sync.Batch(changes: records.map { .save($0) })) }
    }

    extension Home {
        static let parents = ["item": "listID", "part": "itemID", "note": "listID", "tag": "listID"]

        static func key(_ name: Sync.Record.Name) -> String { String(name.underlying.prefix { $0 != ":" }) }

        static func kind(_ name: Sync.Record.Name) -> String { String(name.underlying.drop { $0 != ":" }.dropFirst()) }

        func run(_ statement: ISO.`9075`.`2`.Fragment, at second: Int64? = nil) async throws(ISO.`9075`.`3`.Error) {
            if let second { moment.set(second) }
            try await sync.database.write(transaction: .opened) { db throws(ISO.`9075`.`3`.Error) in _ = try db.execute(statement) }
        }

        func texts(_ statement: ISO.`9075`.`2`.Fragment) async throws -> [String] {
            try await sync.database.read { db throws(ISO.`9075`.`3`.Error) in
                try db.fetchAll(statement) { row throws(ISO.`9075`.`3`.Error) in
                    switch try row.value(at: 0) {
                    case .text(let text): text
                    case .int(let value): "\(value)"
                    case .null: "null"
                    case .blob(let bytes): String(decoding: bytes.map(\.bitPattern), as: UTF8.self)
                    default: "other"
                    }
                }
            }
        }

        func apply(_ records: [Sync.Record]) async throws { try await sync.apply(records) }

        func changes() async throws -> [Sync.Change] { try await sync.store.changes(limit: .max).map(\.change) }

        func sent() async throws -> [String] {
            try await changes().map { change in
                switch change {
                case .delete(let id): "delete \(id.name.underlying)"
                case .leave(let id): "leave \(id.name.underlying)"
                case .save(let record): "save \(record.name.underlying)"
                }
            }
        }

        func accept() async throws {
            let changes = try await sync.store.changes(limit: .max)
            try await sync.store.settle(changes.map { Sync.Outcome($0, answer: .accepted(Sync.Record.Version(bytes: [Byte](utf8: "1")))) })
        }

        func write(_ edit: Sync.Edit, at instant: Time.Instant) async throws(Sync.Denial) {
            moment.set(instant)
            do throws(ISO.`9075`.`3`.Error) {
                switch edit {
                case .delete(let name):
                    try await run("DELETE FROM \(quote: Self.kind(name)) WHERE \(quote: "id") = \(.text(Self.key(name)))")

                case .save(let name, let kind, let parent, let values):
                    var columns: [(String, ISO.`9075`.`2`.Value)] = values.map { ($0.key.underlying, Self.value($0.value)) }
                    if let column = Self.parents[kind.underlying] { columns.append((column, parent.map { .text(Self.key($0)) } ?? .null)) }
                    columns.append(("id", .text(Self.key(name))))
                    let names: ISO.`9075`.`2`.Fragment = columns.map { "\(quote: $0.0)" }.joined(separator: ", ")
                    let bound: ISO.`9075`.`2`.Fragment = columns.map { "\($0.1)" }.joined(separator: ", ")
                    let changes: ISO.`9075`.`2`.Fragment = columns.map { "\(quote: $0.0) = \(quote: "excluded").\(quote: $0.0)" }.joined(separator: ", ")
                    try await run("INSERT INTO \(quote: kind.underlying) (\(names)) VALUES (\(bound)) ON CONFLICT (\(quote: "id")) DO UPDATE SET \(changes)")
                }
            } catch {
                guard case .diagnostic(let diagnostic) = error else { throw .unavailable(Sync.Unavailable(reason: "\(error)")) }
                if diagnostic.message.contains(Sync.Database.Abort.permission.rawValue) { throw .permission }
                throw diagnostic.message.contains("FOREIGN KEY") ? .parent : .unavailable(Sync.Unavailable(reason: diagnostic.message))
            }
        }

        private static func value(_ value: Sync.Value?) -> ISO.`9075`.`2`.Value {
            switch value {
            case nil: .null
            case .asset(let asset)?: asset.bytes.map { .blob($0) } ?? .null
            case .boolean(let value)?: .bool(value)
            case .instant(let value)?: .timestamp(value)
            case .integer(let value)?: .int(value)
            case .real(let value)?: .double(value)
            case .text(let value)?: .text(value)
            }
        }

        func records() async -> [Sync.Record.Name: Sync.Record] {
            do {
                return try await sync.records()
            } catch {
                return [:]
            }
        }

        var subject: Sync.Laws.Subject {
            Sync.Laws.Subject(
                store: sync.store,
                write: { edit, moment throws(Sync.Denial) in try await write(edit, at: moment) },
                records: { await records() }
            )
        }

        func device(_ service: Sync.Service, _ account: String) -> Sync.Device { Sync.Device(store: sync.store, service: service, account: account) }
    }
#endif
