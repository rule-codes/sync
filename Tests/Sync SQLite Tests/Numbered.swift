#if SQLite
    import SQL
    import SQL_Macros
    public import Sync
    public import Sync_SQLite

    enum Numbered {
        @Table("shelf") struct Shelf: Hashable, Sendable {
            let id: Int
            var title: String?
        }

        @Table("book") struct Book: Hashable, Sendable {
            let id: Int
            var shelfID: Int?
        }
    }

    extension Numbered {
        static let tables = """
            CREATE TABLE "shelf" ("id" INTEGER NOT NULL PRIMARY KEY, "title" TEXT) STRICT;
            CREATE TABLE "book" ("id" INTEGER NOT NULL PRIMARY KEY, "shelfID" INTEGER REFERENCES "shelf"("id") ON DELETE CASCADE) STRICT;
            """
    }

    extension Int: Sync.Identifier {
        public var text: String { String(self) }
    }
#endif
