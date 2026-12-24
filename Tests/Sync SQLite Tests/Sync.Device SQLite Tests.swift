#if SQLite
    import ISO_9075_2
    import Sync
    import Sync_SQLite
    import Sync_Test_Support
    import Testing

    @Suite struct `Sync.Device SQLite Tests` {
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
            let home: Home
            let device: Sync.Device

            init(_ account: String, _ service: Sync.Service) async throws {
                home = try await Home()
                device = home.device(service, account)
            }

            func write(_ edit: Sync.Edit, at second: Int64) async {
                do throws(Sync.Denial) { try await home.write(edit, at: Time.Instant(secondsSinceUnixEpoch: second)) } catch {}
            }

            var content: [String] {
                get async {
                    await home.records().values.map { record in
                        let fields = record.fields.map { "\($0.key.underlying) \(String(describing: $0.value.value)) \($0.value.edited.seconds)" }.sorted()
                        return "\(record.name.underlying) under \(record.place.parent?.underlying ?? "-") \(fields)"
                    }
                    .sorted()
                }
            }
        }

        static func step(_ second: Int64, _ peers: [Peer], _ generator: inout Generator) async throws {
            let names: [Sync.Record.Name] = ["a:list", "b:list", "c:item", "d:item", "e:tag", "f:note", "g:part"]
            let peer = peers.randomElement(using: &generator)!
            let name = names.randomElement(using: &generator)!
            let kind = Sync.Record.Kind(_unchecked: Home.kind(name))
            let creator = names.firstIndex(of: name)! % peers.count
            let choice = Int.random(in: 0..<10, using: &generator)
            let isKnown = await peer.home.records()[name] != nil || peers[creator].device.account == peer.device.account
            switch choice {
            case 0..<5 where isKnown:
                let parent = kind == "list" ? nil : names.filter { Home.kind($0) == Sync.Laws.rules.parents[kind]?.underlying }.randomElement(using: &generator)
                await peer.write(.save(name, kind, parent: parent, ["title": Bool.random(using: &generator) ? .text("\(second)") : nil]), at: second)

            case 5: await peer.write(.delete(name), at: second)
            case 0..<5, 6..<9: try await peer.device.sync()

            default:
                let root = Sync.Record.ID(name: name, zone: Sync.Laws.rules.home)
                do throws(Sync.Sharing.Refusal) {
                    guard Bool.random(using: &generator) else { return try await peer.device.sharing.end(root) }
                    let invitation = try await peer.device.sharing.share(root, access: Bool.random(using: &generator) ? .write : .read)
                    for other in peers where other.device.account != peer.device.account { _ = try await other.device.sharing.accept(invitation) }
                } catch {}
            }
        }

        @Test(arguments: 0..<40)
        func `devices end the same after random edits, moves, deletions and shares`(seed: UInt64) async throws {
            var generator = Generator(state: seed)
            let service = Sync.Service()
            let peers = [try await Peer("ada", service), try await Peer("ada", service), try await Peer("ben", service), try await Peer("ben", service)]
            for second in 1...Int64(120) { try await Self.step(second, peers, &generator) }
            for _ in 0..<8 {
                for peer in peers { try await peer.device.sync() }
            }
            #expect(await peers[0].content == peers[1].content)
            #expect(await peers[2].content == peers[3].content)
            let (ada, ben) = (await peers[0].home.records(), await peers[2].home.records())
            for (name, record) in ben where record.place.zone.owner == .other("ada") {
                #expect(ada[name]?.fields == record.fields && ada[name]?.place.parent == record.place.parent, "\(name.underlying)")
            }
            for peer in peers {
                #expect(try await peer.home.changes().isEmpty)
                #expect(try await peer.home.texts("PRAGMA main.foreign_key_check").isEmpty)
            }
        }
    }
#endif
