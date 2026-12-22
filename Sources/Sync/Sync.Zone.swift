extension Sync {
    public struct Zone: Hashable, Sendable {
        public let name: String
        public let owner: Owner

        public init(name: String, owner: Owner = .current) {
            self.name = name
            self.owner = owner
        }
    }
}
