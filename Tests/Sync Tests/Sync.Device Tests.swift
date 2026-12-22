import Sync
import Sync_Test_Support
import Testing
import Time

@Suite struct `Sync.Device Tests` {
    struct Generator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9e37_79b9_7f4a_7c15
            var value = state
            value = (value ^ (value >> 30)) &* 0xbf58_476d_1ce4_e5b9
            value = (value ^ (value >> 27)) &* 0x94d0_49bb_1331_11eb
            return value ^ (value >> 31)
        }
    }

    struct Peer {
        let memory: Sync.Memory
        let device: Sync.Device

        init(_ account: String, _ service: Sync.Service) {
            memory = Sync.Memory(rules: Sync.Laws.rules)
            device = Sync.Device(store: memory.store, service: service, account: account)
        }

        func write(_ edit: Sync.Edit, at second: Int64) async {
            do throws(Sync.Denial) {
                try await memory.write(edit, at: Time.Instant(secondsSinceUnixEpoch: second))
            } catch {}
        }

        var content: [Sync.Record.Name: [String]] {
            get async {
                await memory.replica.records.mapValues { record in
                    ["\(record.kind.underlying) under \(record.place.parent?.underlying ?? "-")"]
                        + record.fields.map { "\($0.key.underlying): \(String(describing: $0.value.value)) at \($0.value.edited.seconds)" }.sorted()
                }
            }
        }

        var full: [Sync.Record.Name: Sync.Record] { get async { await memory.replica.records } }
    }

    static func settle(_ peers: [Peer]) async throws {
        for _ in 0..<4 {
            for peer in peers { try await peer.device.sync() }
        }
    }

    static func orders(_ counts: [Int]) -> [[Int]] {
        guard counts.contains(where: { $0 > 0 }) else { return [[]] }
        return counts.indices.filter { counts[$0] > 0 }.flatMap { index in
            var rest = counts
            rest[index] -= 1
            return orders(rest).map { [index] + $0 }
        }
    }

    static func run(_ edits: [[(Sync.Edit, Int64)?]], accounts: [String], order: [Int]) async throws -> [Peer] {
        let service = Sync.Service()
        let peers = accounts.map { Peer($0, service) }
        for (name, kind, parent): (Sync.Record.Name, Sync.Record.Kind, Sync.Record.Name?) in [("a", "list", nil), ("b", "list", nil), ("c", "item", "a"), ("e", "item", "b"), ("d", "part", "c")] {
            await peers[0].write(.save(name, kind, parent: parent, ["title": .text("first")]), at: 1)
        }
        try await peers[0].device.sync()
        for account in Set(accounts).subtracting([accounts[0]]) {
            let sharing = peers[0].device.sharing
            for root: Sync.Record.Name in ["a", "b"] {
                let invitation = try await sharing.share(Sync.Record.ID(name: root, zone: Sync.Laws.rules.home), access: .write)
                _ = try await service.sharing(for: account).accept(invitation)
            }
        }
        try await settle(peers)
        var next = edits.map { $0[...] }
        for index in order {
            guard let step = next[index].popFirst() else { continue }
            if let (edit, second) = step {
                await peers[index].write(edit, at: second)
            } else {
                try await peers[index].device.sync()
            }
        }
        try await settle(peers)
        return peers
    }

    @Test(arguments: [["ada", "ada"], ["ada", "ben"]])
    func `two devices end the same after edits, a clearing and a move in every order`(accounts: [String]) async throws {
        let one: [(Sync.Edit, Int64)?] = [(.save("c", "item", parent: "b", ["title": .text("one")]), 4), nil, (.save("d", "part", parent: "c", ["done": .boolean(true)]), 6)]
        let two: [(Sync.Edit, Int64)?] = [(.save("c", "item", parent: "a", ["title": nil, "note": .text("two")]), 5), nil, (.save("d", "part", parent: "e"), 3)]
        for order in Self.orders([3, 3]) {
            let peers = try await Self.run([one, two], accounts: accounts, order: order)
            let content = await peers[0].content
            #expect(await peers[1].content == content, "\(order)")
            #expect(content["c"]?.count == 3, "\(order): \(content)")
            #expect(await peers[0].full["c"]?["title"] == nil)
        }
    }

    @Test(arguments: [["ada", "ada", "ada"], ["ada", "ben", "ada"], ["ada", "ben", "eve"]])
    func `three devices end the same with the newest edit after edits in every order`(accounts: [String]) async throws {
        let edits: [[(Sync.Edit, Int64)?]] = (0..<3).map { index in
            [(.save("a", "list", ["title": .text("\(index)"), "from \(index)": .integer(Int64(index))]), Int64(10 + index)), nil]
        }
        for order in Self.orders([2, 2, 2]) {
            let peers = try await Self.run(edits, accounts: accounts, order: order)
            let content = await peers[0].content
            for peer in peers { #expect(await peer.content == content, "\(order)") }
            #expect(await peers[0].full["a"]?["title"] == .text("2"), "\(order)")
            #expect(content["a"]?.count == 5, "\(order)")
        }
    }

    @Test(arguments: [["ada", "ada"], ["ada", "ben"]])
    func `a deletion that meets an edit ends the same on both devices, in every order`(accounts: [String]) async throws {
        let one: [(Sync.Edit, Int64)?] = [(.delete("c"), 5), nil]
        let two: [(Sync.Edit, Int64)?] = [(.save("c", "item", parent: "a", ["title": .text("two")]), 6), nil, (.save("f", "part", parent: "c"), 7), nil]
        for order in Self.orders([2, 4]) {
            let peers = try await Self.run([one, two], accounts: accounts, order: order)
            #expect(await peers[0].content == peers[1].content, "\(order)")
        }
    }

    @Test(arguments: 0..<400)
    func `devices of one account and of two end the same after random edits, moves, deletions and shares`(seed: UInt64) async throws {
        var generator = Generator(state: seed)
        let service = Sync.Service()
        let peers = [Peer("ada", service), Peer("ada", service), Peer("ben", service), Peer("ben", service)]
        let names: [Sync.Record.Name] = ["a", "b", "c", "d", "e", "f", "g"]
        let kinds: [Sync.Record.Name: Sync.Record.Kind] = ["a": "list", "b": "list", "c": "item", "d": "item", "e": "tag", "f": "note", "g": "part"]
        for second in 1...Int64(120) {
            let peer = peers.randomElement(using: &generator)!
            let name = names.randomElement(using: &generator)!
            let creator = names.firstIndex(of: name)! % peers.count
            let known = await peer.full[name] != nil || peers[creator].device.account == peer.device.account
            switch Int.random(in: 0..<10, using: &generator) {
            case 0..<5 where known:
                let parent = kinds[name] == "list" ? nil : names.filter { kinds[$0] == Sync.Laws.rules.parents[kinds[name]!] }.randomElement(using: &generator)
                let title: Sync.Value? = Bool.random(using: &generator) ? .integer(second) : nil
                await peer.write(.save(name, kinds[name]!, parent: parent, ["title": title]), at: second)

            case 5: await peer.write(.delete(name), at: second)
            case 0..<5, 6..<9: try await peer.device.sync()

            default:
                let root = Sync.Record.ID(name: name, zone: Sync.Laws.rules.home)
                do throws(Sync.Sharing.Refusal) {
                    if Bool.random(using: &generator) {
                        let access: Sync.Access = Bool.random(using: &generator) ? .write : .read
                        let invitation = try await peer.device.sharing.share(root, access: access)
                        for other in peers where other.device.account != peer.device.account { _ = try await other.device.sharing.accept(invitation) }
                    } else {
                        try await peer.device.sharing.end(root)
                    }
                } catch {}
            }
        }
        for _ in 0..<2 { try await Self.settle(peers) }
        for (one, two) in [(0, 1), (2, 3)] {
            let (left, right) = (await peers[one].content, await peers[two].content)
            #expect(left == right)
        }
        let (ada, ben) = (await peers[0].full, await peers[2].full)
        for (name, record) in ben where record.place.zone.owner == .other("ada") {
            #expect(ada[name]?.fields == record.fields && ada[name]?.place.parent == record.place.parent, "\(name.underlying)")
        }
        for peer in peers { #expect(await peer.memory.replica.changes.isEmpty) }
    }
}
