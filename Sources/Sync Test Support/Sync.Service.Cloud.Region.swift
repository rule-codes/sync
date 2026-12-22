import Sync

extension Sync.Service.Cloud {
    struct Region: Hashable, Sendable {
        let owner: String
        let name: String
    }
}

extension Sync.Service.Cloud.Region {
    func zone(for account: String) -> Sync.Zone { Sync.Zone(name: name, owner: owner == account ? .current : .other(owner)) }
}
