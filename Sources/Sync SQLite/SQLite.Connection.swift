#if SQLite
    import ISO_9075
    import ISO_9075_Call_Level_Interface
    import SQLite
    import SQLite_SQL
    import Sync

    extension SQLite.Connection {
        borrowing func run(_ fragment: ISO.`9075`.Fragment) throws(ISO.`9075`.Error) { _ = try execute(fragment) }

        borrowing func texts(_ fragment: ISO.`9075`.Fragment) throws(ISO.`9075`.Error) -> [String] {
            try fetchAll(fragment) { row throws(ISO.`9075`.Error) in
                guard case .text(let text) = try row.value(at: 0) else { throw .decoding("the first column holds no text") }
                return text
            }
        }

        borrowing func holds(_ fragment: ISO.`9075`.Fragment) throws(ISO.`9075`.Error) -> Bool {
            try !fetchAll("SELECT 1 WHERE EXISTS (\(fragment))") { _ in () }.isEmpty
        }

        borrowing func attempt(_ fragment: ISO.`9075`.Fragment) throws(ISO.`9075`.Error) -> Bool {
            do throws(ISO.`9075`.Error) {
                try run(fragment)
                return true
            } catch {
                guard let code = SQLite.Error.Code(error), SQLite.Error.Code(primary: code) == .constraint else { throw error }
                return false
            }
        }
    }
#endif
