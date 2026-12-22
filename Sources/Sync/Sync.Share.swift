extension Sync {
    public struct Share: Hashable, Sendable {
        public let root: Record.ID
        public let access: Access

        public init(root: Record.ID, access: Access) {
            self.root = root
            self.access = access
        }
    }
}

extension Sync.Share {
    public var owner: Sync.Owner { root.zone.owner }

    public var permits: Sync.Access { owner == .current ? .write : access }
}
