extension Sync.Binding {
    public struct Bound: Hashable, Sendable {
        public let user: Sync.User
        public let isJoined: Bool

        public init(user: Sync.User, isJoined: Bool) {
            self.user = user
            self.isJoined = isJoined
        }
    }
}
