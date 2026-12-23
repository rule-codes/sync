#if SQLite
    import SQL
    import SQL_Macros
    import Sync

    extension Sync.Database {
        @Table("sync_records")
        struct Entry: Hashable, Sendable {
            @Column(primaryKey: true)
            let name: String
            let kind: String
            let key: String
            let zone: String
            let owner: String?
            let parent: String?
            let chosen: Int64
            let version: [Byte]?
            var isReadonly = false
            var position: Int64?
            var revision: Int64 = 0
            var isRejected = false
        }
    }

    extension Sync.Database.Entry {
        init(_ record: Sync.Record, key: String) {
            self.init(
                name: record.name.underlying,
                kind: record.kind.underlying,
                key: key,
                zone: record.place.zone.name,
                owner: record.place.zone.other,
                parent: record.place.parent?.underlying,
                chosen: record.place.chosen.stamp,
                version: record.version?.bytes
            )
        }

        var place: Sync.Record.Place {
            Sync.Record.Place(zone: Sync.Zone(zone, of: owner), parent: parent.map { Sync.Record.Name(_unchecked: $0) }, chosen: Time.Instant(stamp: chosen))
        }

        var id: Sync.Record.ID { Sync.Record.ID(name: Sync.Record.Name(_unchecked: name), zone: place.zone) }

        func record(_ fields: [Sync.Field.Key: Sync.Field] = [:]) -> Sync.Record {
            Sync.Record(
                name: id.name,
                kind: Sync.Record.Kind(_unchecked: kind),
                place: place,
                fields: fields,
                version: version.map { Sync.Record.Version(bytes: $0) }
            )
        }

        static func named(_ name: Sync.Record.Name) -> SQL.Where<Self> { Self.where { $0.name.eq(name.underlying) } }

        static func within(_ zone: Sync.Zone) -> SQL.Where<Self> { Self.where { $0.zone.eq(zone.name) && $0.owner.is(#bind(zone.other)) } }
    }
#endif
