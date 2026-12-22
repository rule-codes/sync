extension Sync {
    public struct Batch: Hashable, Sendable {
        public let changes: [Change]
        public let shares: [Share]
        public let losses: [Zone: Zone.Loss]
        public let position: Position?

        public init(changes: [Change] = [], shares: [Share] = [], losses: [Zone: Zone.Loss] = [:], position: Position? = nil) {
            self.changes = changes
            self.shares = shares
            self.losses = losses
            self.position = position
        }
    }
}
