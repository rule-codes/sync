public import Cardinal
public import Interface

extension Sync {
    @Interface
    public struct Store: Store.Interface, Sendable {
        public protocol Interface {
            func changes(limit: Cardinal) async throws(Sync.Unavailable) -> [Sync.Pending]
            func apply(_ batch: Sync.Batch) async throws(Sync.Unavailable)
            func settle(_ outcomes: [Sync.Outcome]) async throws(Sync.Unavailable)
            func account(_ account: Sync.Account) async throws(Sync.Unavailable)
            func position() async throws(Sync.Unavailable) -> Sync.Position?
        }
    }
}
