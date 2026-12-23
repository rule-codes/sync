#if SQLite
    import ISO_9075
    import ISO_9075_Call_Level_Interface
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database.Ledger {
        func start(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try reconcile(db)
            try restore(db)
            try fill(db)
            try enroll(db)
            try reconcile(db)
            try adopt([], db)
            try permit(db)
        }

        private func restore(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            var lost: [String] = []
            for name in names {
                guard let table = tables[name] else { continue }
                lost += try db.texts(
                    #"""
                    SELECT "name" FROM "sync_records" WHERE "kind" = \#(.text(name))
                    AND NOT EXISTS (SELECT 1 FROM main.\#(quote: name) AS t WHERE t.\#(quote: table.key) = "sync_records"."key")
                    """#
                )
            }
            guard !lost.isEmpty else { return }
            for name in lost { try drop(Sync.Record.Name(_unchecked: name), db) }
            try Sync.Database.State.update { $0.position = #bind(nil) }.execute(db)
        }

        private func fill(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            for name in names {
                guard let table = tables[name] else { continue }
                let kept = Sync.Database.Stamp.where { !$0.isWaiting && $0.form.isNot(nil) && $0.form.isNot(#bind(.unread)) && $0.key.in(table.columns) }
                for entry in try Sync.Database.Entry.where({ $0.kind.eq(name) && $0.name.in(kept.select(\.name)) }).fetch.all(db) {
                    let row = try table.read(db, entry.key) ?? [:]
                    let whole = try record(entry, db)
                    var fields = whole.fields
                    for (key, field) in whole.fields {
                        if let value = row[key.underlying] { fields[key] = Sync.Field(value, edited: field.edited) }
                    }
                    let last = Sync.Record(name: whole.name, kind: whole.kind, place: whole.place, fields: fields, version: whole.version)
                    _ = try update(last, to: whole, db)
                }
            }
        }

        private func enroll(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            for name in names {
                guard let table = tables[name] else { continue }
                let own: ISO.`9075`.Fragment = "t.\(quote: table.key) || ':' || \(text: name)"
                try db.run(
                    #"""
                    INSERT OR IGNORE INTO "sync_journal" ("name", "kind", "key", "moment")
                    SELECT \#(own), \#(text: name), t.\#(quote: table.key), "sync_now"() FROM main.\#(quote: name) AS t
                    WHERE NOT EXISTS (SELECT 1 FROM "sync_records" WHERE "name" = \#(own)) ORDER BY t.\#(quote: table.key)
                    """#
                )
                let columns: ISO.`9075`.Fragment = table.columns.map { "(\(text: $0))" }.joined(separator: ", ")
                try db.run(
                    #"""
                    INSERT OR IGNORE INTO "sync_fields" ("name", "key", "edited")
                    SELECT j."name", c."column1", j."moment" FROM "sync_journal" AS j CROSS JOIN (VALUES \#(columns)) AS c WHERE j."kind" = \#(text: name)
                    """#
                )
            }
        }
    }

    extension Sync.Database.Ledger {
        func reconcile(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            let touches = Dictionary(grouping: try Sync.Database.Touch.order { $0.name }.fetch.all(db), by: \.kind)
            guard !touches.isEmpty else { return }
            var gone: [Sync.Database.Touch] = []
            for name in names {
                guard let table = tables[name] else { continue }
                for touch in touches[name] ?? [] {
                    if try exists(name, touch.key, db) { try settle(touch, table, db) } else { gone.append(touch) }
                }
            }
            for touch in gone { try lose(touch, db) }
            try Sync.Database.Touch.delete().execute(db)
        }

        private func lose(_ touch: Sync.Database.Touch, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            let name = Sync.Record.Name(_unchecked: touch.name)
            guard let entry = try entry(name, db) else { return try drop(name, db) }
            guard entry.parent == nil, entry.owner != nil else {
                return try cascade(entry, at: Time.Instant(stamp: touch.moment), isQueued: true, db)
            }
            try forget(entry, db)
            try remove(entry.id, isLeaving: true, db)
        }

        private func settle(_ touch: Sync.Database.Touch, _ table: Sync.Database.Table, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            let (name, moment) = (Sync.Record.Name(_unchecked: touch.name), Time.Instant(stamp: touch.moment))
            let kind = Sync.Record.Kind(_unchecked: table.name)
            let above = try above(table, touch.key, db)
            guard let entry = try entry(name, db) else {
                let entry = Sync.Database.Entry(Sync.Record(name: name, kind: kind, place: rules.place(kind, under: above, chosen: moment)), key: touch.key)
                try Sync.Database.Entry.insert { entry }.execute(db)
                return try queue(entry, afresh: true, db)
            }
            try queue(entry, db)
            guard let parent = table.parent, above?.name.underlying != entry.parent else { return }
            if above == nil, entry.owner != nil, let last = entry.place.parent, try !exists(parent.target, key(of: last, parent.target), db) { return }
            let place = rules.place(kind, under: above, chosen: moment)
            _ = try relocate(entry, to: place.after(entry.place.chosen), db)
        }
    }
#endif
