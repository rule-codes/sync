#if SQLite
    import IETF_RFC_4122
    import ISO_9075
    import ISO_9075_Call_Level_Interface
    import SQL
    import Sync

    extension Optional where Wrapped == Sync.Value {
        var stored: ISO.`9075`.Value {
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
        init(stored value: ISO.`9075`.Value) throws(ISO.`9075`.Error) {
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
#endif
