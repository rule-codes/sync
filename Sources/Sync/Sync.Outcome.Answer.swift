extension Sync.Outcome {
    public enum Answer: Hashable, Sendable {
        case accepted(Sync.Record.Version?)
        case refused(Refusal)
    }
}
