#if SQLite
    import ISO_9075_2
    import ISO_9075_3
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database.Ledger {
        func install(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            for statement in Self.tables { try db.run(ISO.`9075`.`2`.Fragment(statement)) }
            for trigger in try db.texts("SELECT \"name\" FROM sqlite_temp_master WHERE \"type\" = 'trigger' AND \"name\" LIKE 'sync\\_%' ESCAPE '\\'") {
                try db.run("DROP TRIGGER temp.\(quote: trigger)")
            }
            for table in ordered {
                try db.run(inserting(table))
                try db.run(updating(table))
                try db.run(renaming(table))
                try db.run(deleting(table))
                for trigger in holding(table) { try db.run(trigger) }
            }
        }

        private static let tables = [
            """
            CREATE TABLE IF NOT EXISTS sync."sync_records" (
              "name" TEXT NOT NULL PRIMARY KEY,
              "kind" TEXT NOT NULL,
              "key" TEXT NOT NULL,
              "zone" TEXT NOT NULL,
              "owner" TEXT,
              "parent" TEXT,
              "chosen" INTEGER NOT NULL,
              "version" BLOB,
              "isReadonly" INTEGER NOT NULL,
              "position" INTEGER,
              "revision" INTEGER NOT NULL,
              "isRejected" INTEGER NOT NULL
            ) STRICT
            """,
            #"CREATE INDEX IF NOT EXISTS sync."sync_records_parent" ON "sync_records"("parent")"#,
            #"CREATE INDEX IF NOT EXISTS sync."sync_records_position" ON "sync_records"("position") WHERE "position" IS NOT NULL"#,
            #"CREATE INDEX IF NOT EXISTS sync."sync_records_owner" ON "sync_records"("owner", "zone")"#,
            """
            CREATE TABLE IF NOT EXISTS sync."sync_fields" (
              "name" TEXT NOT NULL,
              "key" TEXT NOT NULL,
              "isWaiting" INTEGER NOT NULL DEFAULT 0,
              "edited" INTEGER NOT NULL,
              "digest" BLOB,
              "form" INTEGER,
              "integer" INTEGER,
              "real" REAL,
              "text" TEXT,
              "bytes" BLOB,
              PRIMARY KEY ("name", "key", "isWaiting")
            ) STRICT, WITHOUT ROWID
            """,
            """
            CREATE TABLE IF NOT EXISTS sync."sync_waiting" (
              "name" TEXT NOT NULL PRIMARY KEY,
              "kind" TEXT NOT NULL,
              "zone" TEXT NOT NULL,
              "owner" TEXT,
              "parent" TEXT,
              "chosen" INTEGER NOT NULL,
              "version" BLOB,
              "position" INTEGER,
              "revision" INTEGER NOT NULL
            ) STRICT
            """,
            """
            CREATE TABLE IF NOT EXISTS sync."sync_removals" (
              "position" INTEGER NOT NULL PRIMARY KEY,
              "name" TEXT NOT NULL,
              "zone" TEXT NOT NULL,
              "owner" TEXT,
              "isLeaving" INTEGER NOT NULL
            ) STRICT
            """,
            #"CREATE INDEX IF NOT EXISTS sync."sync_removals_name" ON "sync_removals"("name")"#,
            #"CREATE TABLE IF NOT EXISTS sync."sync_vacancies" ("name" TEXT NOT NULL, "zone" TEXT NOT NULL, "owner" TEXT) STRICT"#,
            """
            CREATE TABLE IF NOT EXISTS sync."sync_shares" (
              "name" TEXT NOT NULL,
              "zone" TEXT NOT NULL,
              "owner" TEXT,
              "isReadonly" INTEGER NOT NULL,
              "data" BLOB
            ) STRICT
            """,
            """
            CREATE TABLE IF NOT EXISTS sync."sync_journal" (
              "name" TEXT NOT NULL PRIMARY KEY,
              "kind" TEXT NOT NULL,
              "key" TEXT NOT NULL,
              "moment" INTEGER NOT NULL
            ) STRICT
            """,
            """
            CREATE TABLE IF NOT EXISTS sync."sync_state" (
              "id" INTEGER NOT NULL PRIMARY KEY CHECK ("id" = 1),
              "revision" INTEGER NOT NULL,
              "position" BLOB
            ) STRICT
            """,
            #"INSERT OR IGNORE INTO sync."sync_state" ("id", "revision") VALUES (1, 0)"#,
            contents,
        ]
    }

    extension Sync.Database.Ledger {
        private func name(_ table: Sync.Database.Table, of row: ISO.`9075`.`2`.Fragment) -> ISO.`9075`.`2`.Fragment {
            #"(\#(row).\#(quote: table.key) || ':' || \#(text: table.name))"#
        }

        private func above(_ table: Sync.Database.Table, of row: ISO.`9075`.`2`.Fragment) -> ISO.`9075`.`2`.Fragment? {
            guard let parent = table.parent, let target = tables[parent.target] else { return nil }
            return #"SELECT p.\#(quote: target.key) || ':' || \#(text: target.name) FROM main.\#(quote: target.name) AS p WHERE p.\#(quote: target.key) = \#(row).\#(quote: parent.column)"#
        }

        private func refusal(of names: [ISO.`9075`.`2`.Fragment], when condition: ISO.`9075`.`2`.Fragment? = nil) -> ISO.`9075`.`2`.Fragment {
            #"""
            SELECT RAISE(ABORT, \#(text: Sync.Database.Abort.permission.rawValue))
            WHERE EXISTS (SELECT 1 FROM "sync_records" WHERE "name" IN (\#(names.joined(separator: ", "))) AND "isReadonly")\#(condition.map { " AND \($0)" } ?? "");
            """#
        }

        private func validity(_ name: ISO.`9075`.`2`.Fragment) -> ISO.`9075`.`2`.Fragment {
            """
            SELECT RAISE(ABORT, \(text: Sync.Database.Abort.name.rawValue))
            WHERE substr(\(name), 1, 1) = '_' OR length(CAST(\(name) AS BLOB)) > 255 OR length(CAST(\(name) AS BLOB)) <> length(\(name));
            """
        }

        private func journal(_ table: Sync.Database.Table, _ row: ISO.`9075`.`2`.Fragment) -> ISO.`9075`.`2`.Fragment {
            #"""
            INSERT INTO "sync_journal" ("name", "kind", "key", "moment")
            VALUES (\#(name(table, of: row)), \#(text: table.name), \#(row).\#(quote: table.key), "sync_now"())
            ON CONFLICT ("name") DO UPDATE SET "moment" = max("moment", "excluded"."moment");
            """#
        }

        private func stamps(_ table: Sync.Database.Table, all: Bool) -> ISO.`9075`.`2`.Fragment {
            let rows = table.columns.map { column -> ISO.`9075`.`2`.Fragment in
                let condition: ISO.`9075`.`2`.Fragment = all ? "true" : "OLD.\(quote: column) IS NOT NEW.\(quote: column)"
                return #"SELECT \#(name(table, of: "NEW")), \#(text: column), "sync_now"() WHERE \#(condition)"#
            }
            return #"""
                INSERT INTO "sync_fields" ("name", "key", "edited") \#(rows.joined(separator: " UNION ALL "))
                ON CONFLICT ("name", "key", "isWaiting") DO UPDATE SET "edited" = max("excluded"."edited", "edited" + 1),
                "digest" = NULL, "form" = NULL, "integer" = NULL, "real" = NULL, "text" = NULL, "bytes" = NULL;
                """#
        }

        private func trigger(_ table: Sync.Database.Table, _ role: String, _ event: String, when: ISO.`9075`.`2`.Fragment = "true", _ body: [ISO.`9075`.`2`.Fragment]) -> ISO.`9075`.`2`.Fragment {
            """
            CREATE TEMP TRIGGER \(quote: "sync_\(role)_\(table.name)") AFTER \(raw: event) ON main.\(quote: table.name)
            FOR EACH ROW WHEN NOT "sync_applying"() AND (\(when)) BEGIN
            \(body.joined(separator: "\n"))
            END
            """
        }

        private func inserting(_ table: Sync.Database.Table) -> ISO.`9075`.`2`.Fragment {
            let own = name(table, of: "NEW")
            let names = [own] + (above(table, of: "NEW").map { ["(\($0))"] } ?? [])
            return trigger(table, "insert", "INSERT", [validity(own), refusal(of: names), stamps(table, all: true), journal(table, "NEW")])
        }

        private func updating(_ table: Sync.Database.Table) -> ISO.`9075`.`2`.Fragment {
            let own = name(table, of: "NEW")
            var refusals = [refusal(of: [own])]
            if let parent = table.parent, let before = above(table, of: "OLD"), let after = above(table, of: "NEW") {
                refusals = [
                    refusal(of: [own], when: "(OLD.\(quote: parent.column) IS NULL OR EXISTS (\(before)))"),
                    refusal(of: ["(\(after))"]),
                ]
            }
            let changed = table.columns.filter { $0 != table.key }.map { column -> ISO.`9075`.`2`.Fragment in "OLD.\(quote: column) IS NOT NEW.\(quote: column)" }
            return trigger(
                table,
                "update",
                "UPDATE",
                when: "OLD.\(quote: table.key) IS NEW.\(quote: table.key) AND (\(changed.isEmpty ? "false" : changed.joined(separator: " OR ")))",
                refusals + [stamps(table, all: false), journal(table, "NEW")]
            )
        }

        private func renaming(_ table: Sync.Database.Table) -> ISO.`9075`.`2`.Fragment {
            let own = name(table, of: "NEW")
            let names = [own, name(table, of: "OLD")] + (above(table, of: "NEW").map { ["(\($0))"] } ?? [])
            return trigger(
                table,
                "rename",
                "UPDATE",
                when: "OLD.\(quote: table.key) IS NOT NEW.\(quote: table.key)",
                [validity(own), refusal(of: names), stamps(table, all: true), journal(table, "OLD"), journal(table, "NEW")]
            )
        }

        private func deleting(_ table: Sync.Database.Table) -> ISO.`9075`.`2`.Fragment {
            var refusals: [ISO.`9075`.`2`.Fragment] = []
            if let parent = table.parent, let above = above(table, of: "OLD") {
                refusals = [refusal(of: [name(table, of: "OLD")], when: "(OLD.\(quote: parent.column) IS NULL OR EXISTS (\(above)))")]
            }
            return trigger(table, "delete", "DELETE", refusals + [journal(table, "OLD")])
        }
    }
#endif
