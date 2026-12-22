public import Interface

extension Sync {
    public struct Unavailable: Swift.Error, Hashable {
        public let reason: String

        public init(reason: String) {
            self.reason = reason
        }
    }
}

extension Sync.Unavailable: Interface.Unimplemented.Carrier {
    public static func unimplemented(_ error: Interface.Unimplemented.Error) -> Self { Self(reason: "\(error)") }
}
