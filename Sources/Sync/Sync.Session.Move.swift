extension Sync.Session {
    /// Why a store did not move to the account that is signed in.
    public enum Move<Refusal: Swift.Error>: Swift.Error {
        case refused(Refusal)
        case session(Failure)
    }
}

extension Sync.Session.Move: Equatable where Refusal: Equatable {}
