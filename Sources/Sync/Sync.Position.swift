public import Byte

extension Sync {
    public struct Position: Hashable, Sendable {
        public let bytes: [Byte]

        public init(bytes: [Byte]) {
            self.bytes = bytes
        }
    }
}
