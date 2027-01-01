#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Interface
    import Source
    import Sync
    import Sync_Test_Support
    import Testing
    import Text

    extension Allocations {
        struct Ended: Swift.Clock {
            typealias Instant = ContinuousClock.Instant

            var now: Instant { ContinuousClock().now }

            var minimumResolution: Duration { .zero }

            func sleep(until _: Instant, tolerance _: Duration?) async throws { throw CancellationError() }
        }

        static let ada = Sync.User(name: "ada")

        static func exchange() -> Sync.Exchange {
            Sync.Exchange(
                user: { _ throws(Sync.Unavailable) in Self.ada },
                begin: { _ throws(Sync.Unavailable) in },
                settle: { _ throws(Sync.Unavailable) in },
                forget: { _ throws(Sync.Unavailable) in }
            )
        }

        static func binding(of name: String) -> Sync.Binding {
            let bound = Sync.Binding.Bound(user: Sync.User(name: name), isJoined: true)
            return Sync.Binding(
                current: { _ throws(Sync.Unavailable) in bound },
                bind: { _ throws(Sync.Unavailable) in bound },
                rebind: { _ throws(Sync.Unavailable) in },
                join: { _ throws(Sync.Unavailable) in }
            )
        }

        static func keeper(bound name: String = "ada") -> Sync.Session.Keeper {
            Sync.Session.Keeper(exchange(), binding: binding(of: name), changes: { AsyncStream { $0.finish() } }, clock: Ended())
        }

        static func unimplemented() -> Interface.Unimplemented.Error {
            Interface.Unimplemented.Error(
                interface: "Sharing",
                operation: "share",
                location: Source.Location(fileID: "Sync", position: Text.Location(line: 1, column: 1))
            )
        }

        // CEILING: The actor is one object.
        @Test
        func `Sync.Session.Keeper.init(_:binding:changes:pause:clock:) keeps what it is given`() {
            let exchange = Self.exchange()
            let binding = Self.binding(of: "ada")
            let changes: @Sendable () -> AsyncStream<Void> = { AsyncStream { $0.finish() } }
            Self.record("Sync.Session.Keeper.init(_:binding:changes:pause:clock:)", expected: 1) {
                Benchmark.consume(Sync.Session.Keeper(exchange, binding: binding, changes: changes, clock: Ended()))
            }
        }

        @Test
        func `Sync.Session.Keeper.session wraps the keeper`() {
            let keeper = Self.keeper()
            Self.record("Sync.Session.Keeper.session", expected: 0) {
                Benchmark.consume(keeper.session)
            }
        }

        @Test
        func `Sync.Session.Keeper.state of a keeper that has not started`() {
            let keeper = Self.keeper()
            Self.record("Sync.Session.Keeper.state", expected: 0) {
                Benchmark.consume(await keeper.state)
            }
        }

        // CEILING: The stream, its storage and the closure that forgets the listener are each made for this one listener.
        @Test
        func `Sync.Session.Keeper.states gives a stream of the state`() {
            let keeper = Self.keeper()
            Self.record("Sync.Session.Keeper.states", expected: 9) {
                Benchmark.consume(await keeper.states)
            }
        }

        // CEILING: The task that waits for the actor and the exchange allocates once.
        @Test
        func `Sync.Session.Keeper.start() of a store bound and joined`() {
            let keeper = Self.keeper()
            Self.record("Sync.Session.Keeper.start()", expected: 1) {
                Benchmark.consume(await keeper.start())
            }
        }

        @Test
        func `Sync.Session.Keeper.move(before:) of a store bound to another account`() {
            let keeper = Self.keeper(bound: "ben")
            Self.record("Sync.Session.Keeper.move(before:)", expected: 0) {
                do { try await keeper.move(before: { () async throws(Sync.Unavailable) in }) } catch {}
            }
        }

        // CEILING: The stream of changes, the task group, its two tasks and the sleep that a failed try can cut short are each made for this one following.
        @Test
        func `Sync.Session.Keeper.follow() until the clock ends`() {
            let keeper = Self.keeper()
            Self.record("Sync.Session.Keeper.follow()", expected: 24) {
                await keeper.follow()
            }
        }

        // CEILING: The refusal carries the reason as text, written for this one error.
        @Test
        func `Sync.Sharing.Refusal.unimplemented(_:) keeps the reason`() {
            let error = Self.unimplemented()
            Self.record("Sync.Sharing.Refusal.unimplemented(_:)", expected: 1) {
                Benchmark.consume(Sync.Sharing.Refusal.unimplemented(error))
            }
        }

        // CEILING: The reason is text written for this one error.
        @Test
        func `Sync.Unavailable.unimplemented(_:) writes the reason`() {
            let error = Self.unimplemented()
            Self.record("Sync.Unavailable.unimplemented(_:)", expected: 1) {
                Benchmark.consume(Sync.Unavailable.unimplemented(error))
            }
        }

        // CEILING: The sharing it returns holds three closures, each with what it captures.
        @Test
        func `Sync.Sharing.obeying(_:record:) wraps the sharing it is given`() {
            let sharing = Sync.Service().sharing(for: "ada")
            let rules = Sync.Laws.rules
            Self.record("Sync.Sharing.obeying(_:record:)", expected: 3) {
                Benchmark.consume(sharing.obeying(rules, record: { _ in nil }))
            }
        }
    }
#endif
