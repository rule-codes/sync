extension Sync.Outcome {
    public enum Refusal: Hashable, Sendable {
        case batch
        case changed(Sync.Record)
        case permission(Sync.Record?)
        case record
        case reference(Sync.Record?)
        case rejected
        case zone
    }
}
