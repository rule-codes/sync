import Sync

extension Sync.Laws {
    static func both(_ devices: Party...) async throws(Violation) {
        for _ in 0..<3 {
            for device in devices { try await device.sync() }
        }
    }

    static func edits(_ one: Party, _ two: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list", ["title": .text("one"), "done": .boolean(false)]), at: 1)
        try await both(one, two)
        try await one.write(.save("a:list", "list", ["title": .text("two")]), at: 2)
        try await two.write(.save("a:list", "list", ["done": .boolean(true)]), at: 3)
        try await both(one, two)
        for device in [one, two] {
            let record = try await device.record("a:list")
            try device.expect(record["title"] == .text("two") && record["done"] == .boolean(true), "\(record.fields)")
        }
    }

    static func newest(_ one: Party, _ two: Party) async throws(Violation) {
        for (name, order): (Sync.Record.Name, [Party]) in [("a:list", [one, two]), ("b:list", [two, one])] {
            try await one.write(.save(name, "list", ["title": .text("first")]), at: 1)
            try await both(one, two)
            try await one.write(.save(name, "list", ["title": .text("old")]), at: 2)
            try await two.write(.save(name, "list", ["title": .text("new")]), at: 3)
            for device in order + order { try await device.sync() }
            for device in order {
                let title = try await device.record(name)["title"]
                try device.expect(title == .text("new"), "\(String(describing: title))")
            }
        }
    }

    static func cleared(_ one: Party, _ two: Party) async throws(Violation) {
        try await one.write(.save("a:list", "list", ["title": .text("one")]), at: 1)
        try await both(one, two)
        try await one.write(.save("a:list", "list", ["title": .text("two")]), at: 2)
        try await two.write(.save("a:list", "list", ["title": nil]), at: 3)
        try await both(one, two)
        for device in [one, two] {
            let title = try await device.record("a:list")["title"]
            try device.expect(title == nil, "\(String(describing: title))")
        }
    }

    static func asset(_ one: Party) async throws(Violation) {
        let (old, new) = ([Byte](utf8: "old"), [Byte](utf8: "new"))
        try await one.write(.save("a:list", "list", ["image": .asset(Sync.Asset(old)), "title": .text("one")]), at: 1)
        try await one.sync()
        var served = try await one.record("a:list")
        let unread = Sync.Asset(digest: Sync.Asset(new).digest, content: .unread(last: nil))
        served.set(.asset(unread), for: "image", at: moment(2))
        served.version = Sync.Record.Version(bytes: [Byte](utf8: "1"))
        let batch = Sync.Batch(changes: [.save(served)])
        try await one.reach { device throws(Sync.Unavailable) in try await device.store.apply(batch) }
        try await one.write(.save("a:list", "list", ["title": .text("two")]), at: 3)
        let record = try await one.record("a:list")
        guard case .asset(let asset)? = record["image"] else { throw one.broken("the asset is gone") }
        try one.expect(asset == unread, "the newer asset is not kept")
        try one.expect(asset.bytes == old, "the bytes are \(String(describing: asset.bytes))")
    }
}
