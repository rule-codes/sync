extension Sync.Rules {
    public struct Cycle: Swift.Error, Hashable {
        public let kind: Sync.Record.Kind

        public init(kind: Sync.Record.Kind) {
            self.kind = kind
        }
    }
}
