#if SQLite
    import ISO_9075
    import ISO_9075_Call_Level_Interface
    import SQL
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database.Ledger {
        func insert(_ record: Sync.Record, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Bool {
            guard let table = tables[record.kind.underlying] else { return false }
            let key = key(of: record.name, table.name)
            var columns: [(name: String, value: ISO.`9075`.Value)] = [(table.key, .text(key))]
            if let parent = table.parent, let above = record.place.parent { columns.append((parent.column, .text(self.key(of: above, parent.target)))) }
            for column in table.columns where column != table.key && column != table.parent?.column {
                guard let field = record.fields[Sync.Field.Key(_unchecked: column)] else { continue }
                if case .asset(let asset)? = field.value, asset.bytes == nil { continue }
                columns.append((column, field.value.stored))
            }
            guard try refers(columns, in: table, db) else { return false }
            let names: ISO.`9075`.Fragment = columns.map { "\(quote: $0.name)" }.joined(separator: ", ")
            let values: ISO.`9075`.Fragment = columns.map { "\($0.value)" }.joined(separator: ", ")
            guard try db.attempt("INSERT INTO main.\(quote: table.name) (\(names)) VALUES (\(values))") else { return false }
            try enter(record, key: key, db)
            return true
        }

        func enter(_ record: Sync.Record, key: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try Sync.Database.Entry.insert { Sync.Database.Entry(record, key: key) }.execute(db)
            for (key, field) in record.fields { try keep(field, key, of: record, db) }
        }

        private func keep(_ field: Sync.Field, _ key: Sync.Field.Key, of record: Sync.Record, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            let isKept = !(tables[record.kind.underlying]?.columns.contains(key.underlying) ?? false)
            try Sync.Database.Stamp.of(record.name).where { $0.key.eq(key.underlying) }.delete().execute(db)
            try Sync.Database.Stamp.insert { Sync.Database.Stamp(field, key, of: record.name, isKept: isKept) }.execute(db)
        }

        func update(_ last: Sync.Record, to record: Sync.Record, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Bool {
            guard let table = tables[record.kind.underlying] else { return false }
            var columns: [(name: String, value: ISO.`9075`.Value)] = []
            if let parent = table.parent, record.place.parent != last.place.parent {
                columns.append((parent.column, record.place.parent.map { .text(key(of: $0, parent.target)) } ?? .null))
            }
            for column in table.columns where column != table.key {
                let key = Sync.Field.Key(_unchecked: column)
                guard let field = record.fields[key], last.fields[key].map({ $0.value.stored != field.value.stored }) ?? true else { continue }
                if case .asset(let asset)? = field.value, asset.bytes == nil { continue }
                columns.append((column, field.value.stored))
            }
            if !columns.isEmpty {
                guard try refers(columns, in: table, db) else { return false }
                let changes: ISO.`9075`.Fragment = columns.map { "\(quote: $0.name) = \($0.value)" }.joined(separator: ", ")
                let key = key(of: record.name, table.name)
                guard try db.attempt("UPDATE main.\(quote: table.name) SET \(changes) WHERE \(quote: table.key) = \(.text(key))") else { return false }
            }
            for (key, field) in record.fields where last.fields[key] != field || last.fields[key]?.value.stored != field.value.stored {
                try keep(field, key, of: record, db)
            }
            try place(record.name, at: record.place, db)
            try version(record.version, of: record.name, db)
            return true
        }

        func refers(_ record: Sync.Record, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Bool {
            guard let table = tables[record.kind.underlying] else { return true }
            let columns = table.references.compactMap { reference in
                record.fields[Sync.Field.Key(_unchecked: reference.column)].map { (name: reference.column, value: $0.value.stored) }
            }
            return try refers(columns, in: table, db)
        }

        private func refers(
            _ columns: [(name: String, value: ISO.`9075`.Value)],
            in table: Sync.Database.Table,
            _ db: borrowing SQLite.Connection
        ) throws(ISO.`9075`.Error) -> Bool {
            let values = Dictionary(columns.map { ($0.name, $0.value) }) { first, _ in first }
            for reference in table.references {
                guard let value = values[reference.column], value != .null, let target = tables[reference.target] else { continue }
                guard try db.holds("SELECT 1 FROM main.\(quote: target.name) WHERE \(quote: target.key) = \(value)") else { return false }
            }
            return true
        }
    }

    extension Sync.Database.Ledger {
        func drop(_ name: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try Sync.Database.Entry.named(name).delete().execute(db)
            try Sync.Database.Stamp.of(name).delete().execute(db)
        }

        func erase(_ entry: Sync.Database.Entry, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try drop(entry.id.name, db)
            try Sync.Database.Grant.of(entry.id).delete().execute(db)
            guard let table = tables[entry.kind] else { return }
            for reference in dependents[entry.kind] ?? [] where !reference.isDetaching {
                guard let dependent = tables[reference.table] else { continue }
                let keys = try db.texts("SELECT \(quote: dependent.key) FROM main.\(quote: dependent.name) WHERE \(quote: reference.column) = \(.text(entry.key))")
                for key in keys {
                    if let entry = try self.entry(dependent.name(of: key), db) { try suspend(entry, db) }
                }
            }
            try db.run("DELETE FROM main.\(quote: table.name) WHERE \(quote: table.key) = \(.text(entry.key))")
        }

        func suspend(_ entry: Sync.Database.Entry, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            for child in try children(of: entry.name, db) { try suspend(child, db) }
            try wait(Sync.Database.Waiting(record: try record(entry, db), position: entry.position, revision: entry.revision), db)
            try erase(entry, db)
        }
    }

    extension Sync.Database.Ledger {
        func wait(_ waiting: Sync.Database.Waiting, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try admit(waiting.record.name, db)
            try Sync.Database.Absence.insert { Sync.Database.Absence(waiting) }.execute(db)
            for (key, field) in waiting.record.fields {
                try Sync.Database.Stamp.insert { Sync.Database.Stamp(field, key, of: waiting.record.name, isKept: true, isWaiting: true) }.execute(db)
            }
        }

        func admit(_ name: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try Sync.Database.Absence.where { $0.name.eq(name.underlying) }.delete().execute(db)
            try Sync.Database.Stamp.of(name, isWaiting: true).delete().execute(db)
        }

        func waiting(_ absence: Sync.Database.Absence, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Sync.Database.Waiting {
            var waiting = absence.waiting(try fields(of: Sync.Record.Name(_unchecked: absence.name), isWaiting: true, db))
            waiting.record = taken(waiting.record)
            return waiting
        }

        func waiting(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> [Sync.Database.Waiting] {
            let names = names
            return try Sync.Database.Absence.where { $0.kind.in(names) }.fetch.all(db).map { absence throws(ISO.`9075`.Error) in try waiting(absence, db) }
        }
    }
#endif
