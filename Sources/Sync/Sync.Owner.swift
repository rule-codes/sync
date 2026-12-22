extension Sync {
    public enum Owner: Hashable, Sendable {
        case current
        case other(String)
    }
}
