public import Sync

extension Sync {
    public actor Memory {
        public private(set) var replica: Replica

        public init(rules: Rules) {
            replica = Replica(rules: rules)
        }
    }
}

extension Sync.Memory {
    public func write(_ edit: Sync.Edit, at moment: Time.Instant) throws(Sync.Denial) { try replica.write(edit, at: moment) }

    func changes(limit: Cardinal) -> [Sync.Pending] {
        let limit = Int(clamping: limit)
        guard limit > 0 else { return [] }
        return Array(replica.changes.prefix(limit))
    }

    func apply(_ batch: Sync.Batch) { replica.apply(batch) }

    func settle(_ outcomes: [Sync.Outcome]) { replica.settle(outcomes) }

    func account(_ account: Sync.Account) { replica.account(account) }

    nonisolated public var store: Sync.Store {
        Sync.Store(
            changes: { input in await self.changes(limit: input.limit) },
            apply: { input in await self.apply(input.batch) },
            settle: { input in await self.settle(input.outcomes) },
            account: { input in await self.account(input.account) },
            position: { _ in await self.replica.position }
        )
    }
}

extension Sync.Memory {
    nonisolated public var subject: Sync.Laws.Subject {
        Sync.Laws.Subject(
            store: store,
            write: { edit, moment throws(Sync.Denial) in try await self.write(edit, at: moment) },
            records: { await self.replica.records }
        )
    }
}
