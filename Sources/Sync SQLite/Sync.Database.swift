#if SQLite
    public import SQLite
    public import SQLite_SQL
    public import Sync

    extension Sync {
        public struct Database: Sendable {
            public let database: SQLite.Database
            let ledger: Ledger
        }
    }

    extension Sync.Database {
        @TaskLocal static var isApplying = false

        public var rules: Sync.Rules { ledger.rules }

        public var edits: AsyncStream<Void> { database.commits(to: ["sync_journal"]) }
    }
#endif
