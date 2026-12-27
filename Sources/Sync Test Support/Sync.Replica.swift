public import Sync

extension Sync {
    public struct Replica: Hashable, Sendable {
        public let rules: Rules
        public internal(set) var position: Position?
        public internal(set) var shares: [Record.ID: Share] = [:]
        var rows: [Record.Name: Row] = [:]
        var orphans: [Record.Name: Record] = [:]
        var removals: [Record.ID: Queued] = [:]
        var departures: [Record.ID: Queued] = [:]
        var vacated: Set<Record.ID> = []
        var revision: Cardinal = 0

        public init(rules: Rules) {
            self.rules = rules
        }
    }
}

extension Sync.Replica {
    public var records: [Sync.Record.Name: Sync.Record] { rows.mapValues(\.record) }

    public var changes: [Sync.Pending] {
        var queued = removals.map { (Sync.Change.delete($0.key), $0.value) }
        queued += departures.map { (Sync.Change.leave($0.key), $0.value) }
        for row in rows.values where !row.rejected {
            if let entry = row.queued { queued.append((.save(row.record), entry)) }
        }
        return queued.sorted { $0.1.order < $1.1.order }.map { Sync.Pending($0.0, revision: $0.1.revision) }
    }

    func children(of name: Sync.Record.Name) -> [Sync.Record.Name] {
        rows.values.filter { $0.record.place.parent == name }.map(\.record.name).sorted { $0.underlying < $1.underlying }
    }

    func descendants(of name: Sync.Record.Name) -> [Sync.Record.Name] {
        var found = children(of: name)
        var index = 0
        while index < found.count {
            found += children(of: found[index])
            index += 1
        }
        return found
    }

    func root(of record: Sync.Record) -> Sync.Record {
        var root = record
        while let parent = root.place.parent, let row = rows[parent] { root = row.record }
        return root
    }

    func permits(_ record: Sync.Record) -> Bool {
        guard record.place.zone.owner != .current, let share = shares[root(of: record).id] else { return true }
        return share.permits == .write
    }

    func detaches(_ record: Sync.Record) -> Bool { record.place.zone.owner == .current && rules.detached.contains(record.kind) }

    mutating func next() -> Cardinal {
        revision = revision.add.saturating(1)
        return revision
    }

    mutating func queue(_ name: Sync.Record.Name, afresh: Bool = false) {
        let revision = next()
        let order = afresh ? revision : rows[name]?.queued?.order ?? revision
        rows[name]?.queued = Queued(order: order, revision: revision)
        rows[name]?.rejected = false
    }

    mutating func remove(_ id: Sync.Record.ID) {
        let revision = next()
        removals[id] = Queued(order: revision, revision: revision)
    }
}

extension Sync.Replica {
    public mutating func apply(_ batch: Sync.Batch) {
        for (zone, loss) in batch.losses { lose(zone, loss) }
        for share in batch.shares { shares[share.root] = share }
        for case .save(let record) in batch.changes { orphans[record.name] = record }
        adopt()
        follow()
        for change in batch.changes {
            switch change {
            case .delete(let id): deleted(id)
            case .leave(let root): left(root)
            case .save: continue
            }
        }
        if let position = batch.position { self.position = position }
    }

    private mutating func lose(_ zone: Sync.Zone, _ loss: Sync.Zone.Loss) {
        removals = removals.filter { $0.key.zone != zone }
        let roots = rows.values.filter { $0.record.place.zone == zone && $0.record.place.parent == nil }.map(\.record.name)
        switch loss {
        case .deleted:
            orphans = orphans.filter { $0.value.place.zone != zone }
            for root in roots { forget(root) }

        case .reset:
            for root in roots {
                for name in [root] + descendants(of: root) {
                    rows[name]?.record.version = nil
                    queue(name, afresh: true)
                }
            }
        }
    }

    private mutating func adopt() {
        var waiting = orphans.count + 1
        while orphans.count < waiting {
            waiting = orphans.count
            for record in orphans.values where rows[record.name] != nil || stands(record) {
                orphans[record.name] = nil
                absorb(record)
            }
        }
    }

    func stands(_ record: Sync.Record) -> Bool {
        guard let parent = record.place.parent else { return true }
        return rows[parent].map { $0.record.kind == rules.parents[record.kind] } ?? false
    }

    mutating func absorb(_ served: Sync.Record) {
        guard let row = rows[served.name] else {
            if removals[served.id] == nil { rows[served.name] = Row(record: served) }
            return
        }
        guard removals[served.id] == nil || row.record.id != served.id else { return }
        var merged = served.merged(with: row.record)
        let waits = !stands(merged)
        if waits {
            orphans[served.name] = served
            merged = Sync.Record(
                name: served.name,
                kind: served.kind,
                place: row.record.place,
                fields: merged.fields,
                version: served.id == row.record.id ? served.version : row.record.version
            )
        }
        rows[served.name]?.record = merged
        if merged.agrees(with: served) {
            rows[served.name]?.queued = nil
            rows[served.name]?.rejected = false
        } else if row.queued == nil, !waits || merged.fields != served.fields {
            queue(served.name)
        }
        if !waits, merged.id != served.id, removals[served.id] == nil { remove(served.id) }
    }

    private mutating func follow() {
        for root in rows.values.filter({ $0.record.place.parent == nil }).map(\.record.name) {
            for name in descendants(of: root) {
                guard let place = rows[name]?.record.place, let parent = place.parent, let above = rows[parent]?.record.place,
                    place.zone != above.zone,
                    place.chosen < above.chosen || removals[Sync.Record.ID(name: parent, zone: place.zone)] != nil
                        || vacated.contains(Sync.Record.ID(name: parent, zone: place.zone))
                else { continue }
                relocate(name, to: Sync.Record.Place(zone: above.zone, parent: parent, chosen: above.chosen).after(place.chosen))
                let left = Sync.Record.ID(name: parent, zone: place.zone)
                if vacated.remove(left) != nil { remove(left) }
            }
        }
    }

    private mutating func deleted(_ id: Sync.Record.ID) {
        removals[id] = nil
        vacated.remove(id)
        if orphans[id.name]?.id == id { orphans[id.name] = nil }
        guard let row = rows[id.name], row.record.id == id, row.record.version != nil else { return }
        cascade(id.name, at: row.record.edited, queued: false)
    }

    private mutating func left(_ root: Sync.Record.ID) {
        shares[root] = nil
        guard root.zone.owner != .current, let record = rows[root.name]?.record, record.id == root, record.place.parent == nil else { return }
        forget(root.name)
    }
}

extension Sync.Replica {
    public mutating func settle(_ outcomes: [Sync.Outcome]) {
        for outcome in outcomes {
            switch outcome.pending.change {
            case .delete(let id): settle(deleted: id, outcome)
            case .leave(let id): if outcome.answer != .refused(.batch) { departures[id] = nil }
            case .save(let record): settle(saved: record, outcome)
            }
        }
    }

    private mutating func settle(deleted id: Sync.Record.ID, _ outcome: Sync.Outcome) {
        if case .refused(.batch) = outcome.answer { return }
        if removals[id]?.revision == outcome.pending.revision { removals[id] = nil }
        guard rows[id.name] == nil else {
            if case .refused(.reference) = outcome.answer { vacated.insert(id) }
            return
        }
        switch outcome.answer {
        case .refused(.reference(let served?)), .refused(.permission(let served?)): apply(Sync.Batch(changes: [.save(served)]))
        default: return
        }
    }

    private mutating func settle(saved record: Sync.Record, _ outcome: Sync.Outcome) {
        guard let row = rows[record.name], row.record.id == record.id else { return }
        let latest = row.queued?.revision == outcome.pending.revision
        switch outcome.answer {
        case .accepted(let version):
            rows[record.name]?.record.version = version
            if latest { rows[record.name]?.queued = nil }

        case .refused(.batch): return
        case .refused(.changed(let served)): absorb(served)

        case .refused(.permission(let served)):
            if let served {
                rows[record.name] = Row(record: served)
            } else {
                forget(record.name)
            }

        case .refused(.record), .refused(.zone): rows[record.name]?.record.version = nil
        case .refused(.reference): cut(record)

        case .refused(.rejected):
            rows[record.name]?.record.version = nil
            rows[record.name]?.rejected = latest
        }
    }

    private mutating func cut(_ record: Sync.Record) {
        guard rows[record.name]?.record.place.parent == record.place.parent else { return }
        if detaches(record) {
            relocate(record.name, to: rules.place(record.kind, under: nil, chosen: record.edited).after(record.place.chosen))
        } else {
            cascade(record.name, at: record.edited, queued: record.version != nil)
        }
    }

    public mutating func account(_ account: Sync.Account) {
        switch account {
        case .signedIn:
            for root in rows.values.filter({ $0.record.place.parent == nil }).map(\.record.name) {
                for name in [root] + descendants(of: root) where rows[name]?.record.version == nil {
                    guard rows[name]?.queued == nil || rows[name]?.rejected == true else { continue }
                    queue(name, afresh: true)
                }
            }

        case .left(let choice):
            let records = rows.values.map(\.record)
            self = Self(rules: rules)
            guard case .kept = choice else { return }
            for record in records {
                let place = Sync.Record.Place(zone: rules.home, parent: record.place.parent, chosen: record.place.chosen)
                rows[record.name] = Row(record: Sync.Record(name: record.name, kind: record.kind, place: place, fields: record.fields))
            }
        }
    }
}

extension Sync.Replica {
    public mutating func write(_ edit: Sync.Edit, at moment: Time.Instant) throws(Sync.Denial) {
        switch edit {
        case .delete(let name): try delete(name, at: moment)
        case .save(let name, let kind, let parent, let values): try save(name, kind, parent: parent, values, at: moment)
        }
    }

    private mutating func save(
        _ name: Sync.Record.Name,
        _ kind: Sync.Record.Kind,
        parent: Sync.Record.Name?,
        _ values: [Sync.Field.Key: Sync.Value?],
        at moment: Time.Instant
    ) throws(Sync.Denial) {
        let above = try parent.map { parent throws(Sync.Denial) in
            guard let row = rows[parent], row.record.kind == rules.parents[kind] else { throw .parent }
            guard permits(row.record) else { throw .permission }
            return row.record
        }
        let place = rules.place(kind, under: above, chosen: moment)
        guard let row = rows[name] else {
            var record = Sync.Record(name: name, kind: kind, place: place)
            for (key, value) in values { record.set(value, for: key, at: moment) }
            rows[name] = Row(record: record)
            queue(name, afresh: true)
            return
        }
        guard permits(row.record) else { throw .permission }
        var record = row.record
        var changed = false
        for (key, value) in values where record.set(value, for: key, at: moment) { changed = true }
        rows[name]?.record = record
        if changed { queue(name) }
        guard record.place.parent != nil || place.parent != nil else { return }
        guard record.place.parent != nil || record.place.zone.owner == .current else { throw .foreign }
        relocate(name, to: place)
    }

    private mutating func delete(_ name: Sync.Record.Name, at moment: Time.Instant) throws(Sync.Denial) {
        guard let row = rows[name] else { throw .unknown }
        let id = row.record.id
        if row.record.place.parent == nil, id.zone.owner != .current {
            forget(name)
            let revision = next()
            departures[id] = Queued(order: revision, revision: revision)
            return
        }
        guard permits(row.record) else { throw .permission }
        cascade(name, at: moment, queued: true)
    }

    mutating func forget(_ name: Sync.Record.Name) {
        for name in descendants(of: name) + [name] {
            if let id = rows.removeValue(forKey: name)?.record.id { shares[id] = nil }
        }
    }

    mutating func cascade(_ name: Sync.Record.Name, at moment: Time.Instant, queued: Bool) {
        for child in children(of: name) {
            guard let row = rows[child] else { continue }
            if detaches(row.record) {
                relocate(child, to: rules.place(row.record.kind, under: nil, chosen: moment).after(row.record.place.chosen))
            } else {
                cascade(child, at: moment, queued: queued || row.record.version != nil)
            }
        }
        guard let id = rows.removeValue(forKey: name)?.record.id else { return }
        shares[id] = nil
        if queued { remove(id) }
    }

    mutating func relocate(_ name: Sync.Record.Name, to place: Sync.Record.Place) {
        guard var record = rows[name]?.record else { return }
        let old = record.id
        guard record.move(to: place) else { return }
        rows[name]?.record = record
        guard record.id != old else {
            queue(name, afresh: true)
            return
        }
        shares[old] = nil
        let below = descendants(of: name)
        for name in below.reversed() {
            guard let id = rows[name]?.record.id, id.zone != place.zone else { continue }
            remove(id)
        }
        remove(old)
        queue(name, afresh: true)
        for name in below {
            guard var record = rows[name]?.record, record.place.zone != place.zone else { continue }
            record.move(to: Sync.Record.Place(zone: place.zone, parent: record.place.parent, chosen: place.chosen).after(record.place.chosen))
            rows[name]?.record = record
            queue(name, afresh: true)
        }
    }
}
