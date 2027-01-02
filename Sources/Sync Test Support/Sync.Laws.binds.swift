public import Byte_Test_Support
public import Sync
#if SQLite
    public import Sync_SQLite
#endif

extension Sync.Laws {
    public static func binds(_ binding: Sync.Binding, to user: Sync.User, then other: Sync.User) async throws(Sync.Unavailable) -> Bool {
        let first = try await binding.bind(user)
        let again = try await binding.bind(other)
        let kept = try await binding.current()
        try await binding.join()
        let joined = try await binding.current()
        try await binding.rebind(other)
        let rebound = try await binding.current()
        return first == again && again == kept && joined == Sync.Binding.Bound(user: first.user, isJoined: true)
            && rebound == Sync.Binding.Bound(user: other, isJoined: false)
    }

    public static func signs(_ exchange: Sync.Exchange) async throws(Sync.Unavailable) -> Bool {
        guard let user = try await exchange.user() else { return try await exchange.user() == nil }
        try await exchange.begin(user)
        try await exchange.settle()
        try await exchange.forget()
        return try await exchange.user() == user
    }

    public static func tells(_ session: Sync.Session) async -> Bool {
        _ = await session.start()
        let state = await session.current()
        switch await session.reason() {
        case nil: return state == .syncing
        case .absent: return state == .absent
        case .foreign(let user): return state == .foreign(user)
        case .busy, .unavailable: return true
        }
    }

    public static func shares(
        _ owner: Sync.Sharing,
        with guest: Sync.Sharing,
        root: Sync.Record.ID,
        access: Sync.Access
    ) async throws(Sync.Sharing.Refusal) -> Bool {
        let invitation = try await owner.share(root, access: access)
        let share = try await guest.accept(invitation)
        try await owner.end(root)
        return share.root.name == root.name && share.access == access
    }

    public static func reads(
        _ archive: Sync.Archive,
        _ bytes: [Byte],
        of root: Sync.Record.ID,
        under rules: Sync.Rules
    ) throws(Sync.Unavailable) -> Bool {
        let first = try archive.record(bytes, assets: nil, under: rules)
        let second = try archive.record(bytes, assets: nil, under: rules)
        let share = try archive.share(bytes, of: root)
        let zone = try archive.zone(root.zone.name, owner: "other")
        return first == second && share.root == root && zone.name == root.zone.name
    }
}

#if SQLite
    extension Sync.Laws {
        public static func identifies<Identifier: Sync.Identifier & Equatable>(_ first: Identifier, _ second: Identifier) -> Bool {
            (first == second) == (first.text == second.text)
        }
    }
#endif
