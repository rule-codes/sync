import Sync
import Sync_Test_Support
import Testing

@Suite struct `Sync.Laws Tests` {
    @Test(arguments: Sync.Laws.Law.allCases)
    func `the store in memory keeps each law of a local store`(law: Sync.Laws.Law) async {
        let violation = await Sync.Laws.violation(law) { rules in Sync.Memory(rules: rules).subject }
        #expect(violation == nil)
    }
}
