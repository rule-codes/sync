#if SQLite
    import Byte
    import IETF_RFC_9562
    import ISO_9075_2
    import ISO_9075_3
    import Sync
    import Testing
    import Time

    @testable import Sync_SQLite

    @Suite struct `Sync.Value Stored Tests` {
        typealias Inheriting = `Sync.Database.Inheritance Tests`

        @Test func `a stored JSON value is read as its text`() throws {
            #expect(try Sync.Value?(stored: .json([Byte](utf8: "{}"))) == .text("{}"))
        }

        @Test func `two instants within a microsecond are the same stored value`() {
            let served = Sync.Value?.some(.instant(Time.Instant(stamp: 5_000)))
            #expect(served.isStored(as: .instant(Time.Instant(stamp: 5_999))))
            #expect(!served.isStored(as: .instant(Time.Instant(stamp: 6_000))))
        }

        @Test func `an unread asset keeps its digest and no bytes`() {
            let asset = Sync.Asset([Byte](utf8: "new"))
            #expect(Sync.Value.asset(asset).unread == .asset(Sync.Asset(digest: asset.digest, content: .unread(last: nil))))
            #expect(Sync.Value.boolean(true).unread == .boolean(true))
        }

        @Test func `each value of a row is read as the value a record holds`() throws {
            let moment = Time.Instant(secondsSinceUnixEpoch: 1)
            let bytes = [Byte](utf8: "new")
            let uuid = IETF.RFC.`9562`.UUID(bytes: (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15))
            let values: [(ISO.`9075`.`2`.Value, Sync.Value?)] = [
                (.null, nil), (.blob(bytes), .asset(Sync.Asset(bytes))), (.bool(true), .boolean(true)), (.timestamp(moment), .instant(moment)), (.int(3), .integer(3)),
                (.double(0.5), .real(0.5)), (.text("a"), .text("a")), (.decimal("1.50"), .text("1.50")),
                (.uuid(uuid), .text("00010203-0405-0607-0809-0a0b0c0d0e0f")),
            ]
            for (stored, value) in values { #expect(try Sync.Value?(stored: stored) == value) }
        }

        @Test func `a value SQLite cannot hold is refused`() {
            #expect(throws: ISO.`9075`.`3`.Error.decoding("SQLite has no array values")) { try Sync.Value?(stored: .array([], of: .int)) }
            let failure = ISO.`9075`.`2`.Value.Failure("too large")
            #expect(throws: ISO.`9075`.`3`.Error.binding(failure)) { try Sync.Value?(stored: .invalid(failure)) }
        }

        @Test func `an asset is stored as its last bytes, and as null when there are none`() {
            let (digest, last) = (Sync.Asset([Byte](utf8: "new")).digest, [Byte](utf8: "old"))
            #expect(Sync.Value?.some(.asset(Sync.Asset(digest: digest, content: .unread(last: last)))).stored == .blob(last))
            #expect(Sync.Value?.some(.asset(Sync.Asset(digest: digest, content: .unread(last: nil)))).stored == .null)
        }

        @Test func `a truth and a number are the same stored value where SQLite keeps them alike`() {
            let same: [(Sync.Value?, Sync.Value?)] = [
                (.boolean(true), .integer(1)), (.boolean(false), .integer(0)), (.integer(1), .boolean(true)), (.integer(0), .boolean(false)), (.integer(2), .real(2)), (.real(2), .integer(2)),
            ]
            for (served, own) in same { #expect(served.isStored(as: own)) }
            let other: [(Sync.Value?, Sync.Value?)] = [
                (.boolean(true), .integer(0)), (.boolean(false), .integer(1)), (.integer(0), .boolean(true)), (.integer(1), .boolean(false)), (.integer(2), .real(2.5)), (.text("1"), .integer(1)),
                (.instant(Time.Instant(stamp: .min)), .instant(Time.Instant(stamp: .max))),
            ]
            for (served, own) in other { #expect(!served.isStored(as: own)) }
        }

        @Test func `an instant is stored in nanoseconds, and one beyond what they count as the nearest they do`() {
            for stamp: Int64 in [.min, .min + 1, -1_000_000_001, -1, 0, 1, 1_999_999_999, .max - 1, .max] { #expect(Time.Instant(stamp: stamp).stamp == stamp) }
            #expect(Time.Instant(stamp: .max).advanced(by: .nanoseconds(1)).stamp == .max)
            #expect(Time.Instant(stamp: .min).advanced(by: .nanoseconds(-1)).stamp == .min)
            #expect(Time.Instant(secondsSinceUnixEpoch: .max).stamp == .max && Time.Instant(secondsSinceUnixEpoch: .min).stamp == .min)
        }

        @Test func `the files of the store and of the earlier engine are named beside the database`() {
            func path(_ main: String, _ container: String?) -> String { Sync.Database.Inheritance(container: container, archive: Inheriting.archive).path(beside: main) }
            #expect(path("/data/app.sqlite", "box") == "/data/.app.metadata-box.sqlite")
            #expect(path("/data.d/app", nil) == "/data.d/.app.metadata.sqlite")
            #expect(path("app.old.db", nil) == ".app.old.metadata.sqlite")
            #expect(path(#"C:\data\.hidden"#, nil) == #"C:\data\..hidden.metadata.sqlite"#)
            let (folder, file) = Sync.Database.parts(of: "/data/")
            #expect(folder == "/data/" && file.isEmpty)
        }
    }
#endif
