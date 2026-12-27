extension Sync.Session {
    public enum Failure: Swift.Error, Hashable {
        case absent
        case busy
        case foreign(Sync.User)
        case unavailable(Sync.Unavailable)
    }
}
