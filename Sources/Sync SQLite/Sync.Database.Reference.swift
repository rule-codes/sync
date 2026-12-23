#if SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database {
        struct Reference: Sendable {
            let table: String
            let column: String
            let target: String
            let action: SQLite.Pragma.Foreign.Key.Action
            let fallback: String?
        }
    }

    extension Sync.Database.Reference {
        var isDetaching: Bool { action == .setNull || action == .setDefault }
    }
#endif
