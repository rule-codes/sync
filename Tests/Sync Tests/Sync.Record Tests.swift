import Sync
import Testing
import Time

@Suite struct `Sync.Record Tests` {
    static let home = Sync.Zone(name: "home")

    static func moment(_ second: Int64) -> Time.Instant { Time.Instant(secondsSinceUnixEpoch: second) }

    static func record(_ fields: [Sync.Field.Key: (Sync.Value?, Int64)], under parent: Sync.Record.Name? = nil, at second: Int64 = 1) -> Sync.Record {
        Sync.Record(
            name: "a",
            kind: "item",
            place: Sync.Record.Place(zone: home, parent: parent, chosen: moment(second)),
            fields: fields.mapValues { Sync.Field($0.0, edited: moment($0.1)) }
        )
    }

    static func orders<Element>(_ elements: [Element]) -> [[Element]] {
        guard !elements.isEmpty else { return [[]] }
        return elements.indices.flatMap { index in
            var rest = elements
            let first = rest.remove(at: index)
            return orders(rest).map { [first] + $0 }
        }
    }

    @Test func `records merge to the same record in every order, field by field`() {
        let states = [
            Self.record(["title": (.text("one"), 1), "note": (.text("old"), 1)], under: "p", at: 1),
            Self.record(["title": (.text("two"), 4), "note": (.text("old"), 1)], under: "q", at: 2),
            Self.record(["title": (nil, 5), "done": (.boolean(true), 2)], under: "p", at: 3),
            Self.record(["note": (.text("new"), 6), "done": (.boolean(false), 3)], under: "r", at: 7),
        ]
        let expected = Self.record(["title": (nil, 5), "note": (.text("new"), 6), "done": (.boolean(false), 3)], under: "r", at: 7)
        for order in Self.orders(states) {
            let merged = order.dropFirst().reduce(order[0]) { $0.merged(with: $1) }
            #expect(merged.agrees(with: expected))
            #expect(merged.merged(with: merged) == merged)
        }
        #expect(expected.edited == Self.moment(7))
    }

    @Test func `of two edits at the same moment the one the service holds stays`() {
        let served = Self.record(["title": (.text("served"), 2)], under: "p", at: 2)
        let local = Self.record(["title": (.text("local"), 2)], under: "q", at: 2)
        #expect(served.merged(with: local).agrees(with: served))
    }

    @Test func `an edit is refused when it is older than the field, or changes nothing`() {
        var record = Self.record(["title": (.text("one"), 5)])
        let (older, same) = (record.set(.text("old"), for: "title", at: Self.moment(4)), record.set(.text("one"), for: "title", at: Self.moment(9)))
        #expect(!older && !same)
        #expect(record.fields["title"]?.edited == Self.moment(5))
        let added = record.set(nil, for: "note", at: Self.moment(1))
        #expect(added && record.fields["note"] != nil)
        let cleared = record.set(nil, for: "title", at: Self.moment(5))
        #expect(cleared)
        #expect(record["title"] == nil && record.fields["title"] != nil)
    }

    @Test func `a move to another zone loses the version, and one within the zone keeps it`() {
        var record = Self.record([:], under: "p", at: 1)
        record.version = Sync.Record.Version(bytes: [])
        let within = record.move(to: Sync.Record.Place(zone: Self.home, parent: "q", chosen: Self.moment(2)))
        #expect(within && record.version != nil)
        let again = record.move(to: Sync.Record.Place(zone: Self.home, parent: "r", chosen: Self.moment(2)))
        #expect(again && record.place.parent == "r")
        let older = record.move(to: Sync.Record.Place(zone: Self.home, parent: "p", chosen: Self.moment(1)))
        #expect(!older && record.place.parent == "r")
        let across = record.move(to: Sync.Record.Place(zone: Sync.Zone(name: "home", owner: .other("ben")), parent: "p", chosen: Self.moment(3)))
        #expect(across)
        #expect(record.version == nil && record.id.zone.owner == .other("ben"))
    }

    @Test func `a place is chosen after the one before it, and at the last instant there is none later`() throws {
        let place = Sync.Record.Place(zone: Self.home, parent: "p", chosen: Self.moment(5))
        #expect(place.after(Self.moment(4)) == place)
        #expect(place.after(Self.moment(5)).chosen == Self.moment(5).advanced(by: .nanoseconds(1)))
        let last = try Time.Instant(secondsSinceUnixEpoch: .max, nanosecondFraction: 999_999_999)
        #expect(place.after(last) == Sync.Record.Place(zone: Self.home, parent: "p", chosen: last))
    }

    @Test func `an unread asset takes the bytes of the same asset, and else keeps the last ones`() {
        let (one, two) = (Sync.Asset([Byte](utf8: "one")), Sync.Asset([Byte](utf8: "two")))
        let unread = Sync.Asset(digest: one.digest, content: .unread(last: nil))
        #expect(unread.keeping(one).content == .read([Byte](utf8: "one")))
        #expect(unread.keeping(two).content == .unread(last: [Byte](utf8: "two")))
        #expect(two.keeping(one).content == two.content)
        #expect(unread == one && Set([unread, one, two]).count == 2)
    }
}
