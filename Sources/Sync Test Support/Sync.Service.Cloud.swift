import Sync

extension Sync.Service {
    struct Cloud: Sendable {
        var zones: Set<Region> = []
        var records: [Address: Sync.Record] = [:]
        var shares: [Address: Grant] = [:]
        var rejected: Set<Sync.Record.Name> = []
        var views: [String: View] = [:]
        var version = 0
    }
}

extension Sync.Service.Cloud {
    func address(_ id: Sync.Record.ID, for account: String) -> Address {
        let owner =
            switch id.zone.owner {
            case .current: account
            case .other(let owner): owner
            }
        return Address(region: Region(owner: owner, name: id.zone.name), name: id.name)
    }

    func root(of address: Address) -> Address {
        var root = address
        while let parent = records[root]?.place.parent { root = Address(region: root.region, name: parent) }
        return root
    }

    func access(to address: Address, for account: String) -> Sync.Access? {
        guard address.region.owner != account else { return .write }
        guard let grant = shares[root(of: address)], grant.members.contains(account) else { return nil }
        return grant.access
    }

    func seen(_ record: Sync.Record, at region: Region, by account: String) -> Sync.Record {
        let zone = region.zone(for: account)
        let place = Sync.Record.Place(zone: zone, parent: record.place.parent, chosen: record.place.chosen)
        return Sync.Record(name: record.name, kind: record.kind, place: place, fields: record.fields, version: record.version)
    }

    func view(for account: String) -> (records: [Sync.Record.ID: Sync.Record], shares: [Sync.Record.ID: Sync.Share]) {
        var found: [Sync.Record.ID: Sync.Record] = [:]
        for (address, record) in records where access(to: address, for: account) != nil {
            let record = seen(record, at: address.region, by: account)
            found[record.id] = record
        }
        var granted: [Sync.Record.ID: Sync.Share] = [:]
        for (root, grant) in shares where root.region.owner == account || grant.members.contains(account) {
            let id = Sync.Record.ID(name: root.name, zone: root.region.zone(for: account))
            granted[id] = Sync.Share(root: id, access: grant.access)
        }
        return (found, granted)
    }
}

extension Sync.Service.Cloud {
    mutating func pull(after position: Sync.Position?, for account: String) -> Sync.Batch {
        note(account)
        let log = views[account]?.log ?? []
        let start = position.flatMap { UInt(String(decoding: $0.bytes.map(\.bitPattern), as: UTF8.self)) } ?? 0
        var changes: [Sync.Record.ID: Sync.Change] = [:]
        var shares: [Sync.Record.ID: Sync.Share] = [:]
        var ended: Set<Sync.Record.ID> = []
        var losses: [Sync.Zone: Sync.Zone.Loss] = [:]
        for entry in log.dropFirst(Int(clamping: start)) {
            switch entry {
            case .changed(.leave(let id)):
                shares[id] = nil
                ended.insert(id)

            case .changed(let change): changes[change.id] = change
            case .lost(let zone, let loss): losses[zone] = loss

            case .shared(let share):
                shares[share.root] = share
                ended.remove(share.root)
            }
        }
        return Sync.Batch(
            changes: changes.values.sorted { $0.id.name.underlying < $1.id.name.underlying } + ended.map { .leave($0) },
            shares: Array(shares.values),
            losses: losses,
            position: Sync.Position(bytes: [Byte](utf8: String(log.count)))
        )
    }

    mutating func note(_ account: String) {
        let (records, shares) = view(for: account)
        var view = views[account] ?? View()
        for (id, record) in records where view.records[id] != record || view.records[id]?.version != record.version {
            view.log.append(.changed(.save(record)))
        }
        for id in view.records.keys where records[id] == nil { view.log.append(.changed(.delete(id))) }
        for (id, share) in shares where view.shares[id] != share { view.log.append(.shared(share)) }
        for id in view.shares.keys where shares[id] == nil { view.log.append(.changed(.leave(id))) }
        view.records = records
        view.shares = shares
        views[account] = view
    }

    mutating func lose(_ region: Region, _ loss: Sync.Zone.Loss) {
        let zone = region.zone(for: region.owner)
        records = records.filter { $0.key.region != region }
        shares = shares.filter { $0.key.region != region }
        zones.remove(region)
        var view = views[region.owner] ?? View()
        view.records = view.records.filter { $0.key.zone != zone }
        view.log.append(.lost(zone, loss))
        views[region.owner] = view
    }
}

extension Sync.Service.Cloud {
    mutating func push(_ changes: [Sync.Pending], from account: String) -> [Sync.Outcome] {
        for account in views.keys { note(account) }
        var answers: [Sync.Pending: Sync.Outcome.Answer] = [:]
        for changes in Dictionary(grouping: changes, by: { address($0.change.id, for: account).region }).values {
            var trial = self
            var refused: Set<Sync.Pending> = []
            for pending in changes {
                let answer = trial.answer(pending.change, from: account)
                answers[pending] = answer
                switch (pending.change, answer) {
                case (.delete, .refused(.record)), (_, .accepted): continue
                default: refused.insert(pending)
                }
            }
            if refused.isEmpty {
                self = trial
            } else {
                for pending in changes where !refused.contains(pending) { answers[pending] = .refused(.batch) }
            }
        }
        for account in views.keys { note(account) }
        return changes.compactMap { pending in answers[pending].map { Sync.Outcome(pending, answer: $0) } }
    }

    private mutating func answer(_ change: Sync.Change, from account: String) -> Sync.Outcome.Answer {
        switch change {
        case .delete(let id): delete(address(id, for: account), from: account)
        case .leave(let id): leave(address(id, for: account), account)
        case .save(let record): save(record, at: address(record.id, for: account), from: account)
        }
    }

    private mutating func leave(_ root: Address, _ account: String) -> Sync.Outcome.Answer {
        shares[root]?.members.remove(account)
        return .accepted(nil)
    }

    private mutating func delete(_ address: Address, from account: String) -> Sync.Outcome.Answer {
        guard let record = records[address], let access = access(to: address, for: account) else { return .refused(.record) }
        let served = seen(record, at: address.region, by: account)
        guard access == .write else { return .refused(.permission(served)) }
        guard !records.contains(where: { $0.key.region == address.region && $0.value.place.parent == address.name }) else {
            return .refused(.reference(served))
        }
        records[address] = nil
        shares[address] = nil
        return .accepted(nil)
    }

    private mutating func save(_ record: Sync.Record, at address: Address, from account: String) -> Sync.Outcome.Answer {
        let owned = address.region.owner == account
        guard zones.contains(address.region) else { return .refused(owned ? .zone : .permission(nil)) }
        guard !rejected.contains(record.name) else { return .refused(.rejected) }
        let served = records[address].map { seen($0, at: address.region, by: account) }
        if served != nil {
            guard let access = access(to: address, for: account) else { return .refused(.permission(nil)) }
            guard access == .write else { return .refused(.permission(served)) }
        }
        guard served?.version == record.version else {
            guard let served else { return .refused(.record) }
            return .refused(.changed(served))
        }
        if let parent = record.place.parent {
            let above = Address(region: address.region, name: parent)
            guard records[above] != nil else { return .refused(owned ? .reference(nil) : .permission(nil)) }
            guard access(to: above, for: account) == .write else { return .refused(.permission(served)) }
            shares[address] = nil
        } else if !owned, served?.place.parent != nil || served == nil {
            return .refused(.permission(served))
        }
        version += 1
        var stored = record
        stored.version = Sync.Record.Version(bytes: [Byte](utf8: String(version)))
        records[address] = stored
        return .accepted(stored.version)
    }
}

extension Sync.Service.Cloud {
    mutating func share(_ root: Sync.Record.ID, access: Sync.Access, for account: String) throws(Sync.Sharing.Refusal) -> Sync.Invitation {
        let address = address(root, for: account)
        guard address.region.owner == account else { throw .foreign }
        guard let record = records[address] else { throw .unsent }
        guard record.place.parent == nil else { throw .child }
        if let grant = shares[address] {
            shares[address]?.access = access
            return grant.invitation
        }
        version += 1
        let invitation = Sync.Invitation(bytes: [Byte](utf8: "invitation \(version)"))
        shares[address] = Grant(invitation: invitation, access: access)
        return invitation
    }

    mutating func accept(_ invitation: Sync.Invitation, for account: String) throws(Sync.Sharing.Refusal) -> Sync.Share {
        guard let (root, grant) = shares.first(where: { $0.value.invitation == invitation }) else { throw .invitation }
        if root.region.owner != account { shares[root]?.members.insert(account) }
        return Sync.Share(root: Sync.Record.ID(name: root.name, zone: root.region.zone(for: account)), access: grant.access)
    }

    mutating func end(_ root: Sync.Record.ID, for account: String) throws(Sync.Sharing.Refusal) {
        let address = address(root, for: account)
        guard let grant = shares[address] else { throw .unshared }
        if address.region.owner == account {
            shares[address] = nil
        } else {
            guard grant.members.contains(account) else { throw .unshared }
            shares[address]?.members.remove(account)
        }
    }
}
