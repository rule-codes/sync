public import Sync

extension Sync.Replica {
    struct Queued: Hashable, Sendable {
        let order: Cardinal
        let revision: Cardinal
    }
}
