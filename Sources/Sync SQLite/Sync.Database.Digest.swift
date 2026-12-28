#if SQLite
    import ISO_9075_2
    import NIST_FIPS_180
    import SQL
    import SQLite_SQL
    import Sync

    extension Sync.Database {
        struct Digest: SQLite.Function.Scalar {}
    }

    extension Sync.Database.Digest {
        typealias Input = [Byte]
        typealias Output = [Byte]

        var name: String { "sync_digest" }
        var argumentCount: Int? { 1 }
        var isDeterministic: Bool { true }

        func invoke(_ decoder: inout some SQL.Query.Decoder) throws(ISO.`9075`.`2`.Value.Failure) -> ISO.`9075`.`2`.Value {
            do throws(SQL.Query.Decoding.Error) {
                guard let bytes = try decoder.decode([Byte].self) else { return .null }
                return .blob(NIST.FIPS.`180`.SHA256.digest(bytes).bytes)
            } catch {
                throw ISO.`9075`.`2`.Value.Failure(error)
            }
        }
    }
#endif
