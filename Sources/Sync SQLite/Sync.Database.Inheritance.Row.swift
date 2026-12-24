#if SQLite
    import ISO_9075_2
    import ISO_9075_3
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database.Inheritance {
        struct Row: Sendable {
            let position: Int64
            let key: String
            let kind: String
            let zone: String
            let owner: String
            let parent: String?
            let record: [Byte]?
            let share: [Byte]?
            let edited: Int64
            let isDeleted: Bool
        }
    }

    extension Sync.Database.Inheritance.Row {
        static let size = 200

        var name: Sync.Record.Name { Sync.Record.Name(_unchecked: "\(key):\(kind)") }

        static func page(of table: String, after position: Int64, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> [Self] {
            try db.fetchAll(
                #"""
                SELECT "rowid", "recordPrimaryKey", "recordType", "zoneName", "ownerName", "parentRecordPrimaryKey" || ':' || "parentRecordType",
                "_lastKnownServerRecordAllFields", "share", "userModificationTime", "_isDeleted"
                FROM inherited.\#(quote: table) WHERE "rowid" > \#(.int(position)) ORDER BY "rowid" LIMIT \#(.int(Int64(size)))
                """#
            ) { row throws(ISO.`9075`.`3`.Error) in
                guard case .int(let position) = try row.value(at: 0), case .text(let key) = try row.value(at: 1), case .text(let kind) = try row.value(at: 2),
                    case .text(let zone) = try row.value(at: 3), case .text(let owner) = try row.value(at: 4), case .int(let edited) = try row.value(at: 8)
                else { throw .decoding("a row of the earlier metadata") }
                let parent: String? = if case .text(let text) = try row.value(at: 5) { text } else { nil }
                let record: [Byte]? = if case .blob(let bytes) = try row.value(at: 6) { bytes } else { nil }
                let share: [Byte]? = if case .blob(let bytes) = try row.value(at: 7) { bytes } else { nil }
                return Self(
                    position: position,
                    key: key,
                    kind: kind,
                    zone: zone,
                    owner: owner,
                    parent: parent,
                    record: record,
                    share: share,
                    edited: edited,
                    isDeleted: try row.value(at: 9) != .int(0)
                )
            }
        }
    }
#endif
