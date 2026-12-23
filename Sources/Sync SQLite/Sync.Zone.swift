#if SQLite
    import Sync

    extension Sync.Zone {
        init(_ name: String, of owner: String?) { self.init(name: name, owner: owner.map { .other($0) } ?? .current) }

        var other: String? {
            guard case .other(let name) = owner else { return nil }
            return name
        }
    }
#endif
