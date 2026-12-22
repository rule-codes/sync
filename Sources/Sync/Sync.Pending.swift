public import Cardinal

extension Sync {
    public struct Pending: Hashable, Sendable {
        public let change: Change
        public let revision: Cardinal

        public init(_ change: Change, revision: Cardinal) {
            self.change = change
            self.revision = revision
        }
    }
}
