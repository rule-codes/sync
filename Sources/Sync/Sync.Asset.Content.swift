public import Byte

extension Sync.Asset {
    public enum Content: Hashable, Sendable {
        case read([Byte])
        case unread(last: [Byte]?)
    }
}
