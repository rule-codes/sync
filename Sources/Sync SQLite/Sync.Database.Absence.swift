#if SQLite
    import SQL
    import SQL_Macros
    import Sync

    extension Sync.Database {
        @Table("sync_waiting")
        struct Absence: Hashable, Sendable {
            @Column(primaryKey: true)
            let name: String
            let kind: String
            let zone: String
            let owner: String?
            let parent: String?
            let chosen: Int64
            let version: [Byte]?
            let position: Int64?
            let revision: Int64
        }
    }

    extension Sync.Database.Absence {
        init(_ waiting: Sync.Database.Waiting) {
            let record = waiting.record
            self.init(
                name: record.name.underlying,
                kind: record.kind.underlying,
                zone: record.place.zone.name,
                owner: record.place.zone.other,
                parent: record.place.parent?.underlying,
                chosen: record.place.chosen.stamp,
                version: record.version?.bytes,
                position: waiting.position,
                revision: waiting.revision
            )
        }

        func waiting(_ fields: [Sync.Field.Key: Sync.Field]) -> Sync.Database.Waiting {
            let place = Sync.Record.Place(
                zone: Sync.Zone(zone, of: owner),
                parent: parent.map { Sync.Record.Name(_unchecked: $0) },
                chosen: Time.Instant(stamp: chosen)
            )
            let record = Sync.Record(
                name: Sync.Record.Name(_unchecked: name),
                kind: Sync.Record.Kind(_unchecked: kind),
                place: place,
                fields: fields,
                version: version.map { Sync.Record.Version(bytes: $0) }
            )
            return Sync.Database.Waiting(record: record, position: position, revision: revision)
        }

        static func within(_ zone: Sync.Zone) -> SQL.Where<Self> { Self.where { $0.zone.eq(zone.name) && $0.owner.is(#bind(zone.other)) } }
    }
#endif
