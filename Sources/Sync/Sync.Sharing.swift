public import Interface

extension Sync {
    @Interface
    public struct Sharing: Sharing.Interface, Sendable {
        public protocol Interface {
            func share(_ root: Sync.Record.ID, access: Sync.Access) async throws(Sync.Sharing.Refusal) -> Sync.Invitation
            func accept(_ invitation: Sync.Invitation) async throws(Sync.Sharing.Refusal) -> Sync.Share
            func end(_ root: Sync.Record.ID) async throws(Sync.Sharing.Refusal)
        }
    }
}

extension Sync.Sharing {
    public func obeying(_ rules: Sync.Rules, record: @escaping @Sendable (Sync.Record.ID) async -> Sync.Record?) -> Self {
        Self(
            share: { input throws(Refusal) in
                guard let root = await record(input.root) else { throw .unknown }
                try rules.share(root)
                return try await self.share(input.root, access: input.access)
            },
            accept: { input throws(Refusal) in try await self.accept(input.invitation) },
            end: { input throws(Refusal) in try await self.end(input.root) }
        )
    }
}
