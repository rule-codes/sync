#if SQLite
    import Sync

    extension Time.Instant {
        var stamp: Int64 {
            Int64(clamping: Int128(seconds) * 1_000_000_000 + Int128(nanoseconds))
        }

        init(stamp: Int64) {
            self = Time.Instant(secondsSinceUnixEpoch: 0).advanced(by: .nanoseconds(stamp))
        }
    }
#endif
