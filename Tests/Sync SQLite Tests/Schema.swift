#if SQLite
    import Byte
    import SQL
    import SQL_Macros

    enum Schema {
        @Table("list") struct List: Hashable, Sendable {
            let id: String
            var title: String?
            var done: Bool?
            var image: [Byte]?
        }

        @Table("item") struct Item: Hashable, Sendable {
            let id: String
            var title: String?
            var listID: String?
        }

        @Table("part") struct Part: Hashable, Sendable {
            let id: String
            var title: String?
            var itemID: String?
        }

        @Table("note") struct Note: Hashable, Sendable {
            let id: String
            var title: String?
            var listID: String?
        }

        @Table("tag") struct Tag: Hashable, Sendable {
            let id: String
            var title: String?
            var listID: String?
        }
    }

    extension Schema {
        static let tables = """
            CREATE TABLE "list" ("id" TEXT NOT NULL PRIMARY KEY, "title" TEXT, "done" INTEGER, "image" BLOB) STRICT;
            CREATE TABLE "item" ("id" TEXT NOT NULL PRIMARY KEY, "title" TEXT, "listID" TEXT REFERENCES "list"("id") ON DELETE CASCADE ON UPDATE CASCADE) STRICT;
            CREATE TABLE "part" ("id" TEXT NOT NULL PRIMARY KEY, "title" TEXT, "itemID" TEXT REFERENCES "item"("id") ON DELETE CASCADE) STRICT;
            CREATE TABLE "note" ("id" TEXT NOT NULL PRIMARY KEY, "title" TEXT, "listID" TEXT REFERENCES "list"("id") ON DELETE CASCADE) STRICT;
            CREATE TABLE "tag" ("id" TEXT NOT NULL PRIMARY KEY, "title" TEXT, "listID" TEXT REFERENCES "list"("id") ON DELETE SET NULL) STRICT;
            """
    }
#endif
