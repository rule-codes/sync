#if SQLite
    import Sync

    extension Sync.Record {
        var isUnread: Bool {
            fields.values.contains { field in
                guard case .asset(let asset)? = field.value else { return false }
                return asset.bytes == nil
            }
        }
    }
#endif
