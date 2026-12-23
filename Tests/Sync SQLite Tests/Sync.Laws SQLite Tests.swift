#if SQLite
    import Sync
    import Sync_SQLite
    import Sync_Test_Support
    import Testing

    @Suite struct `Sync.Laws SQLite Tests` {
        @Test(arguments: Sync.Laws.Law.allCases)
        func `the store over SQLite keeps each law of a local store`(law: Sync.Laws.Law) async {
            let violation = await Sync.Laws.violation(law) { _ throws(Sync.Unavailable) in
                do {
                    return try await Home().subject
                } catch {
                    throw Sync.Unavailable(reason: "\(error)")
                }
            }
            #expect(violation == nil)
        }
    }
#endif
