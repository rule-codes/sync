#if SQLite
    import ISO_9075
    import ISO_9075_Call_Level_Interface
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database {
        struct Table: Sendable {
            let name: String
            let key: String
            let columns: [String]
            let isPrivate: Bool
            let read: @Sendable (borrowing SQLite.Connection, String) throws(ISO.`9075`.Error) -> [String: Sync.Value?]?
            var references: [Reference] = []

            init<Base: SQL.Keyed.Table>(_: Base.Type, isPrivate: Bool)
            where Base.PrimaryKey.QueryOutput: Sync.Identifier, Base.Definition.Primary: SQL.Columns.Writable {
                name = Base.primary.name
                key = Base.primaryKey.name
                columns = Base.Definition.writable.map(\.name)
                self.isPrivate = isPrivate
                read = { db, key throws(ISO.`9075`.Error) in
                    guard let row = try Base.unscoped.where({ #sql("\($0.primaryKey) = \(bind: key)") }).fetch.one(db) else { return nil }
                    var values: [String: Sync.Value?] = [:]
                    for (column, fragment) in zip(Base.Definition.all, Base(output: row)._allFragments) where column.isWritable {
                        let value: ISO.`9075`.Value =
                            switch (fragment.segments.count, fragment.segments.first) {
                            case (1, .value(let value)?): value
                            case (1, .sql("NULL")?): .null
                            default: throw .decoding("\(column.name) is not a single value")
                            }
                        values.updateValue(try Sync.Value?(stored: value), forKey: column.name)
                    }
                    return values
                }
            }
        }
    }

    extension Sync.Database.Table {
        var parent: Sync.Database.Reference? { references.count == 1 && !isPrivate ? references.first : nil }

        func name(of key: String) -> Sync.Record.Name { Sync.Record.Name(_unchecked: "\(key):\(name)") }
    }
#endif
