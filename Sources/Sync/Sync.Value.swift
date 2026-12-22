public import Time

extension Sync {
    public enum Value: Hashable, Sendable {
        case asset(Asset)
        case boolean(Bool)
        case instant(Time.Instant)
        case integer(Int64)
        case real(Double)
        case text(String)
    }
}
