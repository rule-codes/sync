public import Byte

extension Sync.Record {
    public struct Version: Hashable, Sendable {
        public let bytes: [Byte]

        public init(bytes: [Byte]) {
            self.bytes = bytes
        }
    }
}
