#if SQLite
    import SQL
    import SQL_Macros
    import Sync

    extension Sync.Database {
        @Table("sync_vacancies")
        struct Vacancy: Hashable, Sendable {
            let name: String
            let zone: String
            let owner: String?
        }
    }

    extension Sync.Database.Vacancy {
        static func of(_ id: Sync.Record.ID) -> SQL.Where<Self> {
            Self.where { $0.name.eq(id.name.underlying) && $0.zone.eq(id.zone.name) && $0.owner.is(#bind(id.zone.other)) }
        }
    }
#endif
