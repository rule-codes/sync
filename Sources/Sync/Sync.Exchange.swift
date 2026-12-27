public import Interface

extension Sync {
    @Interface
    public struct Exchange: Exchange.Interface, Sendable {
        public protocol Interface {
            func user() async throws(Sync.Unavailable) -> Sync.User?
            func begin(_ user: Sync.User) async throws(Sync.Unavailable)
            func settle() async throws(Sync.Unavailable)
            func forget() async throws(Sync.Unavailable)
        }
    }
}
