#if SQLite
    public import IETF_RFC_4122
    public import Sync

    extension Sync {
        public protocol Identifier: Sendable {
            var text: String { get }
        }
    }

    extension String: Sync.Identifier {
        public var text: String { self }
    }

    extension Substring: Sync.Identifier {
        public var text: String { String(self) }
    }

    extension IETF.RFC.`4122`.UUID: Sync.Identifier {
        public var text: String { String(self).lowercased() }
    }

    extension Tagged: Sync.Identifier where Tag: ~Copyable & ~Escapable, Underlying: Sync.Identifier {
        public var text: String { underlying.text }
    }
#endif
