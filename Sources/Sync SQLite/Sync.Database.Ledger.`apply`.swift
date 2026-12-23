#if SQLite
    import ISO_9075
    import ISO_9075_Call_Level_Interface
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database.Ledger {
        func apply(_ batch: Sync.Batch, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            for (zone, loss) in batch.losses { try lose(zone, loss, db) }
            for share in batch.shares { try keep(share, db) }
            var arrived: [Sync.Record] = []
            for case .save(let record) in batch.changes { arrived.append(taken(record)) }
            try adopt(arrived, db)
            try follow(db)
            for change in batch.changes {
                switch change {
                case .delete(let id): try deleted(id, db)
                case .leave(let root): try left(root, db)
                case .save: continue
                }
            }
            if let position = batch.position { try Sync.Database.State.update { $0.position = #bind(position.bytes) }.execute(db) }
            try permit(db)
        }

        private func keep(_ share: Sync.Share, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            let (root, zone) = (share.root, share.root.zone)
            try Sync.Database.Grant.of(root).delete().execute(db)
            try Sync.Database.Grant.insert {
                Sync.Database.Grant(name: root.name.underlying, zone: zone.name, owner: zone.other, isReadonly: share.access == .read, data: share.data)
            }
            .execute(db)
        }

        func permit(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try db.run(
                #"""
                UPDATE "sync_records" SET "isReadonly" = NOT "isReadonly"
                WHERE ("owner" IS NOT NULL OR "isReadonly") AND "isReadonly" <> ("name" IN (
                  WITH RECURSIVE "below"("name") AS (
                    SELECT r."name" FROM "sync_shares" AS s JOIN "sync_records" AS r ON r."name" = s."name" AND r."zone" = s."zone" AND r."owner" IS s."owner"
                    WHERE s."isReadonly" AND s."owner" IS NOT NULL
                    UNION SELECT c."name" FROM "sync_records" AS c JOIN "below" ON c."parent" = "below"."name"
                  )
                  SELECT "name" FROM "below"
                ))
                """#
            )
        }

        private func lose(_ zone: Sync.Zone, _ loss: Sync.Zone.Loss, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try Sync.Database.Removal.where { $0.zone.eq(zone.name) && $0.owner.is(#bind(zone.other)) && !$0.isLeaving }.delete().execute(db)
            let roots = try Sync.Database.Entry.within(zone).where { $0.parent.is(nil) }.order { $0.name }.fetch.all(db)
            switch loss {
            case .deleted:
                for root in roots { try forget(root, db) }
                for absence in try Sync.Database.Absence.within(zone).fetch.all(db) { try admit(Sync.Record.Name(_unchecked: absence.name), db) }

            case .reset:
                for root in roots {
                    for entry in try [root] + descendants(of: root.name, db) {
                        try version(nil, of: entry.id.name, db)
                        try queue(entry, afresh: true, db)
                    }
                }
                for absence in try Sync.Database.Absence.within(zone).fetch.all(db) {
                    var waiting = try waiting(absence, db)
                    waiting.record.version = nil
                    waiting.revision = try next(db)
                    waiting.position = waiting.revision
                    try wait(waiting, db)
                }
            }
        }

        func adopt(_ arrived: [Sync.Record], _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            var kept: [Sync.Record.Name: Sync.Database.Waiting] = [:]
            for waiting in try waiting(db) { kept[waiting.record.name] = waiting }
            let before = kept
            for record in arrived {
                kept[record.name] = kept[record.name].map { merge(record, into: $0) } ?? Sync.Database.Waiting(record: record)
            }
            var count = kept.count + 1
            while kept.count < count {
                count = kept.count
                let line = kept.values.sorted { place(of: $0.record) < place(of: $1.record) }
                for waiting in line {
                    kept[waiting.record.name] = nil
                    if let left = try absorb(waiting, db) { kept[waiting.record.name] = left }
                }
            }
            for name in before.keys where kept[name] == nil { try admit(name, db) }
            for (name, waiting) in kept where before[name] != waiting { try wait(waiting, db) }
            let suspended = try waiting(db).filter { kept[$0.record.name] == nil }
            if !suspended.isEmpty { try adopt([], db) }
        }

        func merge(_ served: Sync.Record, into waiting: Sync.Database.Waiting) -> Sync.Database.Waiting {
            let merged = served.merged(with: waiting.record)
            guard waiting.isUnsent, !merged.agrees(with: served) else { return Sync.Database.Waiting(record: served) }
            return Sync.Database.Waiting(record: merged, position: waiting.position, revision: waiting.revision)
        }

        private func place(of record: Sync.Record) -> (Int, String) { (rank[record.kind.underlying] ?? .max, record.name.underlying) }

        func stands(_ record: Sync.Record, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Bool {
            guard tables[record.kind.underlying] != nil else { return false }
            guard let parent = record.place.parent else { return true }
            return try entry(parent, db).map { $0.kind == rules.parents[record.kind]?.underlying } ?? false
        }

        func absorb(_ waiting: Sync.Database.Waiting, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Sync.Database.Waiting? {
            let served = waiting.record
            let isRemoved = try removal(served.id).fetch.exists(db)
            guard let entry = try entry(served.name, db) else {
                guard !isRemoved else { return nil }
                guard try stands(served, db), try insert(served, db) else { return waiting }
                guard waiting.isUnsent, let entered = try self.entry(served.name, db) else { return nil }
                try queue(entered, db)
                return nil
            }
            guard !isRemoved || entry.id != served.id else { return nil }
            let own = try record(entry, db)
            var merged = served.merged(with: own)
            let isWaiting = try !stands(merged, db)
            if isWaiting {
                let version = served.id == own.id ? served.version : own.version
                merged = Sync.Record(name: served.name, kind: served.kind, place: own.place, fields: merged.fields, version: version)
            }
            let isComplete = try refers(merged, db)
            guard isWaiting || isComplete else {
                let isUnsent = waiting.isUnsent || entry.position != nil && !merged.agrees(with: served)
                let revision = isUnsent ? try next(db) : 0
                for child in try children(of: entry.name, db) { try suspend(child, db) }
                try erase(entry, db)
                return Sync.Database.Waiting(record: merged, position: isUnsent ? revision : nil, revision: revision)
            }
            guard try update(own, to: merged, db) else { return waiting }
            if merged.agrees(with: served), !waiting.isUnsent {
                try dequeue(served.name, db)
            } else if entry.position == nil, !isWaiting || merged.fields != served.fields {
                try queue(entry, db)
            }
            if !isWaiting, merged.id != served.id, !isRemoved { try remove(served.id, db) }
            return isWaiting ? waiting : nil
        }

        private func follow(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            var isMoving = true
            while isMoving {
                isMoving = false
                let apart = try db.texts(
                    #"""
                    SELECT c."name" FROM "sync_records" AS c JOIN "sync_records" AS p ON p."name" = c."parent"
                    WHERE c."zone" <> p."zone" OR c."owner" IS NOT p."owner" ORDER BY c."name"
                    """#
                )
                for name in apart { isMoving = try follow(Sync.Record.Name(_unchecked: name), db) || isMoving }
            }
        }

        private func follow(_ name: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> Bool {
            guard let entry = try entry(name, db), let parent = entry.place.parent, let above = try self.entry(parent, db), entry.place.zone != above.place.zone
            else { return false }
            let left = Sync.Record.ID(name: parent, zone: entry.place.zone)
            let vacancy = Sync.Database.Vacancy.of(left)
            let isVacated = try vacancy.fetch.exists(db)
            let isRemoved = try removal(left).fetch.exists(db)
            guard entry.chosen < above.chosen || isVacated || isRemoved else { return false }
            let place = Sync.Record.Place(zone: above.place.zone, parent: parent, chosen: above.place.chosen)
            let isMoved = try relocate(entry, to: place.after(entry.place.chosen), db)
            guard isVacated else { return isMoved }
            try vacancy.delete().execute(db)
            try remove(left, db)
            return isMoved
        }

        private func deleted(_ id: Sync.Record.ID, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try removal(id).delete().execute(db)
            try Sync.Database.Vacancy.of(id).delete().execute(db)
            if try Sync.Database.Absence.within(id.zone).where({ $0.name.eq(id.name.underlying) }).fetch.exists(db) { try admit(id.name, db) }
            guard let entry = try entry(id.name, db), entry.id == id, entry.version != nil else { return }
            try cascade(entry, at: record(entry, db).edited, isQueued: false, db)
        }

        private func left(_ root: Sync.Record.ID, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try Sync.Database.Grant.of(root).delete().execute(db)
            guard root.zone.owner != .current, let entry = try entry(root.name, db), entry.id == root, entry.parent == nil else { return }
            try forget(entry, db)
        }
    }
#endif
