#if SQLite
    import Sync

    extension Sync.Database {
        struct Waiting: Hashable, Sendable {
            var record: Sync.Record
            var position: Int64?
            var revision: Int64 = 0
        }
    }

    extension Sync.Database.Waiting {
        var isUnsent: Bool { position != nil }
    }
#endif
