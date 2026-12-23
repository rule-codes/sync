#if SQLite
    import ISO_9075
    import ISO_9075_Call_Level_Interface
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database.Ledger {
        func next(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Int64 {
            try Sync.Database.State.update { $0.revision = #sql("\"revision\" + 1") }.returning(\.revision).fetch.one(db) ?? 0
        }

        func queue(_ entry: Sync.Database.Entry, afresh: Bool = false, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            let revision = try next(db)
            try Sync.Database.Entry.named(entry.id.name).update {
                $0.position = #bind(afresh ? revision : entry.position ?? revision)
                $0.revision = revision
                $0.isRejected = false
            }
            .execute(db)
        }

        func dequeue(_ name: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try Sync.Database.Entry.named(name).update {
                $0.position = #bind(nil)
                $0.isRejected = false
            }
            .execute(db)
        }

        func remove(_ id: Sync.Record.ID, isLeaving: Bool = false, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try Sync.Database.Removal.of(id).where { $0.isLeaving.eq(isLeaving) }.delete().execute(db)
            let position = try next(db)
            try Sync.Database.Removal.insert {
                Sync.Database.Removal(position: position, name: id.name.underlying, zone: id.zone.name, owner: id.zone.other, isLeaving: isLeaving)
            }
            .execute(db)
        }

        func removal(_ id: Sync.Record.ID) -> SQL.Where<Sync.Database.Removal> { Sync.Database.Removal.of(id).where { !$0.isLeaving } }

        func version(_ version: Sync.Record.Version?, of name: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try Sync.Database.Entry.named(name).update { $0.version = #bind(version?.bytes) }.execute(db)
        }

        func place(_ name: Sync.Record.Name, at place: Sync.Record.Place, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try Sync.Database.Entry.named(name).update {
                $0.zone = place.zone.name
                $0.owner = #bind(place.zone.other)
                $0.parent = #bind(place.parent?.underlying)
                $0.chosen = place.chosen.stamp
            }
            .execute(db)
        }
    }

    extension Sync.Database.Ledger {
        func changes(limit: Cardinal, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> [Sync.Pending] {
            let limit = Int(clamping: limit)
            guard limit > 0 else { return [] }
            let names = names
            let sendable = Sync.Database.Entry.where { $0.position.isNot(nil) && !$0.isRejected && $0.kind.in(names) }
            var queued = try Sync.Database.Removal.order { $0.position }.limit(limit).fetch.all(db).map { removal in
                (position: removal.position, entry: Sync.Database.Entry?.none, change: Optional(removal.pending))
            }
            let absent = Sync.Database.Absence.where { $0.position.isNot(nil) && $0.kind.in(names) }
            queued += try absent.order { $0.position }.limit(limit).fetch.all(db).map { absence throws(ISO.`9075`.Error) in
                let record = given(try waiting(absence, db).record)
                return (absence.position ?? 0, nil, Sync.Pending(.save(record), revision: Cardinal(UInt(clamping: absence.revision))))
            }
            queued += try sendable.order { $0.position }.limit(limit).fetch.all(db).map { ($0.position ?? 0, $0, nil) }
            queued.sort { $0.position < $1.position }
            var changes: [Sync.Pending] = []
            var given: Set<String> = []
            for (_, entry, change) in queued where changes.count < limit {
                if let change { changes.append(change) }
                var line: [Sync.Database.Entry] = []
                var next = entry
                while let entry = next, given.insert(entry.name).inserted {
                    line.append(entry)
                    next = nil
                    if let parent = entry.parent { next = try sendable.where { $0.name.eq(parent) }.fetch.one(db) }
                }
                for entry in line.reversed() {
                    changes.append(Sync.Pending(.save(self.given(try record(entry, db))), revision: Cardinal(UInt(clamping: entry.revision))))
                }
            }
            return Array(changes.prefix(limit))
        }
    }
#endif
