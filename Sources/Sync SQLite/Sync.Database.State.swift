#if SQLite
    import SQL
    import SQL_Macros
    import Sync

    extension Sync.Database {
        @Table("sync_state")
        struct State: Hashable, Sendable {
            let id: Int
            let revision: Int64
            let position: [Byte]?
        }
    }
#endif
