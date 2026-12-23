#if SQLite
    import ISO_9075
    import ISO_9075_Call_Level_Interface
    import SQL
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database.Ledger {
        func entry(_ name: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Sync.Database.Entry? {
            try Sync.Database.Entry.named(name).fetch.one(db)
        }

        func children(of name: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> [Sync.Database.Entry] {
            try Sync.Database.Entry.where { $0.parent.eq(name) }.order { $0.name }.fetch.all(db)
        }

        func descendants(of name: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> [Sync.Database.Entry] {
            var found = try children(of: name, db)
            var index = 0
            while index < found.count {
                found += try children(of: found[index].name, db)
                index += 1
            }
            return found
        }

        func record(_ entry: Sync.Database.Entry, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Sync.Record {
            let row = try tables[entry.kind]?.read(db, entry.key) ?? [:]
            let hidden = tables[entry.kind]?.parent?.column
            return entry.record(try fields(of: entry.id.name, over: row, db).filter { $0.key.underlying != hidden })
        }

        func fields(
            of name: Sync.Record.Name,
            isWaiting: Bool = false,
            over row: [String: Sync.Value?] = [:],
            _ db: borrowing SQLite.Connection
        ) throws(ISO.`9075`.Error) -> [Sync.Field.Key: Sync.Field] {
            var fields: [Sync.Field.Key: Sync.Field] = [:]
            for stamp in try Sync.Database.Stamp.of(name, isWaiting: isWaiting).fetch.all(db) {
                fields[Sync.Field.Key(_unchecked: stamp.key)] = stamp.field(of: row)
            }
            return fields
        }
    }

    extension Sync.Database.Ledger {
        func key(of name: Sync.Record.Name, _ kind: String) -> String { String(name.underlying.dropLast(kind.count + 1)) }

        func given(_ record: Sync.Record) -> Sync.Record {
            guard let parent = tables[record.kind.underlying]?.parent else { return record }
            var fields = record.fields
            let above = record.place.parent.map { Sync.Value.text(key(of: $0, parent.target)) }
            fields[Sync.Field.Key(_unchecked: parent.column)] = Sync.Field(above, edited: record.place.chosen)
            return Sync.Record(name: record.name, kind: record.kind, place: record.place, fields: fields, version: record.version)
        }

        func taken(_ record: Sync.Record) -> Sync.Record {
            guard let parent = tables[record.kind.underlying]?.parent else { return record }
            var fields = record.fields
            fields[Sync.Field.Key(_unchecked: parent.column)] = nil
            return Sync.Record(name: record.name, kind: record.kind, place: record.place, fields: fields, version: record.version)
        }

        func above(_ table: Sync.Database.Table, _ key: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Sync.Record? {
            guard let parent = table.parent, let target = tables[parent.target] else { return nil }
            let keys = try db.texts(
                """
                SELECT p.\(quote: target.key) FROM main.\(quote: table.name) AS c JOIN main.\(quote: target.name) AS p ON p.\(quote: target.key) = c.\(quote: parent.column)
                WHERE c.\(quote: table.key) = \(.text(key))
                """
            )
            guard let key = keys.first else { return nil }
            return try entry(target.name(of: key), db)?.record()
        }

        func exists(_ kind: String, _ key: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Bool {
            guard let table = tables[kind] else { return false }
            return try db.holds("SELECT 1 FROM main.\(quote: kind) WHERE \(quote: table.key) = \(.text(key))")
        }
    }
#endif
