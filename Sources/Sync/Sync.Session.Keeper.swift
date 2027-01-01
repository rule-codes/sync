extension Sync.Session {
    public actor Keeper {
        private let exchange: Sync.Exchange
        private let binding: Sync.Binding
        private let changes: @Sendable () -> AsyncStream<Void>
        private let pause: Duration
        private let clock: any Clock<Duration>
        private var turn = Turn.idle
        private var retry: Duration?
        private var nap: Task<Void, any Swift.Error>?
        private var listeners: [Int: AsyncStream<State>.Continuation] = [:]
        private var count = 0

        public private(set) var failure: Failure?
        public private(set) var state = State.waiting {
            didSet {
                guard state != oldValue else { return }
                for listener in listeners.values { listener.yield(state) }
            }
        }

        public init(
            _ exchange: Sync.Exchange,
            binding: Sync.Binding,
            changes: @escaping @Sendable () -> AsyncStream<Void>,
            pause: Duration = .seconds(300),
            clock: some Clock<Duration> = ContinuousClock()
        ) {
            self.exchange = exchange
            self.binding = binding
            self.changes = changes
            self.pause = pause
            self.clock = clock
        }
    }
}

extension Sync.Session.Keeper {
    nonisolated public var session: Sync.Session {
        Sync.Session(
            start: { _ in await self.start() },
            follow: { _ in await self.follow() },
            current: { _ in await self.state },
            reason: { _ in await self.failure }
        )
    }

    public var states: AsyncStream<Sync.Session.State> {
        let (stream, listener) = AsyncStream.makeStream(of: Sync.Session.State.self, bufferingPolicy: .bufferingNewest(1))
        count += 1
        let number = count
        listeners[number] = listener
        listener.onTermination = { [weak self] _ in Task { await self?.forget(number) } }
        listener.yield(state)
        return stream
    }

    private func forget(_ listener: Int) { listeners[listener] = nil }

    @discardableResult
    public func start() async -> Bool {
        guard case .idle = turn else {
            turn = .again
            return false
        }
        repeat {
            turn = .running
            do throws(Sync.Session.Failure) {
                try await run()
                failure = nil
                retry = nil
            } catch {
                stand(error)
            }
        } while turn.isAgain
        turn = .idle
        return true
    }

    private func run() async throws(Sync.Session.Failure) {
        guard let user = try await asking({ () throws(Sync.Unavailable) in try await exchange.user() }) else { throw .absent }
        let bound = try await asking { () throws(Sync.Unavailable) in try await binding.bind(user) }
        guard bound.user == user else { throw .foreign(user) }
        try await asking { () throws(Sync.Unavailable) in try await exchange.begin(user) }
        state = .syncing
        guard !bound.isJoined else { return }
        try await asking { () throws(Sync.Unavailable) in
            try await exchange.settle()
            try await binding.join()
        }
    }

    private func stand(_ failure: Sync.Session.Failure) {
        self.failure = failure
        switch failure {
        case .absent:
            state = .absent
            retry = nil

        case .foreign(let user):
            state = .foreign(user)
            retry = nil

        case .unavailable:
            retry = min(retry.map { $0 * 2 } ?? .seconds(1), pause)
            nap?.cancel()

        case .busy:
            break
        }
    }

    private func asking<Value: Sendable>(_ body: () async throws(Sync.Unavailable) -> Value) async throws(Sync.Session.Failure) -> Value {
        do throws(Sync.Unavailable) {
            return try await body()
        } catch {
            throw .unavailable(error)
        }
    }
}

extension Sync.Session.Keeper {
    public func move<Refusal: Swift.Error>(
        before: @Sendable () async throws(Refusal) -> Void
    ) async throws(Sync.Session.Move<Refusal>) {
        guard case .idle = turn else { throw .session(.busy) }
        turn = .running
        defer { turn = .idle }
        let user: Sync.User
        do throws(Sync.Session.Failure) {
            guard let signedIn = try await asking({ () throws(Sync.Unavailable) in try await exchange.user() }) else { throw .absent }
            let bound = try await asking { () throws(Sync.Unavailable) in try await binding.current() }
            guard let bound, bound.user != signedIn else { return }
            user = signedIn
        } catch {
            throw .session(error)
        }
        do throws(Refusal) { try await before() } catch { throw .refused(error) }
        do throws(Sync.Session.Failure) {
            try await asking { () throws(Sync.Unavailable) in
                try await exchange.forget()
                try await binding.rebind(user)
            }
        } catch {
            throw .session(error)
        }
        failure = nil
        retry = nil
        state = .waiting
    }
}

extension Sync.Session.Keeper {
    public func follow() async {
        let changes = changes()
        await start()
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await _ in changes { await self.start() }
            }
            group.addTask { await self.repeating() }
        }
    }

    private func repeating() async {
        while !Task.isCancelled {
            let nap = Task { [clock, delay = retry ?? pause] in try await clock.sleep(for: delay) }
            self.nap = nap
            let slept = await withTaskCancellationHandler {
                await nap.result
            } onCancel: {
                nap.cancel()
            }
            switch slept {
            case .success:
                await start()

            case .failure:
                guard nap.isCancelled else { return }
            }
        }
    }
}
