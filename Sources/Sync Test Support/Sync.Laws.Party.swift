import Sync

extension Sync.Laws {
    struct Party: Sendable {
        let law: Law
        let subject: Subject
        let device: Sync.Device

        init(law: Law, subject: Subject, service: Sync.Service, account: String) {
            self.law = law
            self.subject = subject
            device = Sync.Device(store: subject.store, service: service, account: account)
        }
    }
}

extension Sync.Laws.Party {
    func write(_ edit: Sync.Edit, at second: Int64) async throws(Sync.Laws.Violation) {
        do throws(Sync.Denial) {
            try await subject.write(edit, Sync.Laws.moment(second))
        } catch {
            throw broken("\(edit) is denied: \(error)")
        }
    }

    func denies(_ edit: Sync.Edit, at second: Int64) async -> Sync.Denial? {
        do throws(Sync.Denial) {
            try await subject.write(edit, Sync.Laws.moment(second))
            return nil
        } catch {
            return error
        }
    }

    func reach<Value>(_ body: (Sync.Device) async throws(Sync.Unavailable) -> Value) async throws(Sync.Laws.Violation) -> Value {
        do throws(Sync.Unavailable) {
            return try await body(device)
        } catch {
            throw broken(error.reason)
        }
    }

    func sync() async throws(Sync.Laws.Violation) {
        try await reach { device throws(Sync.Unavailable) in try await device.sync() }
    }

    func sharing<Value>(_ body: (Sync.Sharing) async throws(Sync.Sharing.Refusal) -> Value) async throws(Sync.Laws.Violation) -> Value {
        do throws(Sync.Sharing.Refusal) {
            return try await body(device.sharing)
        } catch {
            throw broken("the sharing is refused: \(error)")
        }
    }

    func record(_ name: Sync.Record.Name) async throws(Sync.Laws.Violation) -> Sync.Record {
        guard let record = await subject.records()[name] else { throw broken("\(name.underlying) is not there") }
        return record
    }

    func expect(_ holds: Bool, _ found: String) throws(Sync.Laws.Violation) {
        guard holds else { throw broken(found) }
    }

    func holds(_ names: Set<Sync.Record.Name>) async throws(Sync.Laws.Violation) {
        let found = Set(await subject.records().keys)
        try expect(found == names, "\(device.account) holds \(found.map(\.underlying).sorted()), not \(names.map(\.underlying).sorted())")
    }

    func broken(_ found: String) -> Sync.Laws.Violation { Sync.Laws.Violation(law, found: found) }
}
