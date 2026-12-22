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
