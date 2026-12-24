public import Time

extension Sync {
    public struct Rules: Hashable, Sendable {
        public let home: Zone
        public let parents: [Record.Kind: Record.Kind]
        public let links: [Record.Kind: Field.Key]
        public let privates: Set<Record.Kind>
        public let detached: Set<Record.Kind>

        public init(
            home: Zone,
            parents: [Record.Kind: Record.Kind] = [:],
            links: [Record.Kind: Field.Key] = [:],
            privates: Set<Record.Kind> = [],
            detached: Set<Record.Kind> = []
        ) throws(Cycle) {
            for kind in parents.keys {
                var above = parents[kind]
                for _ in parents { above = above.flatMap { parents[$0] } }
                guard above == nil else { throw Cycle(kind: kind) }
            }
            self.home = home
            self.parents = parents
            self.links = links
            self.privates = privates
            self.detached = detached
        }
    }
}

extension Sync.Rules {
    public func place(_ kind: Sync.Record.Kind, under parent: Sync.Record?, chosen: Time.Instant) -> Sync.Record.Place {
        guard isChild(kind) else { return Sync.Record.Place(root: home) }
        guard let parent else { return Sync.Record.Place(zone: home, chosen: chosen) }
        return Sync.Record.Place(zone: parent.place.zone, parent: parent.name, chosen: chosen)
    }

    public func isChild(_ kind: Sync.Record.Kind) -> Bool { parents[kind] != nil && !privates.contains(kind) }

    public func share(_ root: Sync.Record) throws(Sync.Sharing.Refusal) {
        guard !privates.contains(root.kind) else { throw .kept }
        guard parents[root.kind] == nil, root.place.parent == nil else { throw .child }
        guard root.place.zone.owner == .current else { throw .foreign }
        guard root.version != nil else { throw .unsent }
    }
}
