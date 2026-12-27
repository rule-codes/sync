#if SQLite
    import NIST_FIPS_180
    import SQL
    import SQL_Macros
    import Sync

    extension Sync.Database {
        @Table("sync_fields")
        struct Stamp: Hashable, Sendable {
            let name: String
            let key: String
            let isWaiting: Bool
            let edited: Int64
            var digest: [Byte]?
            var form: Form?
            var integer: Int64?
            var real: Double?
            var text: String?
            var bytes: [Byte]?
        }
    }

    extension Sync.Database.Stamp {
        init(_ field: Sync.Field, _ key: Sync.Field.Key, of name: Sync.Record.Name, isKept: Bool, isWaiting: Bool = false) {
            self.init(name: name.underlying, key: key.underlying, isWaiting: isWaiting, edited: field.edited.stamp)
            if case .asset(let asset)? = field.value {
                digest = asset.digest.bytes
                if case .unread = asset.content { form = .unread }
            }
            guard isKept else { return }
            switch field.value {
            case nil: form = .absent
            case .boolean(let value)?: (form, integer) = (.boolean, value ? 1 : 0)
            case .instant(let value)?: (form, integer) = (.instant, value.stamp)
            case .integer(let value)?: (form, integer) = (.integer, value)
            case .real(let value)?: (form, real) = (.real, value)
            case .text(let value)?: (form, text) = (.text, value)

            case .asset(let asset)?:
                bytes = asset.bytes
                if form == nil { form = .read }
            }
        }

        static func of(_ name: Sync.Record.Name, isWaiting: Bool = false) -> SQL.Where<Self> {
            Self.where { $0.name.eq(name.underlying) && $0.isWaiting.eq(isWaiting) }
        }

        func field(of row: [String: Sync.Value?]?) -> Sync.Field? {
            let moment = Time.Instant(stamp: edited)
            guard let form else {
                guard let value = row?[key] else { return nil }
                guard let digest = digest.flatMap(NIST.FIPS.`180`.Digest.init(bytes:)), case .asset(let asset)? = value else { return Sync.Field(value, edited: moment) }
                return Sync.Field(.asset(Sync.Asset(digest: digest, content: asset.content)), edited: moment)
            }
            let value: Sync.Value? =
                switch form {
                case .absent: nil
                case .boolean: integer.map { .boolean($0 != 0) }
                case .instant: integer.map { .instant(Time.Instant(stamp: $0)) }
                case .integer: integer.map { .integer($0) }
                case .real: real.map { .real($0) }
                case .text: text.map { .text($0) }
                case .read, .unread: asset(form, last: bytes ?? Self.bytes(row?[key]))
                }
            return Sync.Field(value, edited: moment)
        }

        private func asset(_ form: Form, last: [Byte]?) -> Sync.Value? {
            guard let digest = digest.flatMap(NIST.FIPS.`180`.Digest.init(bytes:)) else { return nil }
            if form == .read, let last { return .asset(Sync.Asset(digest: digest, content: .read(last))) }
            return .asset(Sync.Asset(digest: digest, content: .unread(last: last)))
        }

        private static func bytes(_ value: Sync.Value??) -> [Byte]? {
            guard case .asset(let asset)?? = value else { return nil }
            return asset.bytes
        }
    }
#endif
