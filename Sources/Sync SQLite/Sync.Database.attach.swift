#if SQLite
    public import ISO_9075_3
    import Path
    public import SQL
    public import SQLite
    public import SQLite_SQL
    public import Sync

    extension Sync.Database {
        public init<each Shared: SQL.Keyed.Table & SendableMetatype, each Private: SQL.Keyed.Table & SendableMetatype>(
            _ database: SQLite.Database,
            tables: repeat (each Shared).Type,
            privates: repeat (each Private).Type,
            home: Sync.Zone,
            inheriting inheritance: Inheritance? = nil,
            now: @escaping @Sendable () -> Time.Instant
        ) async throws(Error)
        where
            repeat (each Shared).PrimaryKey.QueryOutput: Sync.Identifier,
            repeat (each Shared).Definition.Primary: SQL.Columns.Writable,
            repeat (each Private).PrimaryKey.QueryOutput: Sync.Identifier,
            repeat (each Private).Definition.Primary: SQL.Columns.Writable
        {
            var found: [Table] = []
            repeat found.append(Table(each tables, isPrivate: false))
            repeat found.append(Table(each privates, isPrivate: true))
            try await self.init(database, tables: found, home: home, inheriting: inheritance, now: now)
        }

        init(
            _ database: SQLite.Database,
            tables: [Table],
            home: Sync.Zone,
            inheriting inheritance: Inheritance?,
            now: @escaping @Sendable () -> Time.Instant
        ) async throws(Error) {
            let (ledger, isInheriting): (Ledger, Bool)
            do throws(ISO.`9075`.`3`.Failure<Error>) {
                (ledger, isInheriting) = try await database.write(transaction: .omitted) { (db: borrowing SQLite.Connection) throws(Error) in
                    db.add(function: Now(read: now))
                    db.add(function: Applying())
                    db.add(function: Digest())
                    let ledger = try Ledger(tables: tables, home: home, reading: db)
                    do throws(ISO.`9075`.`3`.Error) {
                        try Self.attach(db)
                        return (ledger, try inheritance?.open(on: db) ?? false)
                    } catch {
                        throw .database(error)
                    }
                }
            } catch {
                switch error {
                case .database(let error): throw .database(error)
                case .body(let error): throw error
                }
            }
            self.init(database: database, ledger: ledger)
            do throws(ISO.`9075`.`3`.Error) {
                try await writing { db throws(ISO.`9075`.`3`.Error) in
                    var found: Inheritance.Import?
                    if isInheriting, let inheritance { found = try Inheritance.Import(inheritance.archive, into: ledger, db) }
                    try ledger.install(db)
                    try found?.run(db)
                    try ledger.start(db)
                }
                if isInheriting { try await database.write(transaction: .omitted) { db throws(ISO.`9075`.`3`.Error) in try Inheritance.close(on: db) } }
            } catch {
                throw .database(error)
            }
        }

        func writing<Value: Sendable>(
            _ body: @Sendable (borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Value
        ) async throws(ISO.`9075`.`3`.Error) -> Value {
            let result: Result<Value, ISO.`9075`.`3`.Error> = await Self.$isApplying.withValue(true) {
                do throws(ISO.`9075`.`3`.Error) {
                    return .success(
                        try await database.write(transaction: .opened) { (db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) in try body(db) }
                    )
                } catch {
                    return .failure(error)
                }
            }
            switch result {
            case .success(let value): return value
            case .failure(let error): throw error
            }
        }
    }

    extension Sync.Database {
        public static func attach(_ connection: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            let main = try connection.texts(#"SELECT "file" FROM pragma_database_list WHERE "name" = 'main'"#).joined()
            guard try !connection.holds(#"SELECT 1 FROM pragma_database_list WHERE "name" = 'sync'"#) else { return }
            try connection.run(#"ATTACH DATABASE \#(.text(main.isEmpty ? ":memory:" : path(beside: main))) AS "sync""#)
            guard !main.isEmpty else { return }
            _ = try connection.texts(#"PRAGMA "sync".journal_mode = WAL"#)
            do throws(ISO.`9075`.`3`.Error) {
                try connection.run(#"PRAGMA "sync".user_version = 0"#)
            } catch {
                guard let code = SQLite.Error.Code(error), SQLite.Error.Code(primary: code) == .readonly else { throw error }
            }
        }

        private static func path(beside main: String) -> String {
            let (folder, file) = parts(of: main)
            return "\(folder).\(file).sync"
        }

        static func parts(of main: String) -> (folder: Substring, file: String) {
            let file = main.reversed().prefix { $0 != "/" && $0 != "\\" }
            return (main.dropLast(file.count), String(file.reversed()))
        }
    }
#endif
