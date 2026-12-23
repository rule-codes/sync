import Sync

extension Sync.Laws {
    static func give(_ root: Sync.Record.Name, _ access: Sync.Access, from one: Party, to ben: Party) async throws(Violation) {
        try await one.sync()
        let id = try await one.record(root).id
        let invitation = try await one.sharing { sharing throws(Sync.Sharing.Refusal) in try await sharing.share(id, access: access) }
        _ = try await ben.sharing { sharing throws(Sync.Sharing.Refusal) in try await sharing.accept(invitation) }
        try await both(one, ben)
    }

    static func place(_ one: Party, _ two: Party) async throws(Violation) {
        for name: Sync.Record.Name in ["a:list", "b:list", "c:list"] { try await one.write(.save(name, "list"), at: 1) }
        try await one.write(.save("d:item", "item", parent: "a:list"), at: 1)
        try await one.write(.save("e:part", "part", parent: "d:item"), at: 1)
        try await both(one, two)
        try await two.write(.save("d:item", "item", parent: "c:list"), at: 3)
        try await one.write(.save("d:item", "item", parent: "b:list"), at: 2)
        try await both(one, two)
        for device in [one, two] {
            let (moved, below) = (try await device.record("d:item").place.parent, try await device.record("e:part").place.parent)
            try device.expect(moved == "c:list" && below == "d:item", "\(String(describing: moved)), \(String(describing: below))")
        }
    }

    static func shared(_ one: Party, _ ben: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list", ["title": .text("one")]), at: 1)
        try await one.write(.save("b:item", "item", parent: "a:list"), at: 1)
        try await one.write(.save("other:list", "list"), at: 1)
        try await give("a:list", .write, from: one, to: ben)
        try await ben.holds(["a:list", "b:item"])
        let owner = try await ben.record("b:item").place.zone.owner
        try ben.expect(owner == .other(one.device.account), "the owner is \(owner)")
        try await ben.write(.save("a:list", "list", ["title": .text("two")]), at: 2)
        try await ben.write(.save("c:item", "item", parent: "a:list"), at: 3)
        try await both(ben, one)
        try await one.holds(["a:list", "b:item", "c:item", "other:list"])
        let title = try await one.record("a:list")["title"]
        try one.expect(title == .text("two"), "\(String(describing: title))")
    }

    static func readers(_ one: Party, _ ben: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list", ["title": .text("one")]), at: 1)
        try await one.write(.save("b:item", "item", parent: "a:list"), at: 1)
        try await give("a:list", .read, from: one, to: ben)
        let edits: [Sync.Edit] = [.save("a:list", "list", ["title": .text("two")]), .save("c:item", "item", parent: "a:list"), .delete("b:item")]
        for edit in edits {
            let denial = await ben.denies(edit, at: 2)
            try ben.expect(denial == .permission, "\(edit) gives \(String(describing: denial))")
        }
    }

    static func revoked(_ one: Party, _ ben: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list", ["title": .text("one")]), at: 1)
        try await one.write(.save("b:item", "item", parent: "a:list"), at: 1)
        try await give("a:list", .write, from: one, to: ben)
        try await ben.write(.save("mine:list", "list"), at: 2)
        try await ben.write(.save("b:item", "item", parent: "a:list", ["title": .text("late")]), at: 2)
        let id = try await one.record("a:list").id
        try await one.sharing { sharing throws(Sync.Sharing.Refusal) in try await sharing.end(id) }
        try await ben.reach { device throws(Sync.Unavailable) in try await device.push() }
        try await both(ben, one)
        try await ben.holds(["mine:list"])
        try await one.holds(["a:list", "b:item"])
        let title = try await one.record("b:item")["title"]
        try one.expect(title == nil, "a write after the end is kept: \(String(describing: title))")
    }

    static func leaving(_ one: Party, _ ben: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list"), at: 1)
        try await one.write(.save("b:item", "item", parent: "a:list"), at: 1)
        try await give("a:list", .read, from: one, to: ben)
        try await ben.write(.delete("a:list"), at: 2)
        try await ben.holds([])
        let left = try await ben.reach { device throws(Sync.Unavailable) in
            let changes = try await device.store.changes(limit: .max)
            try await device.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.batch)) })
            return try await device.store.changes(limit: .max)
        }
        guard left.count == 1, case .leave? = left.first?.change else { throw ben.broken("\(left.count) changes are left") }
        try await both(ben, one)
        try await ben.holds([])
        try await one.holds(["a:list", "b:item"])
    }

    static func crossing(_ one: Party, _ two: Party, _ ben: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list"), at: 1)
        try await give("a:list", .write, from: one, to: ben)
        try await ben.write(.save("mine:list", "list"), at: 2)
        try await ben.write(.save("b:item", "item", parent: "mine:list", ["title": .text("one")]), at: 2)
        try await ben.write(.save("c:part", "part", parent: "b:item"), at: 2)
        try await both(ben, one, two)
        try await two.holds(["a:list"])
        try await ben.write(.save("b:item", "item", parent: "a:list"), at: 3)
        try await both(ben, one, two)
        for device in [one, two] { try await device.holds(["a:list", "b:item", "c:part"]) }
        try await ben.holds(["a:list", "b:item", "c:part", "mine:list"])
        let title = try await two.record("b:item")["title"]
        try two.expect(title == .text("one"), "\(String(describing: title))")
        try await ben.write(.save("b:item", "item", parent: "mine:list"), at: 4)
        try await both(ben, one, two)
        for device in [one, two] { try await device.holds(["a:list"]) }
        try await ben.holds(["a:list", "b:item", "c:part", "mine:list"])
        let zone = try await ben.record("c:part").place.zone
        try ben.expect(zone == rules.home, "the child is still in \(zone)")
    }

    static func privacy(_ one: Party, _ ben: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list"), at: 1)
        try await one.write(.save("n:note", "note", parent: "a:list"), at: 1)
        try await give("a:list", .write, from: one, to: ben)
        try await ben.holds(["a:list"])
        try await ben.write(.save("m:note", "note", parent: "a:list"), at: 2)
        try await both(ben, one)
        try await one.holds(["a:list", "n:note"])
        let zone = try await ben.record("m:note").place.zone
        try ben.expect(zone == rules.home, "the note is in \(zone)")
    }
}
