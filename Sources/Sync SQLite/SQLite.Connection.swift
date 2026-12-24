#if SQLite
    import ISO_9075_2
    import ISO_9075_3
    import SQLite
    import SQLite_SQL
    import Sync

    extension SQLite.Connection {
        borrowing func run(_ fragment: ISO.`9075`.`2`.Fragment) throws(ISO.`9075`.`3`.Error) { _ = try execute(fragment) }

        borrowing func texts(_ fragment: ISO.`9075`.`2`.Fragment) throws(ISO.`9075`.`3`.Error) -> [String] {
            try fetchAll(fragment) { row throws(ISO.`9075`.`3`.Error) in
                guard case .text(let text) = try row.value(at: 0) else { throw .decoding("the first column holds no text") }
                return text
            }
        }

        borrowing func holds(_ fragment: ISO.`9075`.`2`.Fragment) throws(ISO.`9075`.`3`.Error) -> Bool {
            try !fetchAll("SELECT 1 WHERE EXISTS (\(fragment))") { _ in () }.isEmpty
        }

        borrowing func attempt(_ fragment: ISO.`9075`.`2`.Fragment) throws(ISO.`9075`.`3`.Error) -> Bool {
            do throws(ISO.`9075`.`3`.Error) {
                try run(fragment)
                return true
            } catch {
                guard let code = SQLite.Error.Code(error), SQLite.Error.Code(primary: code) == .constraint else { throw error }
                return false
            }
        }
    }
#endif
