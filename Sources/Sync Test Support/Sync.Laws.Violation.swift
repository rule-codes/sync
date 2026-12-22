public import Sync

extension Sync.Laws {
    public struct Violation: Swift.Error, Hashable, Sendable {
        public let law: Law
        public let found: String

        public init(_ law: Law, found: String) {
            self.law = law
            self.found = found
        }
    }
}
