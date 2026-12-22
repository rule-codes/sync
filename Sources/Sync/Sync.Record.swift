public import Tagged
public import Time

extension Sync {
    public struct Record: Hashable, Sendable {
        public let name: Name
        public let kind: Kind
        public internal(set) var place: Place
        public internal(set) var fields: [Field.Key: Field]
        public var version: Version?

        public init(name: Name, kind: Kind, place: Place, fields: [Field.Key: Field] = [:], version: Version? = nil) {
            self.name = name
            self.kind = kind
            self.place = place
            self.fields = fields
            self.version = version
        }
    }
}

extension Sync.Record {
    public typealias Name = Tagged<Sync.Record, String>
    public typealias Kind = Tagged<Sync.Rules, String>
}

extension Sync.Record {
    public var id: ID { ID(name: name, zone: place.zone) }

    public var edited: Time.Instant { fields.values.reduce(place.chosen) { max($0, $1.edited) } }

    public subscript(_ key: Sync.Field.Key) -> Sync.Value? { fields[key]?.value }

    public func agrees(with other: Self) -> Bool {
        id == other.id && kind == other.kind && place == other.place && fields == other.fields
    }
}

extension Sync.Record {
    @discardableResult
    public mutating func set(_ value: Sync.Value?, for key: Sync.Field.Key, at moment: Time.Instant) -> Bool {
        guard let field = fields[key] else {
            fields[key] = Sync.Field(value, edited: moment)
            return true
        }
        guard field.edited <= moment, field.value != value else { return false }
        fields[key] = Sync.Field(value, edited: moment)
        return true
    }

    @discardableResult
    public mutating func move(to place: Place) -> Bool {
        guard self.place.chosen <= place.chosen, (self.place.zone, self.place.parent) != (place.zone, place.parent) else { return false }
        if self.place.zone != place.zone { version = nil }
        self.place = place
        return true
    }
}

extension Sync.Record {
    public func merged(with local: Self) -> Self {
        var merged = self
        if local.place.chosen > place.chosen {
            merged.place = local.place
            if local.id != id { merged.version = local.version }
        }
        merged.fields.merge(local.fields) { served, own in served.merged(with: own) }
        return merged
    }
}
