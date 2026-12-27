public import Interface

extension Sync {
    /// The sync of one store with one account, from the launch of an app to its end.
    @Interface
    public struct Session: Session.Interface, Sendable {
        public protocol Interface {
            /// Starts, or starts again; says whether this call did it, and not a start that was under way.
            func start() async -> Bool
            /// Starts, and starts again on each change of account and after each pause, until its task is cancelled.
            func follow() async
            func state() async -> Sync.Session.State
            func failure() async -> Sync.Session.Failure?
        }
    }
}
