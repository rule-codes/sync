#if SQLite
    import ISO_9075
    import ISO_9075_Call_Level_Interface
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database.Ledger {
        func settle(_ outcomes: [Sync.Outcome], _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            for outcome in outcomes where outcome.answer != .refused(.batch) {
                let revision = Int64(Int(clamping: outcome.pending.revision))
                switch outcome.pending.change {
                case .delete(let id): try settle(deleted: id, revision, outcome.answer, db)
                case .leave(let id): try Sync.Database.Removal.of(id).where { $0.isLeaving }.delete().execute(db)
                case .save(let record): try settle(saved: record, revision, outcome.answer, db)
                }
            }
            try permit(db)
        }

        private func settle(deleted id: Sync.Record.ID, _ revision: Int64, _ answer: Sync.Outcome.Answer, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try removal(id).where { $0.position.eq(revision) }.delete().execute(db)
            guard try entry(id.name, db) == nil else {
                guard case .refused(.reference) = answer, try !Sync.Database.Vacancy.of(id).fetch.exists(db) else { return }
                try Sync.Database.Vacancy.insert { Sync.Database.Vacancy(name: id.name.underlying, zone: id.zone.name, owner: id.zone.other) }.execute(db)
                return
            }
            switch answer {
            case .refused(.reference(let served?)), .refused(.permission(let served?)): try apply(Sync.Batch(changes: [.save(served)]), db)
            default: return
            }
        }

        private func settle(saved record: Sync.Record, _ revision: Int64, _ answer: Sync.Outcome.Answer, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            guard let entry = try entry(record.name, db) else { return try settle(waiting: record.id, revision, answer, db) }
            guard entry.id == record.id else { return }
            let isLatest = entry.position != nil && entry.revision == revision
            switch answer {
            case .accepted(let version):
                try self.version(version, of: record.name, db)
                if isLatest { try dequeue(record.name, db) }

            case .refused(.batch): return

            case .refused(.changed(let served)):
                if let left = try absorb(Sync.Database.Waiting(record: taken(served)), db) { try wait(left, db) }

            case .refused(.permission(let served?)): try replace(entry, with: taken(served), db)
            case .refused(.permission(nil)): try forget(entry, db)
            case .refused(.record), .refused(.zone): try version(nil, of: record.name, db)

            case .refused(.reference):
                guard entry.place.parent == record.place.parent, try !detach(entry, at: record.edited, db) else { return }
                try cascade(entry, at: record.edited, isQueued: record.version != nil, db)

            case .refused(.rejected):
                try version(nil, of: record.name, db)
                if isLatest { try Sync.Database.Entry.named(record.name).update { $0.isRejected = true }.execute(db) }
            }
        }

        private func settle(waiting id: Sync.Record.ID, _ revision: Int64, _ answer: Sync.Outcome.Answer, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            let found = Sync.Database.Absence.within(id.zone).where { $0.name.eq(id.name.underlying) && $0.position.isNot(nil) }
            guard var waiting = try found.fetch.one(db).map({ absence throws(ISO.`9075`.Error) in try waiting(absence, db) }) else { return }
            let isLatest = waiting.revision == revision
            switch answer {
            case .accepted(let version):
                waiting.record.version = version
                if isLatest { waiting.position = nil }

            case .refused(.batch): return
            case .refused(.changed(let served)): waiting = merge(taken(served), into: waiting)
            case .refused(.record), .refused(.zone): waiting.record.version = nil
            case .refused(.permission), .refused(.reference): return try admit(id.name, db)

            case .refused(.rejected):
                waiting.record.version = nil
                if isLatest { waiting.position = nil }
            }
            try wait(waiting, db)
        }

        private func replace(_ entry: Sync.Database.Entry, with served: Sync.Record, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            let own = try record(entry, db)
            let blank = own.fields.mapValues { Sync.Field(nil, edited: $0.edited) }
            let fields = served.fields.merging(blank) { served, _ in served }
            let whole = Sync.Record(name: served.name, kind: served.kind, place: served.place, fields: fields, version: served.version)
            if try stands(whole, db), try update(own, to: whole, db) { return try dequeue(served.name, db) }
            try forget(entry, db)
            try wait(Sync.Database.Waiting(record: served), db)
        }
    }

    extension Sync.Database.Ledger {
        func account(_ account: Sync.Account, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            switch account {
            case .signedIn:
                let unknown = Sync.Database.Entry.where { $0.version.is(nil) && ($0.position.is(nil) || $0.isRejected) }
                for entry in try unknown.order(by: \.name).fetch.all(db) { try queue(entry, afresh: true, db) }

            case .left(let rows):
                try Sync.Database.Absence.delete().execute(db)
                try Sync.Database.Stamp.where { $0.isWaiting }.delete().execute(db)
                try Sync.Database.Removal.delete().execute(db)
                try Sync.Database.Vacancy.delete().execute(db)
                try Sync.Database.Grant.delete().execute(db)
                try Sync.Database.State.update { $0.position = #bind(nil) }.execute(db)
                switch rows {
                case .kept: try unsend(db)

                case .removed:
                    try Sync.Database.Entry.delete().execute(db)
                    try Sync.Database.Stamp.delete().execute(db)
                    for name in names.reversed() { try db.run("DELETE FROM main.\(quote: name)") }
                }
            }
        }

        private func unsend(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) {
            try Sync.Database.Entry.update {
                $0.zone = rules.home.name
                $0.owner = #bind(rules.home.other)
                $0.version = #bind(nil)
                $0.isReadonly = false
                $0.position = #bind(nil)
                $0.isRejected = false
            }
            .execute(db)
        }
    }
#endif
