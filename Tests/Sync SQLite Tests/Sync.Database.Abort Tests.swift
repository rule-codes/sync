#if SQLite
    import ISO_9075_2
    import ISO_9075_3
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync
    import Sync_SQLite
    import Sync_Test_Support
    import Testing

    @Suite struct `Sync.Database.Abort Tests` {
        static func guest(_ access: Sync.Access) async throws -> (owner: Home, guest: Home, one: Sync.Device, two: Sync.Device) {
            let service = Sync.Service()
            let (owner, guest) = (try await Home(), try await Home())
            let (one, two) = (owner.device(service, "ada"), guest.device(service, "ben"))
            try await owner.run("INSERT INTO list (id, title) VALUES ('a', 'one')")
            try await owner.run("INSERT INTO item (id, title, listID) VALUES ('b', 'one', 'a')")
            try await owner.run("INSERT INTO part (id, itemID) VALUES ('c', 'b')")
            try await owner.run("INSERT INTO tag (id, listID) VALUES ('d', 'a')")
            try await one.sync()
            let root = try #require(try await owner.sync.records()["a:list"]).id
            _ = try await two.sharing.accept(try await one.sharing.share(root, access: access))
            try await guest.run("INSERT INTO list (id, title) VALUES ('mine', 'one')")
            try await guest.run("INSERT INTO item (id, listID) VALUES ('own', 'mine')")
            try await two.sync()
            return (owner, guest, one, two)
        }

        @Test(arguments: [
            "INSERT INTO item (id, listID) VALUES ('e', 'a')", "INSERT INTO part (id, itemID) VALUES ('e', 'b')", "UPDATE list SET title = 'two' WHERE id = 'a'",
            "UPDATE part SET title = 'two'", "DELETE FROM item WHERE id = 'b'", "DELETE FROM part", "UPDATE item SET listID = 'a' WHERE id = 'own'",
            "UPDATE item SET listID = 'mine' WHERE id = 'b'", "UPDATE item SET listID = NULL WHERE id = 'b'", "UPDATE list SET id = 'z' WHERE id = 'a'",
            "INSERT OR REPLACE INTO list (id, title) VALUES ('a', 'two')", "UPDATE tag SET listID = NULL",
        ])
        func `a write under a root shared to read is refused, and changes nothing`(statement: String) async throws {
            let (_, guest, _, _) = try await Self.guest(.read)
            let before = await guest.records()
            let error = await #expect(throws: ISO.`9075`.`3`.Error.self) { try await guest.run(ISO.`9075`.`2`.Fragment(statement)) }
            #expect("\(try #require(error))".contains(Sync.Database.Abort.permission.rawValue))
            #expect(await guest.records() == before)
            #expect(try await guest.sent().isEmpty)
        }

        @Test(arguments: [Sync.Access.read, .write])
        func `deleting a root of another account leaves it, with all that is under it`(access: Sync.Access) async throws {
            let (owner, guest, one, two) = try await Self.guest(access)
            try await guest.run("DELETE FROM list WHERE id = 'a'")
            #expect(try await guest.sent() == ["leave a:list"])
            #expect(Set(await guest.records().keys) == ["mine:list", "own:item"])
            #expect(try await guest.texts("SELECT id FROM tag").isEmpty)
            try await two.sync()
            try await one.sync()
            #expect(await owner.records().count == 4)
        }

        @Test func `a share made writable lets the next write through, and one made readable stops it`() async throws {
            let (owner, guest, one, two) = try await Self.guest(.read)
            let root = try #require(try await owner.sync.records()["a:list"]).id
            _ = try await one.sharing.share(root, access: .write)
            try await two.sync()
            try await guest.run("UPDATE part SET title = 'two'", at: 2)
            try await two.sync()
            try await one.sync()
            #expect(try await owner.texts("SELECT title FROM part") == ["two"])
            _ = try await one.sharing.share(root, access: .read)
            try await two.sync()
            await #expect(throws: ISO.`9075`.`3`.Error.self) { try await guest.run("UPDATE part SET title = 'three'") }
        }

        @Test func `a write the service refuses goes back to what the service has`() async throws {
            let (owner, guest, one, two) = try await Self.guest(.write)
            try await guest.run("UPDATE item SET title = 'two', listID = 'a' WHERE id = 'b'", at: 2)
            try await guest.run("INSERT INTO item (id, listID) VALUES ('e', 'a')", at: 2)
            _ = try await one.sharing.share(try #require(try await owner.sync.records()["a:list"]).id, access: .read)
            try await two.push()
            #expect(try await guest.texts("SELECT title FROM item WHERE id = 'b'") == ["one"])
            #expect(try await guest.texts("SELECT id FROM item WHERE id = 'e'").isEmpty)
            #expect(try await guest.sent().isEmpty)
        }

        @Test func `a private row on a shared list stays home, waits while the share is gone and comes back with it`() async throws {
            let (owner, guest, one, two) = try await Self.guest(.write)
            try await guest.run("INSERT INTO note (id, title, listID) VALUES ('n', 'mine', 'a')", at: 2)
            try await two.sync()
            #expect(await guest.records()["n:note"]?.place.zone == Sync.Laws.rules.home)
            let root = try #require(try await owner.sync.records()["a:list"]).id
            try await one.sharing.end(root)
            try await two.sync()
            #expect(Set(await guest.records().keys) == ["mine:list", "own:item"])
            _ = try await two.sharing.accept(try await one.sharing.share(root, access: .write))
            try await two.sync()
            #expect(try await guest.texts("SELECT title FROM note") == ["mine"])
        }

        @Test func `what a service keeps with a share is given back as it came`() async throws {
            let home = try await Home()
            let root = Sync.Record.ID(name: "a:list", zone: Sync.Zone(name: "home", owner: .other("ada")))
            for access in [Sync.Access.read, .write] {
                let share = Sync.Share(root: root, access: access, data: [Byte](utf8: "opaque"))
                try await home.sync.store.apply(Sync.Batch(shares: [share]))
                #expect(try await home.sync.shares() == [share])
            }
        }
    }
#endif
