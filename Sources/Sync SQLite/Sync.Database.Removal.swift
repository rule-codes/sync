#if SQLite
    import SQL
    import SQL_Macros
    import Sync

    extension Sync.Database {
        @Table("sync_removals")
        struct Removal: Hashable, Sendable {
            @Column(primaryKey: true)
            let position: Int64
            let name: String
            let zone: String
            let owner: String?
            let isLeaving: Bool
        }
    }

    extension Sync.Database.Removal {
        static func of(_ id: Sync.Record.ID) -> SQL.Where<Self> {
            Self.where { $0.name.eq(id.name.underlying) && $0.zone.eq(id.zone.name) && $0.owner.is(#bind(id.zone.other)) }
        }

        var pending: Sync.Pending { Sync.Pending(isLeaving ? .leave(id) : .delete(id), revision: Cardinal(UInt(clamping: position))) }

        var id: Sync.Record.ID { Sync.Record.ID(name: Sync.Record.Name(_unchecked: name), zone: Sync.Zone(zone, of: owner)) }
    }
#endif
