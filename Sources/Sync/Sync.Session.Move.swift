extension Sync.Session {
    public enum Move<Refusal: Swift.Error>: Swift.Error {
        case refused(Refusal)
        case session(Failure)
    }
}

extension Sync.Session.Move: Equatable where Refusal: Equatable {}

extension Sync.Session.Move: Swift.Hashable where Refusal: Swift.Hashable {}
