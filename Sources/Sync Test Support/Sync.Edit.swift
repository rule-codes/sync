public import Sync

extension Sync {
    public enum Edit: Hashable, Sendable {
        case delete(Record.Name)
        case save(Record.Name, Record.Kind, parent: Record.Name? = nil, _ fields: [Field.Key: Value?] = [:])
    }
}
