extension Sync.Session.Keeper {
    enum Turn {
        case idle
        case running
        case again
    }
}

extension Sync.Session.Keeper.Turn {
    var isAgain: Bool {
        if case .again = self { true } else { false }
    }
}
