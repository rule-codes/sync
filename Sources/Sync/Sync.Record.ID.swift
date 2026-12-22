extension Sync.Record {
    public struct ID: Hashable, Sendable {
        public let name: Name
        public let zone: Sync.Zone

        public init(name: Name, zone: Sync.Zone) {
            self.name = name
            self.zone = zone
        }
    }
}
