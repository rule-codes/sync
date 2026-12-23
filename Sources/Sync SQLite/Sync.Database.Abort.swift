#if SQLite
    public import Sync

    extension Sync.Database {
        public enum Abort: String, Hashable, Sendable {
            case name = "codes.rule.sync.name"
            case permission = "codes.rule.sync.permission"
        }
    }
#endif
