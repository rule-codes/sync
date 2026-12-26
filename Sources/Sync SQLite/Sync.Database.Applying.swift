#if SQLite
    public import ISO_9075_2
    public import SQL
    public import SQLite_SQL
    public import Sync

    extension Sync.Database {
        @frozen public struct Applying: SQLite.Function.Scalar {
            public init() {}
        }
    }

    extension Sync.Database.Applying {
        public typealias Input = ()
        public typealias Output = Bool

        public var name: String { "sync_applying" }
        public var argumentCount: Int? { 0 }
        public var isDeterministic: Bool { false }

        public func invoke(_: inout some SQL.Query.Decoder) throws(ISO.`9075`.`2`.Value.Failure) -> ISO.`9075`.`2`.Value {
            .bool(Sync.Database.isApplying)
        }
    }

    extension Sync.Database.Applying: Hashable {}
#endif
