#if SQLite
    import Graph
    import ISO_9075_2
    import ISO_9075_3
    import Index
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database {
        struct Ledger: Sendable {
            let rules: Sync.Rules
            let tables: [String: Table]
            let names: [String]
            let rank: [String: Int]
            let dependents: [String: [Reference]]

            init(tables found: [Table], home: Sync.Zone, reading db: borrowing SQLite.Connection) throws(Error) {
                var tables: [String: Table] = [:]
                for table in found where tables[table.name] == nil {
                    var table = table
                    guard !table.name.contains(":") else { throw .name(table: table.name) }
                    do throws(ISO.`9075`.`3`.Error) {
                        table.references = try Self.references(of: table.name, db)
                        guard try !db.holds("SELECT 1 FROM pragma_index_list(\(.text(table.name))) WHERE \"unique\" AND \"origin\" <> 'pk'") else {
                            throw .execution("")
                        }
                    } catch .execution("") {
                        throw .uniqueness(table: table.name)
                    } catch {
                        throw .database(error)
                    }
                    tables[table.name] = table
                }
                for table in tables.values.sorted(by: { $0.name < $1.name }) {
                    for reference in table.references {
                        guard tables[reference.target] != nil else { throw .reference(table: table.name, column: reference.column, to: reference.target) }
                        guard table.references.count > 1 || ![.restrict, .noAction].contains(reference.action) else {
                            throw .action(table: table.name, column: reference.column)
                        }
                    }
                }
                names = try Self.order(tables)
                rank = Dictionary(uniqueKeysWithValues: zip(names, names.indices))
                dependents = Dictionary(grouping: names.compactMap { tables[$0] }.flatMap(\.references), by: \.target)
                self.tables = tables
                var (parents, links): ([Sync.Record.Kind: Sync.Record.Kind], [Sync.Record.Kind: Sync.Field.Key]) = ([:], [:])
                var (privates, detached): (Set<Sync.Record.Kind>, Set<Sync.Record.Kind>) = ([], [])
                for table in tables.values {
                    let kind = Sync.Record.Kind(_unchecked: table.name)
                    if table.isPrivate { privates.insert(kind) }
                    guard table.references.count == 1, let parent = table.references.first else { continue }
                    parents[kind] = Sync.Record.Kind(_unchecked: parent.target)
                    if !table.isPrivate { links[kind] = Sync.Field.Key(_unchecked: parent.column) }
                    if parent.isDetaching { detached.insert(kind) }
                }
                do throws(Sync.Rules.Cycle) {
                    rules = try Sync.Rules(home: home, parents: parents, links: links, privates: privates, detached: detached)
                } catch {
                    throw .cycle
                }
            }
        }
    }

    extension Sync.Database.Ledger {
        private static func references(of table: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> [Sync.Database.Reference] {
            try db.fetchAll(
                """
                SELECT f."from", f."table", f."on_delete", c."dflt_value", c."type"
                FROM pragma_foreign_key_list(\(.text(table))) AS f JOIN pragma_table_info(\(.text(table))) AS c ON c."name" = f."from"
                ORDER BY f."id", f."seq"
                """
            ) { row throws(ISO.`9075`.`3`.Error) in
                guard case .text(let column) = try row.value(at: 0), case .text(let target) = try row.value(at: 1), case .text(let found) = try row.value(at: 2),
                    let action = SQLite.Pragma.Foreign.Key.Action(rawValue: found)
                else { throw .decoding("a foreign key") }
                let fallback: String? = if case .text(let text) = try row.value(at: 3) { text } else { nil }
                let isInteger = if case .text(let type) = try row.value(at: 4) { type.uppercased().contains("INT") } else { false }
                return Sync.Database.Reference(table: table, column: column, target: target, action: action, fallback: fallback, isInteger: isInteger)
            }
        }

        private static func order(_ tables: [String: Sync.Database.Table]) throws(Sync.Database.Error) -> [String] {
            let names = tables.keys.sorted()
            var graph = Graph.Sequential<String, Graph.Adjacency.List<String>>.Builder()
            var nodes: [String: Graph.Node<String>] = [:]
            for name in names { nodes[name] = graph.placeholder() }
            var referencing: [Graph.Node<String>] = []
            var found: [Graph.Node<String>: String] = [:]
            for name in names {
                guard let node = nodes[name] else { continue }
                found[node] = name
                let referenced = (tables[name]?.references ?? []).map(\.target).sorted().compactMap { nodes[$0] }
                guard !referenced.isEmpty else { continue }
                referencing.append(node)
                do throws(Graph.Sequential<String, Graph.Adjacency.List<String>>.Builder.Error) {
                    try graph.fill(node, with: .init(adjacent: referenced.reversed()))
                } catch {
                    throw .cycle
                }
            }
            let built: Graph.Sequential<String, Graph.Adjacency.List<String>>
            do throws(Graph.Sequential<String, Graph.Adjacency.List<String>>.Builder.Error) {
                built = try graph.build()
            } catch {
                throw .cycle
            }
            let sorted = built.traverse.topological(from: referencing, using: .list)
            guard !sorted.hasCycles else { throw .cycle }
            var ordered: [String] = []
            for (node, _) in sorted.reversed() {
                if let name = found[node] { ordered.append(name) }
            }
            return ordered + names.filter { !ordered.contains($0) }
        }
    }

    extension Sync.Database.Ledger {
        func start(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            try reconcile(db)
            try restore(db)
            try fill(db)
            try enroll(db)
            try reconcile(db)
            try adopt([], db)
            try permit(db)
        }

        private func restore(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

        private func fill(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

        private func enroll(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            for name in names {
                guard let table = tables[name] else { continue }
                let own: ISO.`9075`.`2`.Fragment = "t.\(quote: table.key) || ':' || \(text: name)"
                try db.run(
                    #"""
                    INSERT OR IGNORE INTO "sync_journal" ("name", "kind", "key", "moment")
                    SELECT \#(own), \#(text: name), t.\#(quote: table.key), "sync_now"() FROM main.\#(quote: name) AS t
                    WHERE NOT EXISTS (SELECT 1 FROM "sync_records" WHERE "name" = \#(own)) ORDER BY t.\#(quote: table.key)
                    """#
                )
                let columns: ISO.`9075`.`2`.Fragment = table.columns.map { "(\(text: $0))" }.joined(separator: ", ")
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
        func reconcile(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

        private func lose(_ touch: Sync.Database.Touch, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            let name = Sync.Record.Name(_unchecked: touch.name)
            guard let entry = try entry(name, db) else { return try drop(name, db) }
            guard entry.parent == nil, entry.owner != nil else {
                return try cascade(entry, at: Time.Instant(stamp: touch.moment), isQueued: true, db)
            }
            try forget(entry, db)
            try remove(entry.id, isLeaving: true, db)
        }

        private func settle(_ touch: Sync.Database.Touch, _ table: Sync.Database.Table, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

    extension Sync.Database.Ledger {
        func apply(_ batch: Sync.Batch, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

        func keep(_ share: Sync.Share, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            let (root, zone) = (share.root, share.root.zone)
            try Sync.Database.Grant.of(root).delete().execute(db)
            try Sync.Database.Grant.insert {
                Sync.Database.Grant(name: root.name.underlying, zone: zone.name, owner: zone.other, isReadonly: share.access == .read, data: share.data)
            }
            .execute(db)
        }

        func permit(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

        private func lose(_ zone: Sync.Zone, _ loss: Sync.Zone.Loss, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

        func adopt(_ arrived: [Sync.Record], _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

        func stands(_ record: Sync.Record, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
            guard tables[record.kind.underlying] != nil else { return false }
            guard let parent = record.place.parent else { return true }
            return try entry(parent, db).map { $0.kind == rules.parents[record.kind]?.underlying } ?? false
        }

        func absorb(_ waiting: Sync.Database.Waiting, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Sync.Database.Waiting? {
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

        private func follow(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

        private func follow(_ name: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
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

        func deleted(_ id: Sync.Record.ID, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            try removal(id).delete().execute(db)
            try Sync.Database.Vacancy.of(id).delete().execute(db)
            if try Sync.Database.Absence.within(id.zone).where({ $0.name.eq(id.name.underlying) }).fetch.exists(db) { try admit(id.name, db) }
            guard let entry = try entry(id.name, db), entry.id == id, entry.version != nil else { return }
            try cascade(entry, at: record(entry, db).edited, isQueued: false, db)
        }

        func left(_ root: Sync.Record.ID, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            try Sync.Database.Grant.of(root).delete().execute(db)
            guard root.zone.owner != .current, let entry = try entry(root.name, db), entry.id == root, entry.parent == nil else { return }
            try forget(entry, db)
        }
    }

    extension Sync.Database.Ledger {
        func settle(_ outcomes: [Sync.Outcome], _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

        private func settle(deleted id: Sync.Record.ID, _ revision: Int64, _ answer: Sync.Outcome.Answer, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

        private func settle(saved record: Sync.Record, _ revision: Int64, _ answer: Sync.Outcome.Answer, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

        private func settle(waiting id: Sync.Record.ID, _ revision: Int64, _ answer: Sync.Outcome.Answer, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            let found = Sync.Database.Absence.within(id.zone).where { $0.name.eq(id.name.underlying) && $0.position.isNot(nil) }
            guard var waiting = try found.fetch.one(db).map({ absence throws(ISO.`9075`.`3`.Error) in try waiting(absence, db) }) else { return }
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

        private func replace(_ entry: Sync.Database.Entry, with served: Sync.Record, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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
        func account(_ account: Sync.Account, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

        private func unsend(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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

    extension Sync.Database.Ledger {
        func entry(_ name: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Sync.Database.Entry? {
            try Sync.Database.Entry.named(name).fetch.one(db)
        }

        func children(of name: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> [Sync.Database.Entry] {
            try Sync.Database.Entry.where { $0.parent.eq(name) }.order { $0.name }.fetch.all(db)
        }

        func descendants(of name: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> [Sync.Database.Entry] {
            var found = try children(of: name, db)
            var index = 0
            while index < found.count {
                found += try children(of: found[index].name, db)
                index += 1
            }
            return found
        }

        func record(_ entry: Sync.Database.Entry, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Sync.Record {
            let row = try tables[entry.kind]?.read(db, entry.key) ?? [:]
            let hidden = tables[entry.kind]?.parent?.column
            return entry.record(try fields(of: entry.id.name, over: row, db).filter { $0.key.underlying != hidden })
        }

        func fields(
            of name: Sync.Record.Name,
            isWaiting: Bool = false,
            over row: [String: Sync.Value?] = [:],
            _ db: borrowing SQLite.Connection
        ) throws(ISO.`9075`.`3`.Error) -> [Sync.Field.Key: Sync.Field] {
            var fields: [Sync.Field.Key: Sync.Field] = [:]
            for stamp in try Sync.Database.Stamp.of(name, isWaiting: isWaiting).fetch.all(db) {
                fields[Sync.Field.Key(_unchecked: stamp.key)] = stamp.field(of: row)
            }
            return fields
        }
    }

    extension Sync.Database.Ledger {
        func key(of name: Sync.Record.Name, _ kind: String) -> String { String(name.underlying.dropLast(kind.count + 1)) }

        func given(_ record: Sync.Record) -> Sync.Record {
            guard let parent = tables[record.kind.underlying]?.parent else { return record }
            var fields = record.fields
            let above = record.place.parent.map { parent.value(key(of: $0, parent.target)) }
            fields[Sync.Field.Key(_unchecked: parent.column)] = Sync.Field(above, edited: record.place.chosen)
            return Sync.Record(name: record.name, kind: record.kind, place: record.place, fields: fields, version: record.version)
        }

        func taken(_ record: Sync.Record) -> Sync.Record {
            guard let parent = tables[record.kind.underlying]?.parent else { return record }
            var fields = record.fields
            fields[Sync.Field.Key(_unchecked: parent.column)] = nil
            return Sync.Record(name: record.name, kind: record.kind, place: record.place, fields: fields, version: record.version)
        }

        func above(_ table: Sync.Database.Table, _ key: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Sync.Record? {
            guard let parent = table.parent, let target = tables[parent.target] else { return nil }
            let keys = try db.texts(
                """
                SELECT p.\(quote: target.key) FROM main.\(quote: table.name) AS c JOIN main.\(quote: target.name) AS p ON p.\(quote: target.key) = c.\(quote: parent.column)
                WHERE c.\(quote: table.key) = \(.text(key))
                """
            )
            guard let key = keys.first else { return nil }
            return try entry(target.name(of: key), db)?.record()
        }

        func exists(_ kind: String, _ key: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
            guard let table = tables[kind] else { return false }
            return try db.holds("SELECT 1 FROM main.\(quote: kind) WHERE \(quote: table.key) = \(.text(key))")
        }
    }

    extension Sync.Database.Ledger {
        func insert(_ record: Sync.Record, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
            guard let table = tables[record.kind.underlying] else { return false }
            let key = key(of: record.name, table.name)
            var columns: [(name: String, value: ISO.`9075`.`2`.Value)] = [(table.key, .text(key))]
            if let parent = table.parent, let above = record.place.parent { columns.append((parent.column, .text(self.key(of: above, parent.target)))) }
            for column in table.columns where column != table.key && column != table.parent?.column {
                guard let field = record.fields[Sync.Field.Key(_unchecked: column)] else { continue }
                if case .asset(let asset)? = field.value, asset.bytes == nil { continue }
                columns.append((column, field.value.stored))
            }
            guard try refers(columns, in: table, db) else { return false }
            let names: ISO.`9075`.`2`.Fragment = columns.map { "\(quote: $0.name)" }.joined(separator: ", ")
            let values: ISO.`9075`.`2`.Fragment = columns.map { "\($0.value)" }.joined(separator: ", ")
            guard try db.attempt("INSERT INTO main.\(quote: table.name) (\(names)) VALUES (\(values))") else { return false }
            try enter(record, key: key, db)
            return true
        }

        func enter(_ record: Sync.Record, key: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            try Sync.Database.Entry.insert { Sync.Database.Entry(record, key: key) }.execute(db)
            for (key, field) in record.fields { try keep(field, key, of: record, db) }
        }

        private func keep(_ field: Sync.Field, _ key: Sync.Field.Key, of record: Sync.Record, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            let isKept = !(tables[record.kind.underlying]?.columns.contains(key.underlying) ?? false)
            try Sync.Database.Stamp.of(record.name).where { $0.key.eq(key.underlying) }.delete().execute(db)
            try Sync.Database.Stamp.insert { Sync.Database.Stamp(field, key, of: record.name, isKept: isKept) }.execute(db)
        }

        func update(_ last: Sync.Record, to record: Sync.Record, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
            guard let table = tables[record.kind.underlying] else { return false }
            var columns: [(name: String, value: ISO.`9075`.`2`.Value)] = []
            if let parent = table.parent, record.place.parent != last.place.parent {
                columns.append((parent.column, record.place.parent.map { .text(key(of: $0, parent.target)) } ?? .null))
            }
            for column in table.columns where column != table.key {
                let key = Sync.Field.Key(_unchecked: column)
                guard let field = record.fields[key], last.fields[key].map({ $0.value.stored != field.value.stored }) ?? true else { continue }
                if case .asset(let asset)? = field.value, asset.bytes == nil { continue }
                columns.append((column, field.value.stored))
            }
            if !columns.isEmpty {
                guard try refers(columns, in: table, db) else { return false }
                let changes: ISO.`9075`.`2`.Fragment = columns.map { "\(quote: $0.name) = \($0.value)" }.joined(separator: ", ")
                let key = key(of: record.name, table.name)
                guard try db.attempt("UPDATE main.\(quote: table.name) SET \(changes) WHERE \(quote: table.key) = \(.text(key))") else { return false }
            }
            for (key, field) in record.fields where last.fields[key] != field || last.fields[key]?.value.stored != field.value.stored {
                try keep(field, key, of: record, db)
            }
            try place(record.name, at: record.place, db)
            try version(record.version, of: record.name, db)
            return true
        }

        func refers(_ record: Sync.Record, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
            guard let table = tables[record.kind.underlying] else { return true }
            let columns = table.references.compactMap { reference in
                record.fields[Sync.Field.Key(_unchecked: reference.column)].map { (name: reference.column, value: $0.value.stored) }
            }
            return try refers(columns, in: table, db)
        }

        private func refers(
            _ columns: [(name: String, value: ISO.`9075`.`2`.Value)],
            in table: Sync.Database.Table,
            _ db: borrowing SQLite.Connection
        ) throws(ISO.`9075`.`3`.Error) -> Bool {
            for reference in table.references {
                guard let target = tables[reference.target] else { continue }
                for column in columns where column.name == reference.column && column.value != .null {
                    guard try db.holds("SELECT 1 FROM main.\(quote: target.name) WHERE \(quote: target.key) = \(column.value)") else { return false }
                }
            }
            return true
        }
    }

    extension Sync.Database.Ledger {
        func drop(_ name: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            try Sync.Database.Entry.named(name).delete().execute(db)
            try Sync.Database.Stamp.of(name).delete().execute(db)
        }

        func erase(_ entry: Sync.Database.Entry, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            try drop(entry.id.name, db)
            try Sync.Database.Grant.of(entry.id).delete().execute(db)
            guard let table = tables[entry.kind] else { return }
            for reference in dependents[entry.kind] ?? [] where !reference.isDetaching {
                guard let dependent = tables[reference.table] else { continue }
                let keys = try db.texts("SELECT \(quote: dependent.key) FROM main.\(quote: dependent.name) WHERE \(quote: reference.column) = \(.text(entry.key))")
                for key in keys {
                    if let entry = try self.entry(dependent.name(of: key), db) { try suspend(entry, db) }
                }
            }
            try db.run("DELETE FROM main.\(quote: table.name) WHERE \(quote: table.key) = \(.text(entry.key))")
        }

        func suspend(_ entry: Sync.Database.Entry, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            for child in try children(of: entry.name, db) { try suspend(child, db) }
            try wait(Sync.Database.Waiting(record: try record(entry, db), position: entry.position, revision: entry.revision), db)
            try erase(entry, db)
        }
    }

    extension Sync.Database.Ledger {
        func wait(_ waiting: Sync.Database.Waiting, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            try admit(waiting.record.name, db)
            try Sync.Database.Absence.insert { Sync.Database.Absence(waiting) }.execute(db)
            for (key, field) in waiting.record.fields {
                try Sync.Database.Stamp.insert { Sync.Database.Stamp(field, key, of: waiting.record.name, isKept: true, isWaiting: true) }.execute(db)
            }
        }

        func admit(_ name: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            try Sync.Database.Absence.where { $0.name.eq(name.underlying) }.delete().execute(db)
            try Sync.Database.Stamp.of(name, isWaiting: true).delete().execute(db)
        }

        func waiting(_ absence: Sync.Database.Absence, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Sync.Database.Waiting {
            var waiting = absence.waiting(try fields(of: Sync.Record.Name(_unchecked: absence.name), isWaiting: true, db))
            waiting.record = taken(waiting.record)
            return waiting
        }

        func waiting(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> [Sync.Database.Waiting] {
            let names = names
            return try Sync.Database.Absence.where { $0.kind.in(names) }.fetch.all(db).map { absence throws(ISO.`9075`.`3`.Error) in try waiting(absence, db) }
        }
    }

    extension Sync.Database.Ledger {
        func forget(_ entry: Sync.Database.Entry, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            for child in try descendants(of: entry.name, db).reversed() { try erase(child, db) }
            try erase(entry, db)
        }

        func cascade(_ entry: Sync.Database.Entry, at moment: Time.Instant, isQueued: Bool, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            for child in try children(of: entry.name, db) {
                if try detach(child, at: moment, db) { continue }
                try cascade(child, at: moment, isQueued: isQueued || child.version != nil, db)
            }
            try erase(entry, db)
            if isQueued { try remove(entry.id, db) }
        }

        func detach(_ entry: Sync.Database.Entry, at moment: Time.Instant, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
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

        func relocate(_ entry: Sync.Database.Entry, to place: Sync.Record.Place, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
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

    extension Sync.Database.Ledger {
        func next(_ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Int64 {
            try Sync.Database.State.update { $0.revision = #sql("\"revision\" + 1") }.returning(\.revision).fetch.one(db) ?? 0
        }

        func queue(_ entry: Sync.Database.Entry, afresh: Bool = false, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            let revision = try next(db)
            try Sync.Database.Entry.named(entry.id.name).update {
                $0.position = #bind(afresh ? revision : entry.position ?? revision)
                $0.revision = revision
                $0.isRejected = false
            }
            .execute(db)
        }

        func dequeue(_ name: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            try Sync.Database.Entry.named(name).update {
                $0.position = #bind(nil)
                $0.isRejected = false
            }
            .execute(db)
        }

        func remove(_ id: Sync.Record.ID, isLeaving: Bool = false, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            try Sync.Database.Removal.of(id).where { $0.isLeaving.eq(isLeaving) }.delete().execute(db)
            let position = try next(db)
            try Sync.Database.Removal.insert {
                Sync.Database.Removal(position: position, name: id.name.underlying, zone: id.zone.name, owner: id.zone.other, isLeaving: isLeaving)
            }
            .execute(db)
        }

        func removal(_ id: Sync.Record.ID) -> SQL.Where<Sync.Database.Removal> { Sync.Database.Removal.of(id).where { !$0.isLeaving } }

        func version(_ version: Sync.Record.Version?, of name: Sync.Record.Name, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
            try Sync.Database.Entry.named(name).update { $0.version = #bind(version?.bytes) }.execute(db)
        }

        func place(_ name: Sync.Record.Name, at place: Sync.Record.Place, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) {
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
        func changes(limit: Cardinal, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> [Sync.Pending] {
            let limit = Int(clamping: limit)
            guard limit > 0 else { return [] }
            let names = names
            let sendable = Sync.Database.Entry.where { $0.position.isNot(nil) && !$0.isRejected && $0.kind.in(names) }
            var queued = try Sync.Database.Removal.order { $0.position }.limit(limit).fetch.all(db).map { removal in
                (position: removal.position, entry: Sync.Database.Entry?.none, change: Optional(removal.pending))
            }
            let absent = Sync.Database.Absence.where { $0.position.isNot(nil) && $0.kind.in(names) }
            queued += try absent.order { $0.position }.limit(limit).fetch.all(db).map { absence throws(ISO.`9075`.`3`.Error) in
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
