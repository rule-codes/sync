extension Sync.Zone {
    public enum Loss: Hashable, Sendable {
        case deleted
        case reset
    }
}
