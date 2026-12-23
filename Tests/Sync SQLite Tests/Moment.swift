#if SQLite
    import Synchronization
    import Time

    final class Moment: Sendable {
        // SAFETY: the store reads it from a SQLite function on the writer's connection; no await inside.
        private let second = Mutex<Int64>(1)
    }

    extension Moment {
        var now: Time.Instant { Time.Instant(secondsSinceUnixEpoch: second.withLock { $0 }) }

        func set(_ instant: Time.Instant) { second.withLock { $0 = instant.seconds } }

        func set(_ value: Int64) { second.withLock { $0 = value } }
    }
#endif
