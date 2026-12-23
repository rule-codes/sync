public import Byte

extension Sync {
    public struct Share: Hashable, Sendable {
        public let root: Record.ID
        public let access: Access
        public let data: [Byte]?

        public init(root: Record.ID, access: Access, data: [Byte]? = nil) {
            self.root = root
            self.access = access
            self.data = data
        }
    }
}

extension Sync.Share {
    public var owner: Sync.Owner { root.zone.owner }

    public var permits: Sync.Access { owner == .current ? .write : access }
}
