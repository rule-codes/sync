#if SQLite
    import ISO_9075_3
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync
    import Sync_SQLite
    import Sync_Test_Support

    enum Linked {
        @Table("mark") struct Mark: Hashable, Sendable {
            let id: String
            var title: String?
            var itemID: String?
            var tagID: String?
        }

        @Table("remark") struct Remark: Hashable, Sendable {
            let id: String
            var title: String?
            var markID: String?
        }

        @Table("pin") struct Pin: Hashable, Sendable {
            let id: String
            var markID: String?
        }
    }

    extension Linked {
        static let tables = """
            CREATE TABLE "mark" ("id" TEXT NOT NULL PRIMARY KEY, "title" TEXT, "itemID" TEXT REFERENCES "item"("id") ON DELETE CASCADE,
            "tagID" TEXT REFERENCES "tag"("id") ON DELETE CASCADE) STRICT;
            CREATE TABLE "remark" ("id" TEXT NOT NULL PRIMARY KEY, "title" TEXT, "markID" TEXT REFERENCES "mark"("id") ON DELETE CASCADE) STRICT;
            CREATE TABLE "pin" ("id" TEXT NOT NULL PRIMARY KEY, "markID" TEXT REFERENCES "mark"("id") ON DELETE SET NULL) STRICT;
            """

        static func open(_ moment: Moment, _ database: SQLite.Database? = nil) async throws -> Sync.Database {
            let made = try database ?? SQLite.Database()
            if database == nil { try await made.write { db throws(ISO.`9075`.`3`.Error) in try db.execute(script: Schema.tables + tables) } }
            return try await Sync.Database(
                made,
                tables: Schema.List.self,
                Schema.Item.self,
                Schema.Tag.self,
                Mark.self,
                Remark.self,
                Pin.self,
                privates: Schema.Note.self,
                home: Sync.Laws.rules.home,
                now: { moment.now }
            )
        }
    }
#endif
