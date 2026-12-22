public import Byte
public import NIST_FIPS_180_4

extension Sync {
    public struct Asset: Sendable {
        public let digest: NIST.FIPS.`180`.`4`.Digest
        public let content: Content

        public init(digest: NIST.FIPS.`180`.`4`.Digest, content: Content) {
            self.digest = digest
            self.content = content
        }

        public init(_ bytes: [Byte]) {
            self.init(digest: NIST.FIPS.`180`.`4`.SHA256.digest(bytes), content: .read(bytes))
        }
    }
}

extension Sync.Asset {
    public var bytes: [Byte]? {
        switch content {
        case .read(let bytes): bytes
        case .unread(let last): last
        }
    }

    public func keeping(_ last: Self) -> Self {
        switch (content, last.content) {
        case (.unread, .read(let bytes)) where last.digest == digest: Self(digest: digest, content: .read(bytes))
        case (.unread(last: nil), _): Self(digest: digest, content: .unread(last: last.bytes))
        default: self
        }
    }
}

extension Sync.Asset: Hashable {
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.digest == rhs.digest }

    public func hash(into hasher: inout Hasher) { hasher.combine(digest) }
}
