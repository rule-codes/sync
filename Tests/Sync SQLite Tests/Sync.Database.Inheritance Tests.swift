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

    @Suite struct `Sync.Database.Inheritance Tests` {
        static let archive = Sync.Archive(
            record: { input throws(Sync.Unavailable) in
                let parts = String(decoding: input.archive.map(\.bitPattern), as: UTF8.self).split(separator: "|").map(String.init)
                guard parts.count == 3 else { throw Sync.Unavailable(reason: "not a record") }
                let kind = Sync.Record.Kind(_unchecked: String(parts[0].drop { $0 != ":" }.dropFirst()))
                let moment = Time.Instant(secondsSinceUnixEpoch: 2)
                let place = Sync.Record.Place(root: input.rules.home)
                var fields: [Sync.Field.Key: Sync.Field] = ["id": Sync.Field(.text(String(parts[0].prefix { $0 != ":" })), edited: moment)]
                fields["title"] = Sync.Field(.text(parts[1]), edited: moment)
                fields["later"] = Sync.Field(.text("kept"), edited: moment)
                return Sync.Record(name: Sync.Record.Name(_unchecked: parts[0]), kind: kind, place: place, fields: fields, version: Sync.Record.Version(bytes: input.archive))
            },
            share: { input throws(Sync.Unavailable) in Sync.Share(root: input.root, access: .read, data: input.archive) },
            position: { input throws(Sync.Unavailable) in Sync.Position(bytes: [Byte](utf8: input.states.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))) },
            zone: { input throws(Sync.Unavailable) in Sync.Zone(name: input.name, owner: input.owner == "me" ? .current : .other(input.owner)) }
        )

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
                #expect(try await home.texts("SELECT count(*) FROM pragma_database_list WHERE name = 'inherited'") == ["0"])
                home.sync.database.close()
            }
        }
    }
#endif
