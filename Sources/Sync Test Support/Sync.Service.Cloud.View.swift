import Sync

extension Sync.Service.Cloud {
    struct View: Sendable {
        var records: [Sync.Record.ID: Sync.Record] = [:]
        var shares: [Sync.Record.ID: Sync.Share] = [:]
        var log: [Entry] = []
    }
}
