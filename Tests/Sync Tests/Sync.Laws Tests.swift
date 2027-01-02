import Sync
import Sync_Test_Support
import Testing

@Suite struct `Sync.Laws Tests` {
    @Test(arguments: [Sync.Access.read, .write])
    func `the service shares a root with the access that was given`(access: Sync.Access) async throws {
        let service = Sync.Service()
        let record = Sync.Record(
            name: "a:list",
            kind: "list",
            place: .init(root: Sync.Laws.rules.home),
            fields: [:],
            version: nil
        )
        await service.open(record.place.zone.name, for: "ada")
        _ = await service.push([Sync.Pending(.save(record), revision: 1)], from: "ada")
        let owner = service.sharing(for: "ada")
        #expect(try await Sync.Laws.shares(owner, with: service.sharing(for: "ben"), root: record.id, access: access))
    }

    @Test(arguments: Sync.Laws.Law.allCases)
    func `the store in memory keeps each law of a local store`(law: Sync.Laws.Law) async {
        let violation = await Sync.Laws.violation(law) { rules in Sync.Memory(rules: rules).subject }
        #expect(violation == nil)
    }
}
