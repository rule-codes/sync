public import Byte
public import Interface

extension Sync {
    @Interface
    public struct Archive: Archive.Interface, Sendable {
        public protocol Interface {
            func record(_ archive: [Byte], assets: [Byte]?, under rules: Sync.Rules) throws(Sync.Unavailable) -> Sync.Record?
            func share(_ archive: [Byte], of root: Sync.Record.ID) throws(Sync.Unavailable) -> Sync.Share
            func position(_ states: [String: String]) throws(Sync.Unavailable) -> Sync.Position?
            func zone(_ name: String, owner: String) throws(Sync.Unavailable) -> Sync.Zone
        }
    }
}
