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
        for name: Sync.Record.Name in ["a", "b", "c"] { try await one.write(.save(name, "list"), at: 1) }
        try await one.write(.save("d", "item", parent: "a"), at: 1)
        try await one.write(.save("e", "part", parent: "d"), at: 1)
        try await both(one, two)
        try await two.write(.save("d", "item", parent: "c"), at: 3)
        try await one.write(.save("d", "item", parent: "b"), at: 2)
        try await both(one, two)
        for device in [one, two] {
            let (moved, below) = (try await device.record("d").place.parent, try await device.record("e").place.parent)
            try device.expect(moved == "c" && below == "d", "\(String(describing: moved)), \(String(describing: below))")
        }
    }

    static func shared(_ one: Party, _ ben: Party) async throws(Violation) {
        try await one.write(.save("a", "list", ["title": .text("one")]), at: 1)
        try await one.write(.save("b", "item", parent: "a"), at: 1)
        try await one.write(.save("other", "list"), at: 1)
        try await give("a", .write, from: one, to: ben)
        try await ben.holds(["a", "b"])
        let owner = try await ben.record("b").place.zone.owner
        try ben.expect(owner == .other(one.device.account), "the owner is \(owner)")
        try await ben.write(.save("a", "list", ["title": .text("two")]), at: 2)
        try await ben.write(.save("c", "item", parent: "a"), at: 3)
        try await both(ben, one)
        try await one.holds(["a", "b", "c", "other"])
        let title = try await one.record("a")["title"]
        try one.expect(title == .text("two"), "\(String(describing: title))")
    }

    static func readers(_ one: Party, _ ben: Party) async throws(Violation) {
        try await one.write(.save("a", "list", ["title": .text("one")]), at: 1)
        try await one.write(.save("b", "item", parent: "a"), at: 1)
        try await give("a", .read, from: one, to: ben)
        let edits: [Sync.Edit] = [.save("a", "list", ["title": .text("two")]), .save("c", "item", parent: "a"), .delete("b")]
        for edit in edits {
            let denial = await ben.denies(edit, at: 2)
            try ben.expect(denial == .permission, "\(edit) gives \(String(describing: denial))")
        }
    }

    static func revoked(_ one: Party, _ ben: Party) async throws(Violation) {
        try await one.write(.save("a", "list", ["title": .text("one")]), at: 1)
        try await one.write(.save("b", "item", parent: "a"), at: 1)
        try await give("a", .write, from: one, to: ben)
        try await ben.write(.save("mine", "list"), at: 2)
        try await ben.write(.save("b", "item", parent: "a", ["title": .text("late")]), at: 2)
        let id = try await one.record("a").id
        try await one.sharing { sharing throws(Sync.Sharing.Refusal) in try await sharing.end(id) }
        try await ben.reach { device throws(Sync.Unavailable) in try await device.push() }
        try await both(ben, one)
        try await ben.holds(["mine"])
        try await one.holds(["a", "b"])
        let title = try await one.record("b")["title"]
        try one.expect(title == nil, "a write after the end is kept: \(String(describing: title))")
    }

    static func leaving(_ one: Party, _ ben: Party) async throws(Violation) {
        try await one.write(.save("a", "list"), at: 1)
        try await one.write(.save("b", "item", parent: "a"), at: 1)
        try await give("a", .read, from: one, to: ben)
        try await ben.write(.delete("a"), at: 2)
        try await ben.holds([])
        let left = try await ben.reach { device throws(Sync.Unavailable) in
            let changes = try await device.store.changes(limit: .max)
            try await device.store.settle(changes.map { Sync.Outcome($0, answer: .refused(.batch)) })
            return try await device.store.changes(limit: .max)
        }
        guard left.count == 1, case .leave? = left.first?.change else { throw ben.broken("\(left.count) changes are left") }
        try await both(ben, one)
        try await ben.holds([])
        try await one.holds(["a", "b"])
    }

    static func crossing(_ one: Party, _ two: Party, _ ben: Party) async throws(Violation) {
        try await one.write(.save("a", "list"), at: 1)
        try await give("a", .write, from: one, to: ben)
        try await ben.write(.save("mine", "list"), at: 2)
        try await ben.write(.save("b", "item", parent: "mine", ["title": .text("one")]), at: 2)
        try await ben.write(.save("c", "part", parent: "b"), at: 2)
        try await both(ben, one, two)
        try await two.holds(["a"])
        try await ben.write(.save("b", "item", parent: "a"), at: 3)
        try await both(ben, one, two)
        for device in [one, two] { try await device.holds(["a", "b", "c"]) }
        try await ben.holds(["a", "b", "c", "mine"])
        let title = try await two.record("b")["title"]
        try two.expect(title == .text("one"), "\(String(describing: title))")
        try await ben.write(.save("b", "item", parent: "mine"), at: 4)
        try await both(ben, one, two)
        for device in [one, two] { try await device.holds(["a"]) }
        try await ben.holds(["a", "b", "c", "mine"])
        let zone = try await ben.record("c").place.zone
        try ben.expect(zone == rules.home, "the child is still in \(zone)")
    }

    static func privacy(_ one: Party, _ ben: Party) async throws(Violation) {
        try await one.write(.save("a", "list"), at: 1)
        try await one.write(.save("n", "note", parent: "a"), at: 1)
        try await give("a", .write, from: one, to: ben)
        try await ben.holds(["a"])
        try await ben.write(.save("m", "note", parent: "a"), at: 2)
        try await both(ben, one)
        try await one.holds(["a", "n"])
        let zone = try await ben.record("m").place.zone
        try ben.expect(zone == rules.home, "the note is in \(zone)")
    }
}
