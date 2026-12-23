#if SQLite
    import SQL
    import SQL_Macros
    import Sync

    extension Sync.Database {
        @Table("sync_shares")
        struct Grant: Hashable, Sendable {
            let name: String
            let zone: String
            let owner: String?
            let isReadonly: Bool
            let data: [Byte]?
        }
    }

    extension Sync.Database.Grant {
        static func of(_ id: Sync.Record.ID) -> SQL.Where<Self> {
            Self.where { $0.name.eq(id.name.underlying) && $0.zone.eq(id.zone.name) && $0.owner.is(#bind(id.zone.other)) }
        }

        var id: Sync.Record.ID { Sync.Record.ID(name: Sync.Record.Name(_unchecked: name), zone: Sync.Zone(zone, of: owner)) }
    }
#endif
