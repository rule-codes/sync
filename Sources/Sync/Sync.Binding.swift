public import Interface

extension Sync {
    /// Where a store keeps the one account it syncs with.
    @Interface
    public struct Binding: Binding.Interface, Sendable {
        public protocol Interface {
            func current() async throws(Sync.Unavailable) -> Sync.Binding.Bound?
            /// Binds the store where it is bound to nobody, and says who it is bound to: one write, so that two starts agree.
            func bind(_ user: Sync.User) async throws(Sync.Unavailable) -> Sync.Binding.Bound
            /// Binds the store to another account, which it has not joined.
            func rebind(_ user: Sync.User) async throws(Sync.Unavailable)
            /// The first exchange with the bound account is complete.
            func join() async throws(Sync.Unavailable)
        }
    }
}
