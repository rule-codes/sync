import Sync

extension Sync.Service.Cloud {
    struct Grant: Hashable, Sendable {
        let invitation: Sync.Invitation
        var access: Sync.Access
        var members: Set<String> = []
    }
}
