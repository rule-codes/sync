public import Sync
public import Time

extension Sync.Laws {
    public struct Subject: Sendable {
        public let store: Sync.Store
        public let write: @Sendable (Sync.Edit, Time.Instant) async throws(Sync.Denial) -> Void
        public let records: @Sendable () async -> [Sync.Record.Name: Sync.Record]

        public init(
            store: Sync.Store,
            write: @escaping @Sendable (Sync.Edit, Time.Instant) async throws(Sync.Denial) -> Void,
            records: @escaping @Sendable () async -> [Sync.Record.Name: Sync.Record]
        ) {
            self.store = store
            self.write = write
            self.records = records
        }
    }
}
