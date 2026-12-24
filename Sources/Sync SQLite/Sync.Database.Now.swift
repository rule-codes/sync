#if SQLite
    import ISO_9075_2
    import SQL
    import SQLite_SQL
    import Sync

    extension Sync.Database {
        struct Now: SQLite.Function.Scalar {
            let read: @Sendable () -> Time.Instant
        }
    }

    extension Sync.Database.Now {
        typealias Input = ()
        typealias Output = Int64

        var name: String { "sync_now" }
        var argumentCount: Int? { 0 }
        var isDeterministic: Bool { false }

        func invoke(_: inout some SQL.Query.Decoder) throws(ISO.`9075`.`2`.Value.Failure) -> ISO.`9075`.`2`.Value { .int(read().stamp) }
    }
#endif
