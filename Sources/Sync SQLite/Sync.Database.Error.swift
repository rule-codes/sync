#if SQLite
    public import ISO_9075_Call_Level_Interface
    public import Sync

    extension Sync.Database {
        public enum Error: Swift.Error, Hashable {
            case action(table: String, column: String)
            case cycle
            case database(ISO.`9075`.Error)
            case name(table: String)
            case reference(table: String, column: String, to: String)
            case uniqueness(table: String)
        }
    }
#endif
