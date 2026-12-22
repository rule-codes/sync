public import Sync

extension Sync.Laws {
    public enum Law: String, CaseIterable, Hashable, Sendable {
        case edits = "edits of different fields on two devices are both kept"
        case newest = "the newest edit of a field wins, whichever device sends first"
        case cleared = "a field cleared later wins over an older value"
        case sending = "an edit made while a change is sent is not settled with it"
        case batch = "a change refused with its batch is given again"
        case orphan = "a record that comes before its parent waits for it"
        case missing = "a save whose parent is gone follows its kind's rule"
        case deletion = "a fetched deletion removes the record and its unsent edit"
        case gone = "a record moved under a parent another device deleted is gone on every device"
        case again = "a record deleted and made again on one device is on every device"
        case asset = "an asset that cannot be read never clears the bytes a device has"
        case place = "the later move decides the parent, and children go with it"
        case shared = "a share brings the root and its children to the other account"
        case readers = "a record shared to read refuses a write"
        case revoked = "an ended share takes its records from the other account"
        case leaving = "deleting a root another account owns leaves its share, also after a refused batch"
        case crossing = "a move from a private to a shared parent and back leaves one record"
        case privacy = "a private kind stays home under a shared parent"
        case losses = "a lost zone removes its records, and a reset one sends them again"
        case account = "a sign-in sends what the service does not know, and leaving clears the store"
        case position = "the position is kept with the batch it came with"
    }
}
