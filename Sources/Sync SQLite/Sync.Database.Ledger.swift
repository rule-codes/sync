#if SQLite
    import Graph
    import ISO_9075
    import ISO_9075_Call_Level_Interface
    import Index
    import SQL
    import SQL_Macros
    import SQLite
    import SQLite_SQL
    import Sync

    extension Sync.Database {
        struct Ledger: Sendable {
            let rules: Sync.Rules
            let tables: [String: Table]
            let names: [String]
            let rank: [String: Int]
            let dependents: [String: [Reference]]

            init(tables found: [Table], home: Sync.Zone, reading db: borrowing SQLite.Connection) throws(Error) {
                var tables: [String: Table] = [:]
                for table in found where tables[table.name] == nil {
                    var table = table
                    guard !table.name.contains(":") else { throw .name(table: table.name) }
                    do throws(ISO.`9075`.Error) {
                        table.references = try Self.references(of: table.name, db)
                        guard try !db.holds("SELECT 1 FROM pragma_index_list(\(.text(table.name))) WHERE \"unique\" AND \"origin\" <> 'pk'") else {
                            throw .execution("")
                        }
                    } catch .execution("") {
                        throw .uniqueness(table: table.name)
                    } catch {
                        throw .database(error)
                    }
                    tables[table.name] = table
                }
                for table in tables.values.sorted(by: { $0.name < $1.name }) {
                    for reference in table.references {
                        guard tables[reference.target] != nil else { throw .reference(table: table.name, column: reference.column, to: reference.target) }
                        guard table.references.count > 1 || ![.restrict, .noAction].contains(reference.action) else {
                            throw .action(table: table.name, column: reference.column)
                        }
                    }
                }
                names = try Self.order(tables)
                rank = Dictionary(uniqueKeysWithValues: zip(names, names.indices))
                dependents = Dictionary(grouping: names.compactMap { tables[$0] }.flatMap(\.references), by: \.target)
                self.tables = tables
                var (parents, privates, detached): ([Sync.Record.Kind: Sync.Record.Kind], Set<Sync.Record.Kind>, Set<Sync.Record.Kind>) = ([:], [], [])
                for table in tables.values {
                    let kind = Sync.Record.Kind(_unchecked: table.name)
                    if table.isPrivate { privates.insert(kind) }
                    guard table.references.count == 1, let parent = table.references.first else { continue }
                    parents[kind] = Sync.Record.Kind(_unchecked: parent.target)
                    if parent.isDetaching { detached.insert(kind) }
                }
                do throws(Sync.Rules.Cycle) {
                    rules = try Sync.Rules(home: home, parents: parents, privates: privates, detached: detached)
                } catch {
                    throw .cycle
                }
            }
        }
    }

    extension Sync.Database.Ledger {
        private static func references(of table: String, _ db: borrowing SQLite.Connection) throws(ISO.`9075`.Error) -> [Sync.Database.Reference] {
            try db.fetchAll(
                """
                SELECT f."from", f."table", f."on_delete", c."dflt_value"
                FROM pragma_foreign_key_list(\(.text(table))) AS f JOIN pragma_table_info(\(.text(table))) AS c ON c."name" = f."from"
                ORDER BY f."id", f."seq"
                """
            ) { row throws(ISO.`9075`.Error) in
                guard case .text(let column) = try row.value(at: 0), case .text(let target) = try row.value(at: 1), case .text(let found) = try row.value(at: 2),
                    let action = SQLite.Pragma.Foreign.Key.Action(rawValue: found)
                else { throw .decoding("a foreign key") }
                let fallback: String? = if case .text(let text) = try row.value(at: 3) { text } else { nil }
                return Sync.Database.Reference(table: table, column: column, target: target, action: action, fallback: fallback)
            }
        }

        private static func order(_ tables: [String: Sync.Database.Table]) throws(Sync.Database.Error) -> [String] {
            let names = tables.keys.sorted()
            var graph = Graph.Sequential<String, Graph.Adjacency.List<String>>.Builder()
            var nodes: [String: Graph.Node<String>] = [:]
            for name in names { nodes[name] = graph.placeholder() }
            var referencing: [Graph.Node<String>] = []
            var found: [Graph.Node<String>: String] = [:]
            for name in names {
                guard let node = nodes[name] else { continue }
                found[node] = name
                let referenced = (tables[name]?.references ?? []).map(\.target).sorted().compactMap { nodes[$0] }
                guard !referenced.isEmpty else { continue }
                referencing.append(node)
                graph.fill(node, with: .init(adjacent: referenced.reversed()))
            }
            let sorted = graph.build().traverse.topological(from: referencing, using: .list)
            guard !sorted.hasCycles else { throw .cycle }
            var ordered: [String] = []
            for (node, _) in sorted.reversed() {
                if let name = found[node] { ordered.append(name) }
            }
            return ordered + names.filter { !ordered.contains($0) }
        }
    }
#endif
