#if SQLite
    import SQL
    import SQL_Macros
    import Sync

    extension Sync.Database {
        @Table("sync_journal")
        struct Touch: Hashable, Sendable {
            @Column(primaryKey: true)
            let name: String
            let kind: String
            let key: String
            let moment: Int64
        }
    }
#endif
