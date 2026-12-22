import Sync

extension Sync.Service.Cloud {
    struct Address: Hashable, Sendable {
        let region: Region
        let name: Sync.Record.Name
    }
}
