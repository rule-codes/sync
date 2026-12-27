public import Interface

extension Sync {
    @Interface
    public struct Binding: Binding.Interface, Sendable {
        public protocol Interface {
            func current() async throws(Sync.Unavailable) -> Sync.Binding.Bound?
            func bind(_ user: Sync.User) async throws(Sync.Unavailable) -> Sync.Binding.Bound
            func rebind(_ user: Sync.User) async throws(Sync.Unavailable)
            func join() async throws(Sync.Unavailable)
        }
    }
}
