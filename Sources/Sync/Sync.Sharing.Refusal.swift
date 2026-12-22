public import Interface

extension Sync.Sharing {
    public enum Refusal: Swift.Error, Hashable {
        case child
        case foreign
        case invitation
        case kept
        case unavailable(Sync.Unavailable)
        case unknown
        case unsent
        case unshared
    }
}

extension Sync.Sharing.Refusal: Interface.Unimplemented.Carrier {
    public static func unimplemented(_ error: Interface.Unimplemented.Error) -> Self { .unavailable(.unimplemented(error)) }
}
