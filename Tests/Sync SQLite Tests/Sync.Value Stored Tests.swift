#if SQLite
    import Byte
    import ISO_9075_2
    import Sync
    import Testing
    import Time

    @testable import Sync_SQLite

    @Suite struct `Sync.Value Stored Tests` {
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
    }
#endif
