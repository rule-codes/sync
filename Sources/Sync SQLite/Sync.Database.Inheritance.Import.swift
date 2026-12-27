#if SQLite
    import ISO_9075_2
    import ISO_9075_3
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database.Inheritance {
        struct Import: Sendable {
            let archive: Sync.Archive
            let ledger: Sync.Database.Ledger
            let prefix: String
            let tables: Set<String>
            var isComplete = true

            init?(_ archive: Sync.Archive, into ledger: Sync.Database.Ledger, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
                guard try !Sync.Database.Inheritance.isDone(db) else { return nil }
                let tables = Set(try db.texts(#"SELECT "name" FROM inherited.sqlite_master WHERE "type" = 'table'"#))
                guard let prefix = ["rulecodes_icloud", "swiftsqlite_icloud"].first(where: { tables.contains("\($0)_metadata") }) else { return nil }
                self.archive = archive
                self.ledger = ledger
                self.prefix = prefix
                self.tables = tables
            }
        }
    }

    extension Sync.Database.Inheritance.Import {
        mutating func run(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            var position: Int64 = 0
            while true {
                let page = try Sync.Database.Inheritance.Row.page(of: "\(prefix)_metadata", after: position, db)
                for row in page { try take(row, db) }
                guard let last = page.last else { break }
                position = last.position
            }
            try remove(db)
            try wait(db)
            try delete(db)
            guard isComplete, let states = try states(db), let found = read({ () throws(Sync.Unavailable) in try archive.position(states) }) else { return }
            try Sync.Database.State.update { $0.position = #bind(found.bytes) }.execute(db)
        }

        private func table(_ name: String) -> String? {
            let table = "\(prefix)_\(name)"
            return tables.contains(table) ? table : nil
        }

        private func read<Value>(_ body: () throws(Sync.Unavailable) -> Value?) -> Value? {
            do throws(Sync.Unavailable) {
                return try body()
            } catch {
                return nil
            }
        }

        private func zone(_ name: String, _ owner: String) throws(ISO.`9075`.`3`.Error) -> Sync.Zone {
            do throws(Sync.Unavailable) {
                return try archive.zone(name, owner: owner)
            } catch {
                throw .decoding(error.reason)
            }
        }

        private func states(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> [String: String]? {
            guard let table = table("stateSerialization") else { return nil }
            var states: [String: String] = [:]
            for (scope, data) in try db.pairs(#"SELECT "scope", "data" FROM inherited.\#(quote: table)"#) { states[scope] = data }
            return states.isEmpty ? nil : states
        }
    }

    extension Sync.Database.Inheritance.Import {
        private mutating func take(_ row: Sync.Database.Inheritance.Row, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            let zone = try zone(row.zone, row.owner)
            let id = Sync.Record.ID(name: row.name, zone: zone)
            guard !row.isDeleted else {
                if table("unconfirmedChanges") == nil { try remove(row, id, db) }
                return
            }
            if let bytes = row.share, let share = read({ () throws(Sync.Unavailable) in try archive.share(bytes, of: id) }) { try ledger.keep(share, db) }
            let served = row.record.flatMap { bytes in read { () throws(Sync.Unavailable) in try archive.record(bytes, assets: nil, under: ledger.rules) } }
            guard let table = ledger.tables[row.kind], let values = try table.read(db, row.key) else {
                guard try !isWaiting(row, db) else { return }
                let isUnsynced = ledger.tables[row.kind] == nil ? true : try !isKnown(row.kind, db)
                guard let served, isUnsynced else {
                    isComplete = false
                    return
                }
                if served.isUnread { isComplete = false }
                return try ledger.wait(Sync.Database.Waiting(record: ledger.taken(served)), db)
            }
            try enter(row, values, served, id, table, db)
        }

        private mutating func enter(
            _ row: Sync.Database.Inheritance.Row,
            _ values: [String: Sync.Value?],
            _ served: Sync.Record?,
            _ id: Sync.Record.ID,
            _ table: Sync.Database.Table,
            _ db: borrowing SQLite.Connection
        ) throws(ISO.`9075`.`3`.Error) {
            let wire = served?.fields ?? [:]
            let times = try times(row, db)
            let unread = try unread(row, db)
            let added = try added(to: table, db)
            let wasUnsent = served?.version == nil ? true : try isUnconfirmed(row, db)
            var isUnsent = wasUnsent
            let last = Time.Instant(stamp: row.edited)
            let link = table.parent?.column
            var (fields, late): ([Sync.Field.Key: Sync.Field], [Sync.Field.Key: Sync.Field]) = (wire.filter { !table.columns.contains($0.key.underlying) }, [:])
            for column in table.columns {
                let key = Sync.Field.Key(_unchecked: column)
                let (field, value) = (wire[key], values[column].flatMap(\.self))
                if column == link, added.contains(column) {
                    if field?.value != nil { isComplete = false }
                    continue
                }
                if field == nil, value == nil, !wasUnsent, times[column] == nil { continue }
                if let field, added.contains(column) || unread.contains(column) && value == nil {
                    if added.contains(column) { late[key] = field } else { fields[key] = Sync.Field(field.value?.unread, edited: field.edited) }
                    if case .asset(let asset)? = field.value, asset.bytes == nil, added.contains(column) { isComplete = false }
                    continue
                }
                let isSame = field.map { $0.value.isStored(as: value) } ?? false
                let moment = times[column] ?? (isSame || !wasUnsent ? nil : last)
                let edited = [moment, field?.edited].lazy.compactMap(\.self).max() ?? last
                if field.map({ $0.edited < edited }) ?? true { isUnsent = true }
                fields[key] = Sync.Field(value, edited: edited)
            }
            let chosen = link.flatMap { fields[Sync.Field.Key(_unchecked: $0)]?.edited }
            let parent = chosen.flatMap { _ in row.parent }.map { Sync.Record.Name(_unchecked: $0) }
            let place = chosen.map { Sync.Record.Place(zone: id.zone, parent: parent, chosen: $0) } ?? Sync.Record.Place(root: id.zone)
            let version = served?.id == id ? served?.version : nil
            let record = ledger.taken(Sync.Record(name: id.name, kind: Sync.Record.Kind(_unchecked: row.kind), place: place, fields: fields, version: version))
            try ledger.enter(record, key: row.key, in: table, db)
            for (key, field) in late {
                try Sync.Database.Stamp.insert { Sync.Database.Stamp(field, key, of: id.name, isKept: true) }.execute(db)
            }
            guard isUnsent, let entry = try ledger.entry(id.name, db) else { return }
            try ledger.queue(entry, db)
        }
    }

    extension Sync.Database.Inheritance.Import {
        private func times(_ row: Sync.Database.Inheritance.Row, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> [String: Time.Instant] {
            guard let table = table("fieldTimes") else { return [:] }
            var times: [String: Time.Instant] = [:]
            let found = try db.pairs(#"SELECT "key", "time" FROM inherited.\#(quote: table) WHERE "record" = \#(.text(row.name.underlying))"#)
            for (key, time) in found { times[key] = Int64(time).map(Time.Instant.init(stamp:)) }
            return times
        }

        private func unread(_ row: Sync.Database.Inheritance.Row, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Set<String> {
            guard let table = table("unreadAssets") else { return [] }
            return Set(
                try db.texts(
                    #"""
                    SELECT "key" FROM inherited.\#(quote: table)
                    WHERE "record" = \#(.text(row.name.underlying)) AND "zone" = \#(.text(row.zone)) AND "owner" = \#(.text(row.owner))
                    """#
                )
            )
        }

        private func isKnown(_ kind: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
            if let table = table("setups"), try db.holds(#"SELECT 1 FROM inherited.\#(quote: table) WHERE "name" = \#(.text(kind)) AND "added""#) { return false }
            guard let table = table("recordTypes") else { return true }
            return try db.holds(#"SELECT 1 FROM inherited.\#(quote: table) WHERE "tableName" = \#(.text(kind))"#)
        }

        private func added(to table: Sync.Database.Table, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Set<String> {
            var added: Set<String> = []
            if let setups = self.table("setups") {
                added = Set(
                    try db.texts(#"SELECT j."value" FROM inherited.\#(quote: setups) AS s, json_each(s."changed") AS j WHERE s."name" = \#(.text(table.name))"#)
                )
            }
            guard let types = self.table("recordTypes") else { return added }
            let known = try db.texts(
                #"""
                SELECT json_extract(j."value", '$.name') FROM inherited.\#(quote: types) AS t, json_each(t."tableInfo") AS j
                WHERE t."tableName" = \#(.text(table.name))
                """#
            )
            guard !known.isEmpty else { return added }
            return added.union(table.columns.filter { !known.contains($0) })
        }

        private func isWaiting(_ row: Sync.Database.Inheritance.Row, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
            guard let table = table("unsyncedRecordIDs") else { return false }
            return try db.holds(
                #"""
                SELECT 1 FROM inherited.\#(quote: table)
                WHERE "recordName" = \#(.text(row.name.underlying)) AND "zoneName" = \#(.text(row.zone)) AND "ownerName" = \#(.text(row.owner))
                """#
            )
        }

        private func isUnconfirmed(_ row: Sync.Database.Inheritance.Row, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
            guard let table = table("unconfirmedChanges") else { return false }
            return try db.holds(
                #"""
                SELECT 1 FROM inherited.\#(quote: table) WHERE NOT "isDeletion"
                AND "recordName" = \#(.text(row.name.underlying)) AND "zoneName" = \#(.text(row.zone)) AND "ownerName" = \#(.text(row.owner))
                """#
            )
        }
    }

    extension Sync.Database.Inheritance.Import {
        private static let mark = "share-"

        private func remove(_ row: Sync.Database.Inheritance.Row, _ id: Sync.Record.ID, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            guard id.zone.owner != .current, row.parent == nil, row.share != nil else { return try ledger.remove(id, db) }
            try ledger.remove(id, isLeaving: true, db)
        }

        private func remove(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            guard let table = table("unconfirmedChanges") else { return }
            let found = try identifiers(#"SELECT "recordName", "zoneName", "ownerName" FROM inherited.\#(quote: table) WHERE "isDeletion" ORDER BY "rowid""#, db)
            let shares = found.filter { $0.name.underlying.hasPrefix(Self.mark) }
            var left: Set<Sync.Record.ID> = []
            for share in shares where share.zone.owner != .current {
                let root = Sync.Record.ID(name: Sync.Record.Name(_unchecked: String(share.name.underlying.dropFirst(Self.mark.count))), zone: share.zone)
                try ledger.remove(root, isLeaving: true, db)
                left.insert(root)
                for name in try names(below: root.name, db) { left.insert(Sync.Record.ID(name: Sync.Record.Name(_unchecked: name), zone: share.zone)) }
            }
            for id in found where !shares.contains(id) && !left.contains(id) { try ledger.remove(id, db) }
        }

        private func names(below root: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> [String] {
            let table = "\(prefix)_metadata"
            return try db.texts(
                #"""
                WITH RECURSIVE "below"("name") AS (
                  SELECT \#(.text(root.underlying))
                  UNION SELECT m."recordName" FROM inherited.\#(quote: table) AS m JOIN "below" ON m."parentRecordName" = "below"."name"
                )
                SELECT "name" FROM "below"
                """#
            )
        }

        private func identifiers(_ query: ISO.`9075`.`2`.Fragment, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> [Sync.Record.ID] {
            let rows = try db.fetchAll(query) { row throws(ISO.`9075`.`3`.Error) in
                guard case .text(let name) = try row.value(at: 0), case .text(let zone) = try row.value(at: 1), case .text(let owner) = try row.value(at: 2)
                else { throw .decoding("a record name of the earlier metadata") }
                return (name: name, zone: zone, owner: owner)
            }
            return try rows.map { row throws(ISO.`9075`.`3`.Error) in
                Sync.Record.ID(name: Sync.Record.Name(_unchecked: row.name), zone: try zone(row.zone, row.owner))
            }
        }
    }

    extension Sync.Database.Inheritance.Import {
        private mutating func wait(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            guard let table = table("unsyncedRecordIDs") else { return }
            guard try db.holds("SELECT 1 FROM pragma_table_info(\(.text(table)), \(.text(Sync.Database.Inheritance.schema))) WHERE \"name\" = 'record'") else {
                if try db.holds("SELECT 1 FROM inherited.\(quote: table)") { isComplete = false }
                return
            }
            let archives = try db.fetchAll(#"SELECT "record", "assets" FROM inherited.\#(quote: table)"#) { row throws(ISO.`9075`.`3`.Error) in
                let record: [Byte]? = if case .blob(let bytes) = try row.value(at: 0) { bytes } else { nil }
                let assets: [Byte]? = if case .blob(let bytes) = try row.value(at: 1) { bytes } else { nil }
                return (record: record, assets: assets)
            }
            for (bytes, assets) in archives {
                guard let bytes, let record = read({ () throws(Sync.Unavailable) in try archive.record(bytes, assets: assets, under: ledger.rules) }), !record.isUnread else {
                    isComplete = false
                    continue
                }
                try ledger.wait(Sync.Database.Waiting(record: ledger.taken(record)), db)
            }
        }

        private func delete(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            guard let table = table("unappliedDeletions") else { return }
            for id in try identifiers(#"SELECT "recordName", "zoneName", "ownerName" FROM inherited.\#(quote: table)"#, db) {
                guard id.name.underlying.hasPrefix(Self.mark) else {
                    try ledger.deleted(id, db)
                    continue
                }
                try ledger.left(Sync.Record.ID(name: Sync.Record.Name(_unchecked: String(id.name.underlying.dropFirst(Self.mark.count))), zone: id.zone), db)
            }
        }
    }
#endif
