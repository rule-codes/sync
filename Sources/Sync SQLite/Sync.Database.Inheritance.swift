#if SQLite
    import ISO_9075_2
    import ISO_9075_3
    import Path
    import SQLite
    import SQLite_SQL
    public import Sync

    extension Sync.Database {
        public struct Inheritance: Sendable {
            public let container: String?
            public let archive: Sync.Archive

            public init(container: String?, archive: Sync.Archive) {
                self.container = container
                self.archive = archive
            }
        }
    }

    extension Sync.Database.Inheritance {
        static let schema = "inherited"

        func path(beside main: String) -> String {
            let start = main.lastIndex { $0 == "/" || $0 == "\\" }.map { main.index(after: $0) } ?? main.startIndex
            let file = main[start...]
            let name = file.lastIndex(of: ".").flatMap { $0 == file.startIndex ? nil : file[..<$0] } ?? file
            return "\(main[..<start]).\(name).metadata\(container.map { "-\($0)" } ?? "").sqlite"
        }

        func open(on connection: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
            guard try !connection.holds("SELECT 1 FROM pragma_database_list WHERE \"name\" = \(.text(Self.schema))") else { return true }
            let main = try connection.texts(#"SELECT "file" FROM pragma_database_list WHERE "name" = 'main'"#).first ?? ""
            guard !main.isEmpty, try !Self.isDone(connection) else { return false }
            let path = path(beside: main)
            do throws(Path::Path.Error) {
                guard try Self.exists(Path::Path(validating: path)) else { return false }
            } catch {
                return false
            }
            try connection.run(#"ATTACH DATABASE \#(.text(path)) AS \#(quote: Self.schema)"#)
            return true
        }

        static func close(on connection: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) { try connection.run("DETACH DATABASE \(quote: schema)") }

        static func isDone(_ connection: borrowing SQLite.Connection) throws(ISO.`9075`.`3`.Error) -> Bool {
            try connection.holds(#"SELECT 1 FROM sync.sqlite_master WHERE "name" = 'sync_state'"#)
        }

        private static func exists(_ path: Path::Path) -> Bool {
            var configuration = SQLite.Configuration()
            configuration.readonly = true
            do {
                _ = try SQLite.Database(path: path, configuration: configuration)
                return true
            } catch {
                return false
            }
        }
    }
#endif
