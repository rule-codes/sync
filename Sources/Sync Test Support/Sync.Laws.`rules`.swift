public import Sync
import Time

extension Sync.Laws {
    public static let rules: Sync.Rules = {
        do throws(Sync.Rules.Cycle) {
            return try Sync.Rules(
                home: Sync.Zone(name: "home"),
                parents: ["item": "list", "note": "list", "part": "item", "tag": "list"],
                privates: ["note"],
                detached: ["tag"]
            )
        } catch {
            preconditionFailure()
        }
    }()

    public static func violation(_ law: Law, on subject: @Sendable (Sync.Rules) async throws(Sync.Unavailable) -> Subject) async -> Violation? {
        do throws(Violation) {
            let service = Sync.Service()
            func device(_ account: String) async throws(Violation) -> Party {
                do throws(Sync.Unavailable) {
                    return Party(law: law, subject: try await subject(rules), service: service, account: account)
                } catch {
                    throw Violation(law, found: error.reason)
                }
            }
            try await check(law, [device("ada"), device("ada"), device("ben")], service)
            return nil
        } catch {
            return error
        }
    }

    static func moment(_ second: Int64) -> Time.Instant { Time.Instant(secondsSinceUnixEpoch: second) }

    static func check(_ law: Law, _ devices: [Party], _ service: Sync.Service) async throws(Violation) {
        let (one, two, ben) = (devices[0], devices[1], devices[2])
        switch law {
        case .edits: try await edits(one, two)
        case .newest: try await newest(one, two)
        case .cleared: try await cleared(one, two)
        case .sending: try await sending(one)
        case .batch: try await batch(one)
        case .orphan: try await orphan(one)
        case .missing: try await missing(one)
        case .deletion: try await deletion(one, two)
        case .gone: try await gone(one, two)
        case .again: try await again(one, two)
        case .asset: try await asset(one)
        case .place: try await place(one, two)
        case .shared: try await shared(one, ben)
        case .readers: try await readers(one, ben)
        case .revoked: try await revoked(one, ben)
        case .leaving: try await leaving(one, ben)
        case .crossing: try await crossing(one, two, ben)
        case .privacy: try await privacy(one, ben)
        case .losses: try await losses(one)
        case .account: try await account(one)
        case .position: try await position(one)
        }
    }
}
