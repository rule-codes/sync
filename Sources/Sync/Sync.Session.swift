public import Interface

extension Sync {
    @Interface
    public struct Session: Session.Interface, Sendable {
        public protocol Interface {
            func start() async -> Bool
            func follow() async
            func current() async -> Sync.Session.State
            func reason() async -> Sync.Session.Failure?
        }
    }
}
