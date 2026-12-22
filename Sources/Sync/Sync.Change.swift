extension Sync {
    public enum Change: Hashable, Sendable {
        case delete(Record.ID)
        case leave(Record.ID)
        case save(Record)
    }
}

extension Sync.Change {
    public var id: Sync.Record.ID {
        switch self {
        case .delete(let id), .leave(let id): id
        case .save(let record): record.id
        }
    }
}
