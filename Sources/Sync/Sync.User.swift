extension Sync {
    /// The name a service gives the person who is signed in to it.
    public struct User: Hashable, Sendable {
        public let name: String

        public init(name: String) {
            self.name = name
        }
    }
}
