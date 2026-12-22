extension Sync {
    public enum Account: Hashable, Sendable {
        case left(Rows)
        case signedIn
    }
}
