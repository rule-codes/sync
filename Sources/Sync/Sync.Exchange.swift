public import Interface

extension Sync {
    /// What a session asks of the engine that exchanges a store's changes with one service.
    @Interface
    public struct Exchange: Exchange.Interface, Sendable {
        public protocol Interface {
            /// Who is signed in; none when nobody is.
            func user() async throws(Sync.Unavailable) -> Sync.User?
            /// Exchanges changes from now on, with this account alone; nothing happens where it already does.
            /// When somebody else signs in, it stops by itself and leaves the store as it is.
            func begin(_ user: Sync.User) async throws(Sync.Unavailable)
            /// Fetches all there is, then sends all there is.
            func settle() async throws(Sync.Unavailable)
            /// Exchanges nothing more, and forgets what the service holds: the store's records stay, unsent.
            func forget() async throws(Sync.Unavailable)
        }
    }
}
