import Sync

extension Sync.Laws {
    static func sending(_ one: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list", ["title": .text("one")]), at: 1)
        try await one.sync()
        try await one.write(.save("a:list", "list", ["title": .text("two")]), at: 2)
        let sent = try await one.reach { device throws(Sync.Unavailable) in try await device.store.changes(limit: .max) }
        try await one.write(.save("a:list", "list", ["title": .text("three")]), at: 3)
        let outcomes = await one.device.service.push(sent, from: one.device.account)
        let left = try await one.reach { device throws(Sync.Unavailable) in
            try await device.store.settle(outcomes)
            return try await device.store.changes(limit: .max)
        }
        guard case .save(let record)? = left.first?.change, left.count == 1 else { throw one.broken("\(left.count) changes are left") }
        try one.expect(record["title"] == .text("three"), "\(record.fields)")
        try await one.sync()
        let none = try await one.reach { device throws(Sync.Unavailable) in try await device.store.changes(limit: .max) }
        try one.expect(none.isEmpty, "\(none.count) changes are left after a sync")
    }

    static func batch(_ one: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list", ["title": .text("one")]), at: 1)
        try await one.write(.save("b:list", "list", ["title": .text("one")]), at: 2)
        try await one.reach { device throws(Sync.Unavailable) in
            let changes = try await device.store.changes(limit: .max)
            try await device.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.batch)) })
        }
        let again = try await one.reach { device throws(Sync.Unavailable) in try await device.store.changes(limit: .max) }
        try one.expect(again.map(\.change.id.name) == ["a:list", "b:list"], "\(again.map(\.change.id.name.underlying))")
        let first = try await one.reach { device throws(Sync.Unavailable) in try await device.store.changes(limit: 1) }
        try one.expect(first.count == 1, "a limit of one gives \(first.count)")
    }

    static func orphan(_ one: Party) async throws(Violation) {
        let zone = rules.home
        let list = Sync.Record(name: "a:list", kind: "list", place: Sync.Record.Place(zone: zone, chosen: moment(1)), version: Sync.Record.Version(bytes: [Byte](utf8: "1")))
        let item = Sync.Record(
            name: "b:item",
            kind: "item",
            place: Sync.Record.Place(zone: zone, parent: "a:list", chosen: moment(2)),
            version: Sync.Record.Version(bytes: [Byte](utf8: "2"))
        )
        try await one.reach { device throws(Sync.Unavailable) in try await device.store.apply(Sync.Batch(changes: [.save(item)])) }
        try await one.holds([])
        try await one.reach { device throws(Sync.Unavailable) in try await device.store.apply(Sync.Batch(changes: [.save(list)])) }
        try await one.holds(["a:list", "b:item"])
    }

    static func missing(_ one: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list"), at: 1)
        try await one.write(.save("b:item", "item", parent: "a:list"), at: 2)
        try await one.write(.save("c:tag", "tag", parent: "a:list"), at: 3)
        try await one.reach { device throws(Sync.Unavailable) in
            let changes = try await device.store.changes(limit: .max).filter { $0.change.id.name != "a:list" }
            try await device.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.reference(nil))) })
        }
        try await one.holds(["a:list", "c:tag"])
        let parent = try await one.record("c:tag").place.parent
        try one.expect(parent == nil, "the tag still has a parent")
    }

    static func deletion(_ one: Party, _ two: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list", ["title": .text("one")]), at: 1)
        try await one.write(.save("b:item", "item", parent: "a:list"), at: 1)
        try await both(one, two)
        try await one.write(.delete("a:list"), at: 2)
        try await two.write(.save("a:list", "list", ["title": .text("two")]), at: 3)
        try await both(one, two)
        try await one.holds([])
        try await two.holds([])
    }

    static func gone(_ one: Party, _ two: Party) async throws(Violation) {
        for name: Sync.Record.Name in ["a:list", "b:list"] { try await one.write(.save(name, "list"), at: 1) }
        try await one.write(.save("c:item", "item", parent: "a:list"), at: 1)
        try await both(one, two)
        try await one.write(.save("c:item", "item", parent: "b:list"), at: 2)
        try await two.write(.delete("b:list"), at: 3)
        try await two.sync()
        try await both(one, two)
        for device in [one, two] { try await device.holds(["a:list"]) }
    }

    static func again(_ one: Party, _ two: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list", ["title": .text("one")]), at: 1)
        try await both(one, two)
        try await two.write(.save("a:list", "list", ["title": .text("two")]), at: 4)
        try await two.sync()
        try await one.write(.delete("a:list"), at: 2)
        try await one.write(.save("a:list", "list", ["title": .text("three")]), at: 3)
        try await both(one, two)
        for device in [one, two] {
            let title = try await device.record("a:list")["title"]
            try device.expect(title == .text("two"), "\(String(describing: title))")
        }
    }

    static func losses(_ one: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list", ["title": .text("one")]), at: 1)
        try await one.write(.save("b:item", "item", parent: "a:list"), at: 1)
        try await one.sync()
        await one.device.service.lose(rules.home.name, of: one.device.account, .reset)
        try await one.sync()
        try await one.holds(["a:list", "b:item"])
        try one.expect(try await one.record("a:list").version != nil, "the record is not sent again")
        await one.device.service.lose(rules.home.name, of: one.device.account, .deleted)
        try await one.sync()
        try await one.holds([])
    }

    static func account(_ one: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list"), at: 1)
        try await one.sync()
        try await one.reach { device throws(Sync.Unavailable) in try await device.store.account(.left(.kept)) }
        let left = try await one.reach { device throws(Sync.Unavailable) in (try await device.store.changes(limit: .max), try await device.store.position()) }
        try one.expect(left.0.isEmpty && left.1 == nil, "\(left.0.count) changes and \(String(describing: left.1)) are left")
        try await one.reach { device throws(Sync.Unavailable) in try await device.store.account(.signedIn) }
        let changes = try await one.reach { device throws(Sync.Unavailable) in try await device.store.changes(limit: .max) }
        try one.expect(changes.map(\.change.id.name) == ["a:list"], "\(changes.count) changes after the sign-in")
        try await one.reach { device throws(Sync.Unavailable) in try await device.store.account(.left(.removed)) }
        try await one.holds([])
    }

    static func position(_ one: Party) async throws(Violation) {
        let position = Sync.Position(bytes: [Byte](utf8: "7"))
        let found = try await one.reach { device throws(Sync.Unavailable) in
            try await device.store.apply(Sync.Batch(position: position))
            try await device.store.apply(Sync.Batch())
            return try await device.store.position()
        }
        try one.expect(found == position, "\(String(describing: found))")
    }
}
