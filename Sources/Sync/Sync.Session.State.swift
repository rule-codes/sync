extension Sync.Session {
    public enum State: Hashable, Sendable {
        case waiting
        case syncing
        /// Nobody is signed in.
        case absent
        /// Somebody else is signed in than the account the store is bound to: nothing is exchanged.
        case foreign(Sync.User)
    }
}
