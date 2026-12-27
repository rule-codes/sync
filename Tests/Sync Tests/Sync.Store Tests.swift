import Interface
import Source
import Sync
import Sync_Test_Support
import Testing

@Suite struct `Sync.Store Tests` {
    @Test func `one call of a store is replaced, and the device says why it cannot go on`() async throws {
        let memory = Sync.Memory(rules: Sync.Laws.rules)
        let store = Sync.Store(
            changes: { _ throws(Sync.Unavailable) in throw Sync.Unavailable(reason: "the disk is full") },
            apply: { input throws(Sync.Unavailable) in try await memory.store.apply(input.batch) },
            settle: { input throws(Sync.Unavailable) in try await memory.store.settle(input.outcomes) },
            account: { input throws(Sync.Unavailable) in try await memory.store.account(input.account) },
            position: { _ throws(Sync.Unavailable) in try await memory.store.position() }
        )
        let device = Sync.Device(store: store, service: Sync.Service(), account: "ada")
        try await device.pull()
        #expect(await memory.replica.position != nil)
        await #expect(throws: Sync.Unavailable(reason: "the disk is full")) { try await device.push() }
    }

    @Test(arguments: ["-1", "none", "99999999999999999999", ""])
    func `a position the service never gave starts from the first record`(position: String) async throws {
        let (memory, service) = (Sync.Memory(rules: Sync.Laws.rules), Sync.Service())
        let device = Sync.Device(store: memory.store, service: service, account: "ada")
        try await memory.write(.save("a:list", "list"), at: Time.Instant(secondsSinceUnixEpoch: 1))
        try await device.sync()
        let batch = await service.pull(after: Sync.Position(bytes: [Byte](utf8: position)), for: "ada")
        #expect(batch.changes.map(\.id.name) == ["a:list"])
    }

    @Test func `a memory gives no more changes than asked for`() async throws {
        let memory = Sync.Memory(rules: Sync.Laws.rules)
        for name: Sync.Record.Name in ["a:list", "b:list", "c:list"] { try await memory.write(.save(name, "list"), at: Time.Instant(secondsSinceUnixEpoch: 1)) }
        for (limit, count): (Cardinal, Int) in [(0, 0), (2, 2), (3, 3), (.max, 3)] { #expect(try await memory.store.changes(limit: limit).count == count) }
    }

    @Test func `an operation nobody answers is unavailable, in a store and in sharing`() {
        let error = Interface.Unimplemented.Error(
            interface: "Sharing",
            operation: "end",
            location: Source.Location(fileID: "Sync/File.swift", filePath: "/Sync/File.swift", line: 1, column: 1)
        )
        guard case .unavailable(let unavailable) = Sync.Sharing.Refusal.unimplemented(error) else {
            Issue.record("the refusal is another")
            return
        }
        #expect(unavailable == .unimplemented(error) && unavailable.reason.contains("end"))
    }
}
