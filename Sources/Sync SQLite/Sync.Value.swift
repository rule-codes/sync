#if SQLite
    import Sync

    extension Sync.Value {
        var unread: Self {
            guard case .asset(let asset) = self else { return self }
            return .asset(Sync.Asset(digest: asset.digest, content: .unread(last: nil)))
        }
    }
#endif
