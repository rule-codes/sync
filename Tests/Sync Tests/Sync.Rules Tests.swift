import Sync
import Sync_Test_Support
import Testing
import Time

@Suite struct `Sync.Rules Tests` {
    static func record(
        _ kind: Sync.Record.Kind,
        under parent: Sync.Record.Name? = nil,
        owner: Sync.Owner = .current,
        version: Sync.Record.Version? = Sync.Record.Version(bytes: [])
    ) -> Sync.Record {
        let place = Sync.Record.Place(zone: Sync.Zone(name: "home", owner: owner), parent: parent, chosen: Time.Instant(secondsSinceUnixEpoch: 1))
        return Sync.Record(name: "a", kind: kind, place: place, version: version)
    }

    @Test func `kinds that hold each other are refused, and one that holds itself`() {
        let home = Sync.Zone(name: "home")
        #expect(throws: Sync.Rules.Cycle.self) { try Sync.Rules(home: home, parents: ["a": "b", "b": "c", "c": "a"]) }
        #expect(throws: Sync.Rules.Cycle(kind: "a")) { try Sync.Rules(home: home, parents: ["a": "a"]) }
    }

    @Test(
        arguments: [
            (Self.record("list"), nil), (Self.record("note"), .kept), (Self.record("item", under: "b"), .child), (Self.record("item"), .child),
            (Self.record("list", owner: .other("ben")), .foreign), (Self.record("list", version: nil), .unsent),
        ] as [(Sync.Record, Sync.Sharing.Refusal?)]
    )
    func `only a root of a kind without a parent, one's own, sent and not private, can be shared`(record: Sync.Record, refusal: Sync.Sharing.Refusal?) {
        do throws(Sync.Sharing.Refusal) {
            try Sync.Laws.rules.share(record)
            #expect(refusal == nil)
        } catch {
            #expect(error == refusal)
        }
    }

    @Test func `only the place of a kind with a parent has a moment`() throws {
        let (home, moment) = (Sync.Laws.rules.home, Time.Instant(secondsSinceUnixEpoch: 5))
        let above = Self.record("list", owner: .other("ben"))
        #expect(Sync.Laws.rules.place("list", under: nil, chosen: moment) == Sync.Record.Place(root: home))
        #expect(Sync.Laws.rules.place("note", under: above, chosen: moment) == Sync.Record.Place(root: home))
        #expect(Sync.Laws.rules.place("item", under: nil, chosen: moment) == Sync.Record.Place(zone: home, chosen: moment))
        #expect(Sync.Laws.rules.place("item", under: above, chosen: moment) == Sync.Record.Place(zone: above.place.zone, parent: "a", chosen: moment))
    }

    @Test func `sharing over a service asks the rules first, for a record the store knows`() async throws {
        let service = Sync.Service()
        let memory = Sync.Memory(rules: Sync.Laws.rules)
        let device = Sync.Device(store: memory.store, service: service, account: "ada")
        let sharing = device.sharing.obeying(Sync.Laws.rules) { id in await memory.replica.records[id.name] }
        let zone = Sync.Laws.rules.home
        try await memory.write(.save("a", "list"), at: Time.Instant(secondsSinceUnixEpoch: 1))
        try await memory.write(.save("n", "note"), at: Time.Instant(secondsSinceUnixEpoch: 1))
        await #expect(throws: Sync.Sharing.Refusal.unsent) { try await sharing.share(Sync.Record.ID(name: "a", zone: zone), access: .read) }
        try await device.sync()
        await #expect(throws: Sync.Sharing.Refusal.kept) { try await sharing.share(Sync.Record.ID(name: "n", zone: zone), access: .read) }
        await #expect(throws: Sync.Sharing.Refusal.unknown) { try await sharing.share(Sync.Record.ID(name: "z", zone: zone), access: .read) }
        let root = Sync.Record.ID(name: "a", zone: zone)
        let invitation = try await sharing.share(root, access: .read)
        #expect(try await sharing.share(root, access: .write) == invitation)
        let share = try await service.sharing(for: "ben").accept(invitation)
        #expect(share.owner == .other("ada") && share.permits == .write)
        #expect(Sync.Share(root: share.root, access: .read).permits == .read && Sync.Share(root: root, access: .read).permits == .write)
        #expect(try await sharing.accept(invitation) == Sync.Share(root: root, access: .write))
        try await sharing.end(root)
        await #expect(throws: Sync.Sharing.Refusal.unshared) { try await sharing.end(root) }
        await #expect(throws: Sync.Sharing.Refusal.invitation) { try await sharing.accept(invitation) }
    }
}
