#if SQLite
    import IETF_RFC_9562
    import ISO_9075_2
    import ISO_9075_3
    import SQL
    import Sync

    extension Optional where Wrapped == Sync.Value {
        var stored: ISO.`9075`.`2`.Value {
            switch self {
            case nil: .null
            case .asset(let asset)?: asset.bytes.map { .blob($0) } ?? .null
            case .boolean(let value)?: .bool(value)
            case .instant(let value)?: .timestamp(value)
            case .integer(let value)?: .int(value)
            case .real(let value)?: .double(value)
            case .text(let value)?: .text(value)
            }
        }
    }

    extension Optional where Wrapped == Sync.Value {
        init(stored value: ISO.`9075`.`2`.Value) throws(ISO.`9075`.`3`.Error) {
            self =
                switch value {
                case .null: nil
                case .blob(let bytes): .asset(Sync.Asset(bytes))
                case .bool(let value): .boolean(value)
                case .timestamp(let value): .instant(value)
                case .int(let value): .integer(value)
                case .double(let value): .real(value)
                case .text(let value), .decimal(let value): .text(value)
                case .json(let bytes): .text(String(decoding: bytes.map(\.bitPattern), as: UTF8.self))
                case .uuid(let value): .text(String(value).lowercased())
                case .array: throw .decoding("SQLite has no array values")
                case .invalid(let failure): throw .binding(failure)
                }
        }
    }

    extension Optional where Wrapped == Sync.Value {
        func isStored(as row: Self) -> Bool {
            switch (self, row) {
            case (.boolean(let served)?, .integer(let own)?): own == (served ? 1 : 0)
            case (.integer(let served)?, .boolean(let own)?): served == (own ? 1 : 0)
            case (.integer(let served)?, .real(let own)?), (.real(let own)?, .integer(let served)?): Double(served) == own
            case (.instant(let served)?, .instant(let own)?): Self.isNear(served.stamp, own.stamp)
            default: self == row
            }
        }

        private static func isNear(_ served: Int64, _ own: Int64) -> Bool {
            let (difference, isTooFar) = served.subtractingReportingOverflow(own)
            return !isTooFar && difference.magnitude < 1_000
        }
    }

    extension Sync.Value {
        var unread: Self {
            guard case .asset(let asset) = self else { return self }
            return .asset(Sync.Asset(digest: asset.digest, content: .unread(last: nil)))
        }
    }

    extension Sync.Record {
        var isUnread: Bool {
            fields.values.contains { field in
                guard case .asset(let asset)? = field.value else { return false }
                return asset.bytes == nil
            }
        }
    }
#endif
