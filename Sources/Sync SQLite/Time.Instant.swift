#if SQLite
    import Sync

    extension Time.Instant {
        var stamp: Int64 {
            let (seconds, isOver) = seconds.multipliedReportingOverflow(by: 1_000_000_000)
            guard !isOver else { return self.seconds < 0 ? .min : .max }
            return seconds + Int64(nanoseconds)
        }

        init(stamp: Int64) {
            self = Time.Instant(secondsSinceUnixEpoch: 0).advanced(by: .nanoseconds(stamp))
        }
    }
#endif
