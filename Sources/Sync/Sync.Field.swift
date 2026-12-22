public import Tagged
public import Time

extension Sync {
    public struct Field: Hashable, Sendable {
        public let value: Value?
        public let edited: Time.Instant

        public init(_ value: Value?, edited: Time.Instant) {
            self.value = value
            self.edited = edited
        }
    }
}

extension Sync.Field {
    public typealias Key = Tagged<Sync.Field, String>
}

extension Sync.Field {
    public func merged(with local: Self) -> Self {
        let (newer, older) = local.edited > edited ? (local, self) : (self, local)
        guard case .asset(let asset)? = newer.value, case .asset(let last)? = older.value else { return newer }
        return Self(.asset(asset.keeping(last)), edited: newer.edited)
    }
}
