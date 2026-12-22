extension Sync {
    public struct Outcome: Hashable, Sendable {
        public let pending: Pending
        public let answer: Answer

        public init(_ pending: Pending, answer: Answer) {
            self.pending = pending
            self.answer = answer
        }
    }
}
