public import Sync

extension Sync {
    public actor Service {
        var cloud = Cloud()

        public init() {}
    }
}

extension Sync.Service {
    public func open(_ zone: String, for account: String) { cloud.zones.insert(Cloud.Region(owner: account, name: zone)) }

    public func reject(_ name: Sync.Record.Name) { cloud.rejected.insert(name) }

    public func lose(_ zone: String, of account: String, _ loss: Sync.Zone.Loss) { cloud.lose(Cloud.Region(owner: account, name: zone), loss) }

    public func push(_ changes: [Sync.Pending], from account: String) -> [Sync.Outcome] { cloud.push(changes, from: account) }

    public func pull(after position: Sync.Position?, for account: String) -> Sync.Batch { cloud.pull(after: position, for: account) }

    func share(_ root: Sync.Record.ID, access: Sync.Access, for account: String) throws(Sync.Sharing.Refusal) -> Sync.Invitation {
        try cloud.share(root, access: access, for: account)
    }

    func accept(_ invitation: Sync.Invitation, for account: String) throws(Sync.Sharing.Refusal) -> Sync.Share {
        try cloud.accept(invitation, for: account)
    }

    func end(_ root: Sync.Record.ID, for account: String) throws(Sync.Sharing.Refusal) { try cloud.end(root, for: account) }

    nonisolated public func sharing(for account: String) -> Sync.Sharing {
        Sync.Sharing(
            share: { input throws(Sync.Sharing.Refusal) in try await self.share(input.root, access: input.access, for: account) },
            accept: { input throws(Sync.Sharing.Refusal) in try await self.accept(input.invitation, for: account) },
            end: { input throws(Sync.Sharing.Refusal) in try await self.end(input.root, for: account) }
        )
    }
}
