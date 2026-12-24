#if SQLite
    import ISO_9075_3
    public import SQL
    import SQLite
    import SQLite_SQL
    public import Sync

    extension Sync.Database {
        public var store: Sync.Store {
            Sync.Store(
                changes: { input throws(Sync.Unavailable) in
                    let limit = input.limit
                    return try await answer { ledger, db throws(ISO.`9075`.`3`.Error) in try ledger.changes(limit: limit, db) }
                },
                apply: { input throws(Sync.Unavailable) in
                    let batch = input.batch
                    return try await answer { ledger, db throws(ISO.`9075`.`3`.Error) in try ledger.apply(batch, db) }
                },
                settle: { input throws(Sync.Unavailable) in
                    let outcomes = input.outcomes
                    return try await answer { ledger, db throws(ISO.`9075`.`3`.Error) in try ledger.settle(outcomes, db) }
                },
                account: { input throws(Sync.Unavailable) in
                    let account = input.account
                    return try await answer { ledger, db throws(ISO.`9075`.`3`.Error) in try ledger.account(account, db) }
                },
                position: { _ throws(Sync.Unavailable) in
                    try await answer { _, db throws(ISO.`9075`.`3`.Error) in try State.all.fetch.one(db)?.position.map { Sync.Position(bytes: $0) } }
                }
            )
        }

        private func answer<Value: Sendable>(
            _ body: @Sendable (Ledger, borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Value
        ) async throws(Sync.Unavailable) -> Value {
            do throws(ISO.`9075`.`3`.Error) {
                return try await writing { db throws(ISO.`9075`.`3`.Error) in
                    try ledger.reconcile(db)
                    return try body(ledger, db)
                }
            } catch {
                throw Sync.Unavailable(reason: "\(error)")
            }
        }
    }

    extension Sync.Database {
        public func records() async throws(Sync.Unavailable) -> [Sync.Record.Name: Sync.Record] {
            try await answer { ledger, db throws(ISO.`9075`.`3`.Error) in
                var records: [Sync.Record.Name: Sync.Record] = [:]
                for entry in try Entry.where({ $0.kind.in(ledger.names) }).fetch.all(db) { records[entry.id.name] = ledger.given(try ledger.record(entry, db)) }
                return records
            }
        }

        public func record(_ id: Sync.Record.ID) async throws(Sync.Unavailable) -> Sync.Record? {
            try await answer { ledger, db throws(ISO.`9075`.`3`.Error) in
                guard let entry = try ledger.entry(id.name, db), entry.id == id else { return nil }
                return ledger.given(try ledger.record(entry, db))
            }
        }

        public func shares() async throws(Sync.Unavailable) -> [Sync.Share] {
            try await answer { _, db throws(ISO.`9075`.`3`.Error) in
                try Grant.order { $0.name }.fetch.all(db).map { Sync.Share(root: $0.id, access: $0.isReadonly ? .read : .write, data: $0.data) }
            }
        }

        public static func name<Row: SQL.Keyed.Table>(of row: Row) -> Sync.Record.Name where Row.PrimaryKey.QueryOutput: Sync.Identifier {
            Sync.Record.Name(_unchecked: "\(row.primaryKey.text):\(Row.primary.name)")
        }
    }
#endif
