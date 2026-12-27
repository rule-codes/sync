public import Sync

extension Sync {
    public struct Device: Sendable {
        public let store: Store
        public let service: Service
        public let account: String

        public init(store: Store, service: Service, account: String) {
            self.store = store
            self.service = service
            self.account = account
        }
    }
}

extension Sync.Device {
    public static var rounds: Int { 32 }

    public var sharing: Sync.Sharing { service.sharing(for: account) }

    public func push(limit: Cardinal = .max) async throws(Sync.Unavailable) {
        for _ in 0..<Self.rounds {
            let changes = try await store.changes(limit: limit)
            guard !changes.isEmpty else { return }
            let outcomes = await service.push(changes, from: account)
            for case .refused(.zone) in outcomes.map(\.answer) {
                for change in changes where change.change.id.zone.owner == .current { await service.open(change.change.id.zone.name, for: account) }
            }
            try await store.settle(outcomes)
        }
        throw Sync.Unavailable(reason: "changes are left after \(Self.rounds) rounds")
    }

    public func pull() async throws(Sync.Unavailable) {
        try await store.apply(await service.pull(after: store.position(), for: account))
    }

    public func sync() async throws(Sync.Unavailable) {
        try await pull()
        try await push()
        try await pull()
    }
}
