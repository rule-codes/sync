public import Sync

extension Sync.Replica {
    struct Row: Hashable, Sendable {
        var record: Sync.Record
        var queued: Queued?
        var rejected = false
    }
}
