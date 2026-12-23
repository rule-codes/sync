#if SQLite
    public import SQL
    import SQL_Macros
    public import Sync

    extension Sync.Database {
        @Table("sync_records")
        public struct Metadata: Hashable, Sendable {
            @Column(primaryKey: true)
            public let name: String
            public let kind: String
            public let key: String
            public let zone: String
            public let owner: String?
            public let parent: String?
            public let isReadonly: Bool
        }
    }

    extension Sync.Database.Metadata.Definition {
        public var isShared: some SQL.Query.Expression<Bool> {
            #sql(#"EXISTS (SELECT 1 FROM "sync_shares" AS s WHERE s."name" = \#(name) AND s."zone" = \#(zone) AND s."owner" IS \#(owner))"#, as: Bool.self)
        }
    }

    extension Sync.Database {
        public static func name<Columns: SQL.Keyed.Definition>(of columns: Columns) -> some SQL.Query.Expression<String>
        where Columns.PrimaryKey.QueryOutput: Sync.Identifier {
            #sql("\(columns.primaryKey) || ':' || \(text: Columns.QueryValue.primary.name)", as: String.self)
        }
    }
#endif
