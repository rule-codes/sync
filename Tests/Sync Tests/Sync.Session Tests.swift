import Clock_Concurrency
import Sync
import Sync_Test_Support
import Testing

private actor Desk {
    var user: Sync.User?
    var bound: Sync.Binding.Bound?
    var calls: [String] = []
    var unreachable = false
    private var gate: (open: AsyncStream<Void>, reached: AsyncStream<Void>.Continuation)?

    init(user: Sync.User?, bound: Sync.Binding.Bound? = nil) {
        self.user = user
        self.bound = bound
    }

    func sign(_ user: Sync.User?) { self.user = user }

    func lose(_ unreachable: Bool) { self.unreachable = unreachable }

    func hold(until open: AsyncStream<Void>, reached: AsyncStream<Void>.Continuation) { gate = (open, reached) }

    func asked() async throws(Sync.Unavailable) -> Sync.User? {
        calls.append("user")
        if let gate {
            self.gate = nil
            gate.reached.yield()
            for await _ in gate.open { break }
        }
        guard !unreachable else { throw Sync.Unavailable(reason: "offline") }
        return user
    }

    func note(_ call: String) { calls.append(call) }

    func bind(_ user: Sync.User) -> Sync.Binding.Bound {
        let bound = bound ?? Sync.Binding.Bound(user: user, isJoined: false)
        self.bound = bound
        return bound
    }

    func rebind(_ user: Sync.User) { bound = Sync.Binding.Bound(user: user, isJoined: false) }

    func join() { bound = bound.map { Sync.Binding.Bound(user: $0.user, isJoined: true) } }

    nonisolated var exchange: Sync.Exchange {
        Sync.Exchange(
            user: { _ throws(Sync.Unavailable) in try await self.asked() },
            begin: { input throws(Sync.Unavailable) in await self.note("begin \(input.user.name)") },
            settle: { _ throws(Sync.Unavailable) in await self.note("settle") },
            forget: { _ throws(Sync.Unavailable) in await self.note("forget") }
        )
    }

    nonisolated var binding: Sync.Binding {
        Sync.Binding(
            current: { _ throws(Sync.Unavailable) in await self.bound },
            bind: { input throws(Sync.Unavailable) in await self.bind(input.user) },
            rebind: { input throws(Sync.Unavailable) in await self.rebind(input.user) },
            join: { _ throws(Sync.Unavailable) in await self.join() }
        )
    }

    nonisolated func keeper(
        changes: AsyncStream<Void> = AsyncStream { $0.finish() },
        pause: Duration = .seconds(300),
        clock: some Swift::Clock<Duration> = Clock.Test()
    ) -> Sync.Session.Keeper {
        Sync.Session.Keeper(exchange, binding: binding, changes: { changes }, pause: pause, clock: clock)
    }
}

private struct Stopped: Swift::Clock {
    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    }

    var now: Instant { Instant(offset: .zero) }
    var minimumResolution: Duration { .zero }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        throw CancellationError()
    }
}

@Suite struct `Sync.Session Tests` {
    static let ada = Sync.User(name: "ada")
    static let ben = Sync.User(name: "ben")

    @Test func `a desk's binding, exchange and session keep their laws`() async throws {
        let desk = Desk(user: Self.ada)
        #expect(try await Sync.Laws.binds(desk.binding, to: Self.ada, then: Self.ben))
        #expect(try await Sync.Laws.signs(desk.exchange))
        let nobody = Desk(user: nil)
        #expect(try await Sync.Laws.signs(nobody.exchange))
        let signed = Desk(user: Self.ada)
        #expect(await Sync.Laws.tells(signed.keeper().session))
        #expect(await Sync.Laws.tells(nobody.keeper().session))
        let foreign = Desk(user: Self.ben, bound: .init(user: Self.ada, isJoined: true))
        #expect(await Sync.Laws.tells(foreign.keeper().session))
    }

    @Test func `the first start binds the store to who is signed in and exchanges everything once`() async throws {
        let desk = Desk(user: Self.ada)
        let keeper = desk.keeper()
        #expect(await keeper.start())
        #expect(await keeper.start())
        #expect(await desk.bound == .init(user: Self.ada, isJoined: true))
        #expect(await desk.calls == ["user", "begin ada", "settle", "user", "begin ada"])
        #expect(await keeper.session.current() == .syncing)
        #expect(await keeper.session.reason() == nil)
    }

    @Test func `another account is refused before anything is exchanged`() async throws {
        let desk = Desk(user: Self.ben, bound: .init(user: Self.ada, isJoined: true))
        let keeper = desk.keeper()
        await keeper.start()
        #expect(await desk.calls == ["user"])
        #expect(await desk.bound?.user == Self.ada)
        #expect(await keeper.state == .foreign(Self.ben))
        #expect(await keeper.failure == .foreign(Self.ben))
    }

    @Test func `nobody signed in and a service out of reach are told apart`() async throws {
        let desk = Desk(user: nil)
        let keeper = desk.keeper()
        await keeper.start()
        #expect(await keeper.state == .absent)
        await desk.sign(Self.ada)
        await keeper.start()
        await desk.lose(true)
        await keeper.start()
        #expect(await keeper.state == .syncing)
        #expect(await keeper.failure == .unavailable(Sync.Unavailable(reason: "offline")))
    }

    @Test func `a start asked for during another runs after it, and says it did not run`() async throws {
        let desk = Desk(user: Self.ada, bound: .init(user: Self.ada, isJoined: true))
        let keeper = desk.keeper()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let (reached, reach) = AsyncStream<Void>.makeStream()
        await desk.hold(until: gate, reached: reach)
        let first = Task { await keeper.start() }
        for await _ in reached { break }
        #expect(await keeper.start() == false)
        open.yield()
        #expect(await first.value)
        #expect(await desk.calls == ["user", "begin ada", "user", "begin ada"])
    }

    @Test func `following starts again on a change of account and after each pause`() async throws {
        let desk = Desk(user: nil)
        let (changes, change) = AsyncStream<Void>.makeStream()
        let clock = Clock.Test()
        let origin = clock.now
        let keeper = desk.keeper(changes: changes, clock: clock)
        var states = await keeper.states.makeAsyncIterator()
        #expect(await states.next() == .waiting)
        let following = Task { await keeper.follow() }
        #expect(await states.next() == .absent)
        await desk.sign(Self.ada)
        change.yield()
        #expect(await states.next() == .syncing)
        await desk.sign(Self.ben)
        try await clock.asleep(until: origin.advanced(by: .seconds(300)))
        await clock.advance(by: .seconds(300))
        #expect(await states.next() == .foreign(Self.ben))
        following.cancel()
        await following.value
    }

    @Test func `a failed sync is tried again after a pause that doubles up to the usual one`() async throws {
        let desk = Desk(user: Self.ada, bound: .init(user: Self.ada, isJoined: true))
        await desk.lose(true)
        let clock = Clock.Test()
        let origin = clock.now
        let keeper = desk.keeper(pause: .seconds(4), clock: clock)
        let following = Task { await keeper.follow() }
        var tries = 0
        for due in [1, 3, 7, 11] {
            let deadline = origin.advanced(by: .seconds(due))
            try await clock.asleep(until: deadline)
            tries += 1
            #expect(await desk.calls.count == tries)
            if due < 11 { await clock.advance(to: deadline) }
        }
        await desk.lose(false)
        await clock.advance(to: origin.advanced(by: .seconds(11)))
        try await clock.asleep(until: origin.advanced(by: .seconds(15)))
        #expect(await keeper.failure == nil)
        await desk.lose(true)
        await clock.advance(to: origin.advanced(by: .seconds(15)))
        try await clock.asleep(until: origin.advanced(by: .seconds(16)))
        following.cancel()
        await following.value
    }

    @Test func `a change that cannot be synced brings the next try forward`() async throws {
        let desk = Desk(user: Self.ada, bound: .init(user: Self.ada, isJoined: true))
        let (changes, change) = AsyncStream<Void>.makeStream()
        let clock = Clock.Test()
        let origin = clock.now
        let keeper = desk.keeper(changes: changes, clock: clock)
        let following = Task { await keeper.follow() }
        try await clock.asleep(until: origin.advanced(by: .seconds(300)))
        await desk.lose(true)
        change.yield()
        try await clock.asleep(until: origin.advanced(by: .seconds(1)))
        #expect(await keeper.failure == .unavailable(Sync.Unavailable(reason: "offline")))
        following.cancel()
        await following.value
    }

    @Test func `following ends when the clock can no longer sleep`() async throws {
        let desk = Desk(user: Self.ada, bound: .init(user: Self.ada, isJoined: true))
        await desk.keeper(clock: Stopped()).follow()
        #expect(await desk.calls == ["user", "begin ada"])
    }

    @Test func `the session starts and follows through its keeper`() async throws {
        let desk = Desk(user: Self.ada, bound: .init(user: Self.ada, isJoined: true))
        let session = desk.keeper().session
        #expect(await session.start())
        #expect(await session.current() == .syncing)
        let following = Task { await session.follow() }
        following.cancel()
        await following.value
        #expect(await desk.calls == ["user", "begin ada", "user", "begin ada"])
    }

    @Test func `a listener that stops listening leaves the others hearing`() async throws {
        let desk = Desk(user: Self.ada, bound: .init(user: Self.ada, isJoined: true))
        let keeper = desk.keeper()
        let left = await keeper.states
        let leaving = Task { for await _ in left {} }
        var kept = await keeper.states.makeAsyncIterator()
        #expect(await kept.next() == .waiting)
        leaving.cancel()
        await leaving.value
        await keeper.start()
        #expect(await kept.next() == .syncing)
    }

    @Test func `a move copies first, then forgets the old account and binds the new one`() async throws {
        let desk = Desk(user: Self.ben, bound: .init(user: Self.ada, isJoined: true))
        let keeper = desk.keeper()
        try await keeper.move { await desk.note("copy") }
        #expect(await desk.calls == ["user", "copy", "forget"])
        #expect(await desk.bound == .init(user: Self.ben, isJoined: false))
        await keeper.start()
        #expect(await desk.bound?.isJoined == true)
        #expect(await keeper.state == .syncing)
    }

    @Test func `a move whose copy fails leaves the store with its account`() async throws {
        let desk = Desk(user: Self.ben, bound: .init(user: Self.ada, isJoined: true))
        let keeper = desk.keeper()
        await #expect(throws: Sync.Session.Move.refused(Sync.Unavailable(reason: "full"))) {
            try await keeper.move { () throws(Sync.Unavailable) in throw Sync.Unavailable(reason: "full") }
        }
        #expect(await desk.calls == ["user"])
        #expect(await desk.bound == .init(user: Self.ada, isJoined: true))
    }
}
