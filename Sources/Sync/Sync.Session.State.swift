extension Sync.Session {
    public enum State: Hashable, Sendable {
        case waiting
        case syncing
        case absent
        case foreign(Sync.User)
    }
}
