#if SQLite
    import ISO_9075
    import ISO_9075_Call_Level_Interface
    import SQL
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database.Ledger {
        func forget(_ entry: Sync.Database.Entry, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            for child in try descendants(of: entry.name, db).reversed() { try erase(child, db) }
            try erase(entry, db)
        }

        func cascade(_ entry: Sync.Database.Entry, at moment: Time.Instant, isQueued: Bool, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            for child in try children(of: entry.name, db) {
                if try detach(child, at: moment, db) { continue }
                try cascade(child, at: moment, isQueued: isQueued || child.version != nil, db)
            }
            try erase(entry, db)
            if isQueued { try remove(entry.id, db) }
        }

        func detach(_ entry: Sync.Database.Entry, at moment: Time.Instant, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Bool {
            let kind = entry.record().kind
            guard entry.owner == nil, rules.detached.contains(kind), let table = tables[entry.kind], let parent = table.parent else { return false }
            let value = parent.action == .setDefault ? parent.fallback ?? "NULL" : "NULL"
            guard
                try db.attempt(
                    "UPDATE main.\(quote: table.name) SET \(quote: parent.column) = (\(raw: value)) WHERE \(quote: table.key) = \(.text(entry.key))"
                )
            else { return false }
            let above = try above(table, entry.key, db)
            guard above?.name.underlying != entry.parent else { return false }
            return try relocate(entry, to: rules.place(kind, under: above, chosen: moment).after(entry.place.chosen), db)
        }

        func relocate(_ entry: Sync.Database.Entry, to place: Sync.Record.Place, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Bool {
            let (old, name) = (entry.place, entry.id.name)
            guard old.chosen <= place.chosen, (old.zone, old.parent) != (place.zone, place.parent) else { return false }
            try self.place(name, at: place, db)
            guard old.zone != place.zone else {
                try queue(entry, afresh: true, db)
                return true
            }
            try version(nil, of: name, db)
            try Sync.Database.Grant.of(entry.id).delete().execute(db)
            let below = try descendants(of: entry.name, db).filter { $0.place.zone != place.zone }
            for child in below.reversed() { try remove(child.id, db) }
            try remove(entry.id, db)
            try queue(entry, afresh: true, db)
            for child in below {
                let moved = Sync.Record.Place(zone: place.zone, parent: child.place.parent, chosen: place.chosen).after(child.place.chosen)
                try self.place(child.id.name, at: moved, db)
                try version(nil, of: child.id.name, db)
                try queue(child, afresh: true, db)
            }
            return true
        }
    }
#endif
