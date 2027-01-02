#if SQLite
    import ISO_9075_2
    import ISO_9075_3
    import Path
    import SQL
    import SQLite
    import SQLite_SQL
    import Sync
    import Sync_SQLite
    import Sync_Test_Support
    import Testing

    import Foundation

    @Suite struct `Sync.Database.Inheritance Tests` {
        static let archive = Sync.Archive(
            record: { input throws(Sync.Unavailable) in
                let parts = String(decoding: input.archive, as: UTF8.self).split(separator: "|").map(String.init)
                guard parts.count >= 3 else { throw Sync.Unavailable(reason: "not a record") }
                let kind = Sync.Record.Kind(_unchecked: String(parts[0].drop { $0 != ":" }.dropFirst()))
                let moment = Time.Instant(secondsSinceUnixEpoch: 2)
                let place = Sync.Record.Place(root: input.rules.home)
                var fields: [Sync.Field.Key: Sync.Field] = ["id": Sync.Field(.text(String(parts[0].prefix { $0 != ":" })), edited: moment)]
                fields["title"] = Sync.Field(.text(parts[1]), edited: moment)
                fields["later"] = Sync.Field(.text("kept"), edited: moment)
                for part in parts.dropFirst(3) {
                    let (key, value) = (part.prefix { $0 != "=" }, String(part.drop { $0 != "=" }.dropFirst()))
                    let unread = Sync.Asset(digest: Sync.Asset([Byte](utf8: value)).digest, content: .unread(last: nil))
                    fields[Sync.Field.Key(_unchecked: String(key))] = Sync.Field(key == "image" ? .asset(unread) : .text(value), edited: moment)
                }
                if let assets = input.assets { fields["image"] = Sync.Field(.asset(Sync.Asset(assets)), edited: moment) }
                return Sync.Record(name: Sync.Record.Name(_unchecked: parts[0]), kind: kind, place: place, fields: fields, version: Sync.Record.Version(bytes: input.archive))
            },
            share: { input throws(Sync.Unavailable) in
                guard input.archive != [Byte](utf8: "broken") else { throw Sync.Unavailable(reason: "not a share") }
                return Sync.Share(root: input.root, access: .read, data: input.archive)
            },
            position: { input throws(Sync.Unavailable) in Sync.Position(bytes: [Byte](utf8: input.states.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))) },
            zone: { input throws(Sync.Unavailable) in
                guard input.name != "broken" else { throw Sync.Unavailable(reason: "not a zone") }
                return Sync.Zone(name: input.name, owner: input.owner == "me" ? .current : .other(input.owner))
            }
        )

        @Test func `the archive of the tests reads the same bytes as the same record`() throws {
            let root = Sync.Record.ID(name: "a:list", zone: Sync.Laws.rules.home)
            #expect(try Sync.Laws.reads(Self.archive, [Byte](utf8: "a:list|one|1"), of: root, under: Sync.Laws.rules))
        }

        static func write(_ folder: String, prefix: String, _ script: String) async throws {
            let metadata = """
                CREATE TABLE "\(prefix)_metadata" (
                  "recordPrimaryKey" TEXT NOT NULL, "recordType" TEXT NOT NULL, "recordName" TEXT NOT NULL AS ("recordPrimaryKey" || ':' || "recordType"),
                  "zoneName" TEXT NOT NULL, "ownerName" TEXT NOT NULL, "parentRecordPrimaryKey" TEXT, "parentRecordType" TEXT,
                  "parentRecordName" TEXT AS ("parentRecordPrimaryKey" || ':' || "parentRecordType"),
                  "lastKnownServerRecord" BLOB, "_lastKnownServerRecordAllFields" BLOB, "share" BLOB,
                  "userModificationTime" INTEGER NOT NULL, "_isDeleted" INTEGER NOT NULL DEFAULT 0, PRIMARY KEY ("recordPrimaryKey", "recordType")
                ) STRICT;
                CREATE TABLE "\(prefix)_stateSerialization" ("scope" TEXT NOT NULL PRIMARY KEY, "data" TEXT NOT NULL) STRICT;
                INSERT INTO "\(prefix)_stateSerialization" VALUES ('2', 'p'), ('3', 's');
                """
            let old = try SQLite.Database(path: .init(validating: folder + "/.app.metadata-box.sqlite"))
            try await old.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(script: metadata)
                try db.execute(script: script)
            }
            old.close()
            let main = try `Sync.Database Tests`.open(folder)
            try await main.write { db throws(ISO.`9075`.`3`.Error) in
                try db.execute(script: Schema.tables)
                try db.execute(script: "INSERT INTO list (id, title) VALUES ('a', 'one'), ('b', 'mine'), ('d', 'new')")
            }
            main.close()
        }

        static func home(_ folder: String) async throws -> Home {
            try await Home(`Sync.Database Tests`.open(folder), inheriting: Sync.Database.Inheritance(container: "box", archive: archive))
        }

        static let rows = """
            INSERT INTO "rulecodes_icloud_metadata" ("recordPrimaryKey", "recordType", "zoneName", "ownerName", "_lastKnownServerRecordAllFields", "share", "userModificationTime", "_isDeleted")
            VALUES ('a', 'list', 'home', 'me', CAST('a:list|one|1' AS BLOB), CAST('grant' AS BLOB), 2000000000, 0),
            ('b', 'list', 'home', 'me', CAST('b:list|theirs|1' AS BLOB), NULL, 9000000000, 0), ('c', 'list', 'home', 'me', NULL, NULL, 9000000000, 1);
            CREATE TABLE "rulecodes_icloud_unconfirmedChanges" (
              "recordName" TEXT NOT NULL, "zoneName" TEXT NOT NULL, "ownerName" TEXT NOT NULL, "recordType" TEXT NOT NULL,
              "isDeletion" INTEGER NOT NULL, "revision" INTEGER NOT NULL, PRIMARY KEY ("recordName", "zoneName", "ownerName")
            ) STRICT;
            INSERT INTO "rulecodes_icloud_unconfirmedChanges" VALUES
            ('b:list', 'home', 'me', 'list', 0, 1), ('c:list', 'home', 'me', 'list', 1, 1), ('x:list', 'theirs', 'ben', 'list', 1, 1),
            ('share-x:list', 'theirs', 'ben', 'list', 1, 1);
            """

        @Test func `what an earlier engine left unsent, shared and read is taken over once`() async throws {
            try await `Sync.Database Tests`.inside { folder in
                try await Self.write(folder, prefix: "rulecodes_icloud", Self.rows)
                let home = try await Self.home(folder)
                #expect(try await Set(home.sent()) == ["save b:list", "save d:list", "delete c:list", "leave x:list"])
                let records = try await home.sync.records()
                #expect(records["a:list"]?.version != nil && records["a:list"]?.fields["title"]?.edited == Time.Instant(secondsSinceUnixEpoch: 2))
                #expect(records["b:list"]?.fields["title"] == Sync.Field(.text("mine"), edited: Time.Instant(secondsSinceUnixEpoch: 9)))
                #expect(records["b:list"]?["later"] == .text("kept"))
                #expect(try await home.sync.shares().map(\.root.name) == ["a:list"])
                #expect(try await home.sync.store.position() == Sync.Position(bytes: [Byte](utf8: "2=p,3=s")))
                try await home.accept()
                home.sync.database.close()
                let again = try await Self.home(folder)
                #expect(try await again.sent().isEmpty)
                again.sync.database.close()
            }
        }

        @Test func `metadata under the earlier prefix is read, and what is missing asks for all records again`() async throws {
            try await `Sync.Database Tests`.inside { folder in
                let rows = """
                    INSERT INTO "swiftsqlite_icloud_metadata" ("recordPrimaryKey", "recordType", "zoneName", "ownerName", "_lastKnownServerRecordAllFields", "userModificationTime", "_isDeleted")
                    VALUES ('a', 'list', 'home', 'me', CAST('a:list|one|1' AS BLOB), 2000000000, 0), ('z', 'list', 'home', 'me', CAST('z:list|gone|1' AS BLOB), 2000000000, 0),
                    ('c', 'list', 'home', 'me', NULL, 9000000000, 1);
                    """
                try await Self.write(folder, prefix: "swiftsqlite_icloud", rows)
                let home = try await Self.home(folder)
                #expect(try await Set(home.sent()) == ["save b:list", "save d:list", "delete c:list"])
                #expect(try await home.sync.store.position() == nil)
                home.sync.database.close()
            }
        }

        @Test func `a record that waits for its parent is taken over, and the place in the cloud is kept`() async throws {
            try await `Sync.Database Tests`.inside { folder in
                let rows = """
                    INSERT INTO "rulecodes_icloud_metadata" ("recordPrimaryKey", "recordType", "zoneName", "ownerName", "_lastKnownServerRecordAllFields", "userModificationTime", "_isDeleted")
                    VALUES ('w', 'item', 'home', 'me', CAST('w:item|early|1' AS BLOB), 2000000000, 0);
                    CREATE TABLE "rulecodes_icloud_unsyncedRecordIDs" (
                      "recordName" TEXT NOT NULL, "zoneName" TEXT NOT NULL, "ownerName" TEXT NOT NULL, "record" BLOB, "assets" BLOB,
                      PRIMARY KEY ("recordName", "zoneName", "ownerName")
                    ) STRICT;
                    INSERT INTO "rulecodes_icloud_unsyncedRecordIDs" VALUES ('w:item', 'home', 'me', CAST('w:item|early|1' AS BLOB), NULL);
                    """
                try await Self.write(folder, prefix: "rulecodes_icloud", rows)
                let home = try await Self.home(folder)
                #expect(try await home.sync.store.position() == Sync.Position(bytes: [Byte](utf8: "2=p,3=s")))
                home.sync.database.close()
            }
        }

        @Test func `a child row is taken over with its parent, its field times and the columns added since`() async throws {
            try await `Sync.Database Tests`.inside { folder in
                let rows = """
                    INSERT INTO "rulecodes_icloud_metadata" ("recordPrimaryKey", "recordType", "zoneName", "ownerName", "parentRecordPrimaryKey", "parentRecordType", "_lastKnownServerRecordAllFields", "userModificationTime", "_isDeleted")
                    VALUES ('w', 'item', 'home', 'me', 'a', 'list', CAST('w:item|early|1' AS BLOB), 2000000000, 0);
                    CREATE TABLE "rulecodes_icloud_fieldTimes" ("record" TEXT NOT NULL, "key" TEXT NOT NULL, "time" TEXT NOT NULL) STRICT;
                    INSERT INTO "rulecodes_icloud_fieldTimes" VALUES ('w:item', 'listID', '3000000000');
                    CREATE TABLE "rulecodes_icloud_recordTypes" ("tableName" TEXT NOT NULL PRIMARY KEY, "tableInfo" TEXT NOT NULL) STRICT;
                    INSERT INTO "rulecodes_icloud_recordTypes" VALUES
                    ('list', '[{"name":"id"},{"name":"title"},{"name":"done"},{"name":"image"}]'), ('item', '[{"name":"id"},{"name":"listID"}]');
                    """
                try await Self.write(folder, prefix: "rulecodes_icloud", rows)
                let main = try `Sync.Database Tests`.open(folder)
                try await main.write { db throws(ISO.`9075`.`3`.Error) in
                    try db.execute(script: "INSERT INTO item (id, title, listID) VALUES ('w', 'mine', 'a')")
                }
                main.close()
                let home = try await Self.home(folder)
                let record = try await home.sync.records()["w:item"]
                #expect(record?.place.parent == "a:list")
                #expect(record?.place.chosen == Time.Instant(secondsSinceUnixEpoch: 3))
                #expect(try await home.texts("SELECT count(*) FROM sync.sync_fields WHERE name = 'w:item' AND key = 'title'") == ["1"])
                home.sync.database.close()
            }
        }

        @Test func `a database that never synced starts empty, and no file is made for it`() async throws {
            try await `Sync.Database Tests`.inside { folder in
                let home = try await Self.home(folder)
                #expect(try await home.sent().isEmpty)
                #expect(try await !Self.isAttached(home))
                #expect(!FileManager.default.fileExists(atPath: folder + "/.app.metadata-box.sqlite"))
                home.sync.database.close()
            }
        }

        static func row(_ key: String, kind: String = "list", zone: String = "home", owner: String = "me", _ archive: String?, share: String? = nil, isDeleted: Bool = false) -> String {
            """
            INSERT INTO "rulecodes_icloud_metadata" ("recordPrimaryKey", "recordType", "zoneName", "ownerName", "_lastKnownServerRecordAllFields", "share", "userModificationTime", "_isDeleted")
            VALUES ('\(key)', '\(kind)', '\(zone)', '\(owner)', \(blob(archive)), \(blob(share)), 9000000000, \(isDeleted ? 1 : 0));
            """
        }

        static func blob(_ text: String?) -> String { text.map { "CAST('\($0)' AS BLOB)" } ?? "NULL" }

        static func names(_ table: String, _ rows: String...) -> String {
            """
            CREATE TABLE "rulecodes_icloud_\(table)" ("recordName" TEXT, "zoneName" TEXT, "ownerName" TEXT);
            INSERT INTO "rulecodes_icloud_\(table)" VALUES \(rows.joined(separator: ", "));
            """
        }

        static func inherit(_ script: String..., main: String = "", _ body: (Home) async throws -> Void) async throws {
            try await `Sync.Database Tests`.inside { folder in
                try await write(folder, prefix: "rulecodes_icloud", script.joined(separator: "\n"))
                let database = try `Sync.Database Tests`.open(folder)
                try await database.write { db throws(ISO.`9075`.`3`.Error) in try db.execute(script: main) }
                database.close()
                let home = try await home(folder)
                try await body(home)
                home.sync.database.close()
            }
        }

        static func failure(_ script: String...) async throws -> Sync.Database.Error? {
            var failure: Sync.Database.Error?
            do {
                try await inherit(script.joined(separator: "\n")) { _ in }
            } catch let error as Sync.Database.Error {
                failure = error
            }
            return failure
        }

        static func isAttached(_ home: Home) async throws -> Bool {
            try await home.sync.database.write { db throws(ISO.`9075`.`3`.Error) in
                try !db.fetchAll("SELECT 1 FROM pragma_database_list WHERE name = 'inherited'") { _ in () }.isEmpty
            }
        }

        static let position = Sync.Position(bytes: [Byte](utf8: "2=p,3=s"))

        @Test func `a record and a share that cannot be read are passed over, and the row is sent as it is`() async throws {
            try await Self.inherit(Self.row("a", "broken", share: "broken")) { home async throws in
                #expect(try await home.sent().contains("save a:list"))
                #expect(await home.records()["a:list"]?.fields["title"] == Sync.Field(.text("one"), edited: Time.Instant(secondsSinceUnixEpoch: 9)))
                #expect(await home.records()["a:list"]?.version == nil)
                #expect(try await home.sync.shares().isEmpty)
            }
        }

        @Test func `a zone that cannot be read stops the start, and the next one goes on from there`() async throws {
            try await `Sync.Database Tests`.inside { folder in
                try await Self.write(folder, prefix: "rulecodes_icloud", Self.row("a", zone: "broken", "a:list|one|1"))
                let database = try `Sync.Database Tests`.open(folder)
                await #expect(throws: Sync.Database.Error.database(.decoding("not a zone"))) {
                    try await Home(database, inheriting: Sync.Database.Inheritance(container: "box", archive: Self.archive))
                }
                try await database.write { db throws(ISO.`9075`.`3`.Error) in
                    try db.execute(script: #"UPDATE inherited."rulecodes_icloud_metadata" SET "zoneName" = 'home'"#)
                }
                let home = try await Home(database, inheriting: Sync.Database.Inheritance(container: "box", archive: Self.archive))
                #expect(await home.records()["a:list"]?.version != nil)
                #expect(try await !Self.isAttached(home))
                database.close()
            }
        }

        @Test func `a store that started without the earlier engine takes nothing over later`() async throws {
            try await `Sync.Database Tests`.inside { folder in
                try await Self.write(folder, prefix: "rulecodes_icloud", Self.row("a", zone: "broken", "a:list|one|1"))
                let database = try `Sync.Database Tests`.open(folder)
                let inheritance = Sync.Database.Inheritance(container: "box", archive: Self.archive)
                await #expect(throws: Sync.Database.Error.self) { try await Home(database, inheriting: inheritance) }
                _ = try await Home(database)
                let home = try await Home(database, inheriting: inheritance)
                #expect(await home.records()["a:list"]?.version == nil)
                #expect(try await home.sent() == ["save a:list", "save b:list", "save d:list"])
                database.close()
            }
        }

        @Test func `a file with no metadata of an earlier engine is passed over`() async throws {
            try await Self.inherit(#"DROP TABLE "rulecodes_icloud_metadata""#) { home async throws in
                #expect(try await home.sent() == ["save a:list", "save b:list", "save d:list"])
                #expect(try await home.sync.store.position() == nil)
            }
        }

        @Test func `a container that no path can name has nothing to take over`() async throws {
            try await `Sync.Database Tests`.inside { folder in
                let database = try `Sync.Database Tests`.open(folder)
                let home = try await Home(database, inheriting: Sync.Database.Inheritance(container: "a\u{0}b", archive: Self.archive))
                #expect(try await home.sent().isEmpty)
                database.close()
            }
        }

        @Test(arguments: [#"DROP TABLE "rulecodes_icloud_stateSerialization""#, #"DELETE FROM "rulecodes_icloud_stateSerialization""#])
        func `with no kept state all records are asked for again`(script: String) async throws {
            try await Self.inherit(Self.row("a", "a:list|one|1"), script) { home async throws in
                #expect(await home.records()["a:list"]?.version != nil)
                #expect(try await home.sync.store.position() == nil)
            }
        }

        @Test func `a record of a kind the app does not know waits, and the place is kept while its assets are read`() async throws {
            try await Self.inherit(Self.row("q", kind: "later", "q:later|early|1")) { home async throws in
                #expect(try await home.texts("SELECT name FROM sync.sync_waiting") == ["q:later"])
                #expect(try await home.sync.store.position() == Self.position)
            }
            try await Self.inherit(Self.row("q", kind: "later", "q:later|early|1|image=new")) { home async throws in
                #expect(try await home.texts("SELECT name FROM sync.sync_waiting") == ["q:later"])
                #expect(try await home.sync.store.position() == nil)
            }
        }

        static let setups = #"CREATE TABLE "rulecodes_icloud_setups" ("name" TEXT NOT NULL, "added" INTEGER NOT NULL, "changed" TEXT NOT NULL);"#
        static let types = #"CREATE TABLE "rulecodes_icloud_recordTypes" ("tableName" TEXT NOT NULL PRIMARY KEY, "tableInfo" TEXT NOT NULL);"#

        @Test func `a row the earlier engine did not write yet is written, and one that is gone without a trace is asked for again`() async throws {
            let gone = Self.row("z", "z:list|early|1")
            let added = Self.setups + #"INSERT INTO "rulecodes_icloud_setups" VALUES ('list', 1, '[]');"#
            for script in [added, Self.types] {
                try await Self.inherit(gone, script) { home async throws in
                    #expect(await home.records()["z:list"]?["title"] == .text("early"))
                    #expect(try await home.sync.store.position() == Self.position)
                }
            }
            let known = Self.types + #"INSERT INTO "rulecodes_icloud_recordTypes" VALUES ('list', '[{"name":"id"},{"name":"title"},{"name":"done"},{"name":"image"}]');"#
            let old = Self.setups + #"INSERT INTO "rulecodes_icloud_setups" VALUES ('list', 0, '[]');"#
            for script in [known, old] {
                try await Self.inherit(gone, script) { home async throws in
                    #expect(await home.records()["z:list"] == nil)
                    #expect(try await home.sync.store.position() == nil)
                }
            }
        }

        @Test func `a column added since the last record is filled from the record`() async throws {
            let setup = Self.setups + #"INSERT INTO "rulecodes_icloud_setups" VALUES ('list', 0, '["title", "image"]');"#
            try await Self.inherit(Self.row("a", "a:list|theirs|1"), setup) { home async throws in
                #expect(try await home.texts("SELECT title FROM list WHERE id = 'a'") == ["theirs"])
                #expect(try await home.sync.store.position() == Self.position)
            }
            try await Self.inherit(Self.row("a", "a:list|theirs|1|image=new"), setup) { home async throws in
                #expect(try await home.sync.store.position() == nil)
            }
            let types = Self.types + #"INSERT INTO "rulecodes_icloud_recordTypes" VALUES ('list', '[{"name":"id"},{"name":"done"},{"name":"image"}]');"#
            try await Self.inherit(Self.row("a", "a:list|theirs|1"), types) { home async throws in
                #expect(try await home.texts("SELECT title FROM list WHERE id = 'a'") == ["theirs"])
            }
        }

        @Test func `a table the earlier engine names no columns of has none added`() async throws {
            try await Self.inherit(Self.row("a", "a:list|theirs|1"), Self.types) { home async throws in
                #expect(try await home.texts("SELECT title FROM list WHERE id = 'a'") == ["one"])
                #expect(try await home.sync.store.position() == Self.position)
            }
        }

        @Test func `a parent column added since the last record leaves the row without a parent, and a known parent is asked for again`() async throws {
            let setup = Self.setups + #"INSERT INTO "rulecodes_icloud_setups" VALUES ('item', 0, '["listID"]');"#
            for (archive, position) in [("w:item|early|1", Self.position), ("w:item|early|1|listID=a", nil)] {
                try await Self.inherit(Self.row("w", kind: "item", archive), setup, main: "INSERT INTO item (id, title) VALUES ('w', 'early')") { home async throws in
                    let record = await home.records()["w:item"]
                    #expect(record != nil && record?.place == Sync.Record.Place(root: Sync.Laws.rules.home))
                    #expect(try await home.sync.store.position() == position)
                }
            }
        }

        @Test func `an asset the earlier engine could not read is still to be read`() async throws {
            let unread = #"""
                CREATE TABLE "rulecodes_icloud_unreadAssets" ("record" TEXT NOT NULL, "zone" TEXT NOT NULL, "owner" TEXT NOT NULL, "key" TEXT NOT NULL);
                INSERT INTO "rulecodes_icloud_unreadAssets" VALUES ('a:list', 'home', 'me', 'image'), ('a:list', 'home', 'me', 'title'), ('b:list', 'home', 'ben', 'image');
                """#
            try await Self.inherit(Self.row("a", "a:list|one|1|image=new"), Self.row("b", "b:list|mine|1|image=new"), unread) { home async throws in
                let records = await home.records()
                #expect(records["a:list"]?["image"] == .asset(Sync.Asset([Byte](utf8: "new"))))
                #expect(records["a:list"]?["title"] == .text("one"))
                #expect(records["b:list"]?["image"] == nil)
                #expect(try await Set(home.sent()) == ["save d:list"])
            }
        }

        @Test func `a value the service never had is sent, though the row was confirmed`() async throws {
            try await Self.inherit(Self.row("a", "a:list|one|1"), main: "UPDATE list SET done = 1") { home async throws in
                #expect(await home.records()["a:list"]?.fields["done"] == Sync.Field(.boolean(true), edited: Time.Instant(secondsSinceUnixEpoch: 9)))
                #expect(try await home.sent().contains("save a:list"))
            }
        }

        @Test func `a record the service had in another zone has no version in this one`() async throws {
            try await Self.inherit(Self.row("a", zone: "other", "a:list|one|1")) { home async throws in
                let record = await home.records()["a:list"]
                #expect(record?.place.zone == Sync.Zone(name: "other") && record?.version == nil)
            }
        }

        @Test func `a deleted root of another account is left, and any other record is deleted`() async throws {
            let rows = [
                Self.row("x", owner: "ben", nil, share: "grant", isDeleted: true), Self.row("y", owner: "ben", nil, isDeleted: true), Self.row("z", nil, share: "grant", isDeleted: true),
            ]
            try await Self.inherit(rows.joined()) { home async throws in
                #expect(try await Set(home.sent()).subtracting(["save a:list", "save b:list", "save d:list"]) == ["leave x:list", "delete y:list", "delete z:list"])
            }
        }

        @Test func `leaving a share deletes nothing that was under it`() async throws {
            let below = """
                INSERT INTO "rulecodes_icloud_metadata" ("recordPrimaryKey", "recordType", "zoneName", "ownerName", "parentRecordPrimaryKey", "parentRecordType", "userModificationTime", "_isDeleted")
                VALUES ('y', 'item', 'home', 'ben', 'x', 'list', 1, 1), ('z', 'part', 'home', 'ben', 'y', 'item', 1, 1);
                CREATE TABLE "rulecodes_icloud_unconfirmedChanges" ("recordName" TEXT, "zoneName" TEXT, "ownerName" TEXT, "isDeletion" INTEGER);
                INSERT INTO "rulecodes_icloud_unconfirmedChanges" VALUES ('share-x:list', 'home', 'ben', 1), ('x:list', 'home', 'ben', 1), ('y:item', 'home', 'ben', 1),
                ('z:part', 'home', 'ben', 1), ('o:item', 'home', 'ben', 1), ('y:item', 'home', 'me', 1);
                """
            try await Self.inherit(below) { home async throws in
                let sent = try await home.sent().filter { !$0.hasPrefix("save") }
                #expect(sent.sorted() == ["delete o:item", "delete y:item", "leave x:list"])
            }
        }

        @Test func `a deletion the service told and nobody applied is applied, of a record and of a share`() async throws {
            let shared = Self.row("b", owner: "ben", "b:list|mine|1")
            let deletions = Self.names("unappliedDeletions", "('a:list', 'home', 'me')", "('share-b:list', 'home', 'ben')")
            try await Self.inherit(Self.row("a", "a:list|one|1"), shared, deletions) { home async throws in
                #expect(Set(await home.records().keys) == ["d:list"])
                #expect(try await home.sent() == ["save d:list"])
            }
        }

        @Test func `a record that waited is taken with its assets, and one that cannot be read is asked for again`() async throws {
            func waiting(_ archive: String?, _ assets: String?) -> String {
                """
                CREATE TABLE "rulecodes_icloud_unsyncedRecordIDs" ("recordName" TEXT, "zoneName" TEXT, "ownerName" TEXT, "record" BLOB, "assets" BLOB);
                INSERT INTO "rulecodes_icloud_unsyncedRecordIDs" VALUES ('w:list', 'home', 'me', \(Self.blob(archive)), \(Self.blob(assets)));
                """
            }
            try await Self.inherit(waiting("w:list|early|1", "bytes")) { home async throws in
                #expect(await home.records()["w:list"]?["image"] == .asset(Sync.Asset([Byte](utf8: "bytes"))))
                #expect(try await home.sync.store.position() == Self.position)
            }
            for archive in [nil, "broken", "w:list|early|1|image=new"] {
                try await Self.inherit(waiting(archive, nil)) { home async throws in
                    #expect(await home.records()["w:list"] == nil)
                    #expect(try await home.sync.store.position() == nil)
                }
            }
        }

        @Test func `records that waited by name alone are asked for again`() async throws {
            try await Self.inherit(Self.names("unsyncedRecordIDs", "('w:list', 'home', 'me')")) { home async throws in #expect(try await home.sync.store.position() == nil) }
            try await Self.inherit(Self.names("unsyncedRecordIDs", "('w:list', 'home', 'me')"), #"DELETE FROM "rulecodes_icloud_unsyncedRecordIDs""#) { home async throws in
                #expect(try await home.sync.store.position() == Self.position)
            }
        }

        @Test func `the time of a field is read from a number and from a text, and nothing else`() async throws {
            func times(_ value: String) -> String {
                """
                CREATE TABLE "rulecodes_icloud_fieldTimes" ("record" TEXT NOT NULL, "key" TEXT NOT NULL, "time");
                INSERT INTO "rulecodes_icloud_fieldTimes" VALUES ('a:list', 'title', \(value));
                """
            }
            for value in ["3000000000", "'3000000000'"] {
                try await Self.inherit(Self.row("a", "a:list|one|1"), times(value)) { home async throws in
                    #expect(await home.records()["a:list"]?.fields["title"]?.edited == Time.Instant(secondsSinceUnixEpoch: 3))
                }
            }
            #expect(try await Self.failure(Self.row("a", "a:list|one|1"), times("NULL")) == .database(.decoding("a column holds no text")))
        }

        @Test func `earlier metadata that is not what the engine wrote stops the start`() async throws {
            let nameless = Self.names("unappliedDeletions", "(NULL, 'home', 'me')")
            #expect(try await Self.failure(nameless) == .database(.decoding("a record name of the earlier metadata")))
            let kindless = Self.types + #"INSERT INTO "rulecodes_icloud_recordTypes" VALUES ('list', '[{}]');"#
            #expect(try await Self.failure(Self.row("a", "a:list|one|1"), kindless) == .database(.decoding("the first column holds no text")))
            let loose = """
                DROP TABLE "rulecodes_icloud_metadata";
                CREATE TABLE "rulecodes_icloud_metadata" ("recordPrimaryKey", "recordType", "zoneName", "ownerName", "parentRecordPrimaryKey", "parentRecordType",
                "_lastKnownServerRecordAllFields", "share", "userModificationTime", "_isDeleted");
                INSERT INTO "rulecodes_icloud_metadata" VALUES ('a', 'list', NULL, 'me', NULL, NULL, NULL, NULL, 1, 0);
                """
            #expect(try await Self.failure(loose) == .database(.decoding("a row of the earlier metadata")))
        }

        @Test func `more rows than one page holds are all taken over`() async throws {
            let rows = (0..<450).map { Self.row("k\($0)", nil, isDeleted: true) }.joined()
            try await Self.inherit(rows) { home async throws in #expect(try await home.sent().count { $0.hasPrefix("delete k") } == 450) }
        }
    }
#endif
