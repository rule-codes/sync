#if SQLite
    import SQL
    import Sync

    extension Sync.Database.Stamp {
        enum Form: Int, SQL.Query.Bindable, Sendable {
            case absent
            case boolean
            case instant
            case integer
            case real
            case text
            case read
            case unread
        }
    }
#endif
