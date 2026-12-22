public import Sync

extension Sync {
    public enum Denial: Swift.Error, Hashable, Sendable {
        case foreign
        case parent
        case permission
        case unavailable(Unavailable)
        case unknown
    }
}
