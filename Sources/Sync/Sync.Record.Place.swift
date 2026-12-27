public import Time

extension Sync.Record {
    public struct Place: Hashable, Sendable {
        public let zone: Sync.Zone
        public let parent: Name?
        public let chosen: Time.Instant

        public init(zone: Sync.Zone, parent: Name? = nil, chosen: Time.Instant) {
            self.zone = zone
            self.parent = parent
            self.chosen = chosen
        }

        public init(root zone: Sync.Zone) {
            self.init(zone: zone, chosen: Time.Instant(secondsSinceUnixEpoch: 0))
        }
    }
}

extension Sync.Record.Place {
    public func after(_ moment: Time.Instant) -> Self {
        do throws(Time.Instant.Error) {
            return Self(zone: zone, parent: parent, chosen: max(chosen, try moment.advanced(exactly: .nanoseconds(1))))
        } catch {
            return Self(zone: zone, parent: parent, chosen: moment)
        }
    }
}
