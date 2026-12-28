#if SQLite
    import ISO_9075_2
    import ISO_9075_3
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database.Ledger {
        static let contents = """
            CREATE TABLE IF NOT EXISTS sync."sync_contents" (
              "kind" TEXT NOT NULL,
              "row" TEXT NOT NULL,
              "key" TEXT NOT NULL,
              "content" ANY,
              PRIMARY KEY ("kind", "row", "key")
            ) STRICT, WITHOUT ROWID
            """

        func holding(_ table: Sync.Database.Table) -> [ISO.`9075`.`2`.Fragment] {
            let isRenamed = changes(table.key)
            return [
                holding(table, "INSERT", when: "true", [hold(table) { _ in "true" }]),
                holding(
                    table,
                    "UPDATE",
                    when: table.columns.map(changes).joined(separator: " OR "),
                    ["\(release(table)) AND \(isRenamed);", hold(table) { "(\(changes($0)) OR \(isRenamed))" }]
                ),
                holding(table, "DELETE", when: "true", ["\(release(table));"]),
            ]
        }

        private func changes(_ column: String) -> ISO.`9075`.`2`.Fragment { "OLD.\(quote: column) COLLATE BINARY IS NOT NEW.\(quote: column)" }

        private func holding(_ table: Sync.Database.Table, _ event: String, when: ISO.`9075`.`2`.Fragment, _ body: [ISO.`9075`.`2`.Fragment]) -> ISO.`9075`.`2`.Fragment {
            """
            CREATE TEMP TRIGGER \(quote: "sync_hold_\(event)_\(table.name)") AFTER \(raw: event) ON main.\(quote: table.name)
            FOR EACH ROW WHEN \(when) BEGIN
            \(body.joined(separator: "\n"))
            END
            """
        }

        private func release(_ table: Sync.Database.Table) -> ISO.`9075`.`2`.Fragment {
            #"DELETE FROM "sync_contents" WHERE "kind" = \#(text: table.name) AND "row" = CAST(OLD.\#(quote: table.key) AS TEXT)"#
        }

        private func hold(_ table: Sync.Database.Table, when: (String) -> ISO.`9075`.`2`.Fragment) -> ISO.`9075`.`2`.Fragment {
            let rows = table.columns.map { column -> ISO.`9075`.`2`.Fragment in
                #"""
                SELECT \#(text: table.name), \#(row(table)), \#(text: column), \#(content(table, column)) FROM main.\#(quote: table.name) AS t
                WHERE t.\#(quote: table.key) = NEW.\#(quote: table.key) AND \#(when(column))
                """#
            }
            return #"""
                INSERT INTO "sync_contents" ("kind", "row", "key", "content") \#(rows.joined(separator: " UNION ALL "))
                ON CONFLICT ("kind", "row", "key") DO UPDATE SET "content" = "excluded"."content";
                """#
        }

        private func row(_ table: Sync.Database.Table) -> ISO.`9075`.`2`.Fragment { "CAST(t.\(quote: table.key) AS TEXT)" }

        private func content(_ table: Sync.Database.Table, _ column: String) -> ISO.`9075`.`2`.Fragment {
            let value: ISO.`9075`.`2`.Fragment = "t.\(quote: column)"
            guard !table.references.contains(where: { $0.column == column }) else { return value }
            return #"CASE WHEN typeof(\#(value)) IN ('text', 'blob') AND octet_length(\#(value)) > 32 THEN "sync_digest"(CAST(\#(value) AS BLOB)) ELSE \#(value) END"#
        }
    }

    extension Sync.Database.Ledger {
        func notice(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            for table in ordered {
                let columns: ISO.`9075`.`2`.Fragment = table.columns.map { "\(text: $0)" }.joined(separator: ", ")
                try db.run(
                    #"""
                    DELETE FROM "sync_contents" WHERE "kind" = \#(text: table.name) AND ("key" NOT IN (\#(columns))
                    OR "row" NOT IN (SELECT \#(row(table)) FROM main.\#(quote: table.name) AS t WHERE t.\#(quote: table.key) IS NOT NULL))
                    """#
                )
                for column in table.columns where column != table.key { try notice(column, in: table, db) }
            }
        }

        private func notice(_ column: String, in table: Sync.Database.Table, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            let (row, content) = (row(table), content(table, column))
            let isOpen: ISO.`9075`.`2`.Fragment = #"""
                NOT EXISTS (SELECT 1 FROM "sync_records" AS r WHERE r."name" = \#(row) || ':' || \#(text: table.name) AND r."isReadonly")
                """#
            try release(column, in: table, db)
            let changed = try db.texts(
                #"""
                UPDATE sync."sync_contents" AS c SET "content" = \#(content) FROM main.\#(quote: table.name) AS t
                WHERE c."kind" = \#(text: table.name) AND c."row" = \#(row) AND c."key" = \#(text: column) AND c."content" IS NOT \#(content) AND \#(isOpen)
                RETURNING "row"
                """#
            )
            for row in changed { try stamp(row, column, in: table, db) }
            try db.run(
                #"""
                INSERT INTO "sync_contents" ("kind", "row", "key", "content")
                SELECT \#(text: table.name), \#(row), \#(text: column), \#(content) FROM main.\#(quote: table.name) AS t WHERE t.\#(quote: table.key) IS NOT NULL AND NOT EXISTS (
                  SELECT 1 FROM "sync_contents" AS c WHERE c."kind" = \#(text: table.name) AND c."row" = \#(row) AND c."key" = \#(text: column)
                ) AND \#(isOpen)
                """#
            )
        }

        private func release(_ column: String, in table: Sync.Database.Table, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            for reference in table.references where reference.column == column {
                guard let target = tables[reference.target] else { continue }
                try db.run(
                    #"""
                    DELETE FROM "sync_contents" WHERE "kind" = \#(text: table.name) AND "key" = \#(text: column) AND "content" IS NOT NULL
                    AND NOT EXISTS (SELECT 1 FROM main.\#(quote: target.name) AS p WHERE p.\#(quote: target.key) = "sync_contents"."content")
                    AND "row" IN (SELECT \#(row(table)) FROM main.\#(quote: table.name) AS t WHERE t.\#(quote: column) IS NULL)
                    """#
                )
            }
        }

        private func stamp(_ row: String, _ column: String, in table: Sync.Database.Table, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            let name = table.name(of: row).underlying
            guard try db.holds(#"SELECT 1 FROM "sync_records" WHERE "name" = \#(.text(name))"#) else { return }
            try db.run(
                #"""
                INSERT INTO "sync_fields" ("name", "key", "edited") VALUES (\#(.text(name)), \#(.text(column)), "sync_now"())
                ON CONFLICT ("name", "key", "isWaiting") DO UPDATE SET "edited" = "edited" + 1,
                "digest" = NULL, "form" = NULL, "integer" = NULL, "real" = NULL, "text" = NULL, "bytes" = NULL
                """#
            )
            try db.run(
                #"""
                INSERT INTO "sync_journal" ("name", "kind", "key", "moment")
                SELECT "name", "kind", "key", "chosen" + 1 FROM "sync_records" WHERE "name" = \#(.text(name))
                ON CONFLICT ("name") DO UPDATE SET "moment" = max("moment", "excluded"."moment")
                """#
            )
        }
    }
#endif
