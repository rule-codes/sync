import Sync

extension Sync.Service.Cloud {
    enum Entry: Hashable, Sendable {
        case changed(Sync.Change)
        case lost(Sync.Zone, Sync.Zone.Loss)
        case shared(Sync.Share)
    }
}
