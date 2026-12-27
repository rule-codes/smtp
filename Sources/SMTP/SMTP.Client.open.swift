public import Clock_Concurrency
public import IETF_RFC_5321
import IETF_RFC_9525
internal import Kernel
public import Random
public import Stream
import TLS

extension SMTP.Client {
    public static func open<Reader: Stream.Reader & Sendable & ~Copyable, Writer: Stream.Writer & Sendable & ~Copyable>(
        over stream: consuming Stream.Duplex<Reader, Writer>,
        as host: IETF.RFC.`5321`.Host,
        security: SMTP.Security,
        exposure: SMTP.Exposure = .encrypted,
        by mechanisms: [SMTP.Mechanism] = SMTP.Mechanism.allCases,
        random: some Random.Generator = Random.System(),
        clock: some Clock.`Protocol`<Duration> = ContinuousClock(),
        limit: @escaping @Sendable (IETF.RFC.`5321`.Timeout) -> Duration = { $0.duration }
    ) async throws(SMTP.Error) -> Self
    where Reader.End == Void, Writer.End == Void, Reader.Failure == Writer.Failure {
        let limits = SMTP.Limits(clock: clock, duration: limit)
        let policy = SMTP.Policy(exposure: exposure, mechanisms: mechanisms, random: random)
        switch security {
        case .immediate(let tls, let reference):
            let secured = try await limits.secure(stream, by: tls, to: reference)
            return try await start(SMTP.Wire(secured, limits: limits), as: host, policy: policy, isGreeted: false)

        case .none:
            var wire = SMTP.Wire(stream, limits: limits)
            let offer: IETF.RFC.`5321`.Extension.Offer?
            do throws(SMTP.Error) { offer = try await wire.greet(as: host) } catch {
                await wire.close()
                throw error
            }
            return Self(SMTP.Session(wire, offer: offer, isEncrypted: false, policy: policy))

        case .demanded(let tls, let reference), .offered(let tls, let reference):
            let isDemanded = if case .demanded = security { true } else { false }
            var wire = SMTP.Wire(stream, limits: limits)
            let offer: IETF.RFC.`5321`.Extension.Offer?
            let isReady: Bool
            do throws(SMTP.Error) {
                offer = try await wire.greet(as: host)
                isReady = try await wire.isReady(offer, isDemanded: isDemanded)
            } catch {
                await wire.close()
                throw error
            }
            guard isReady else { return Self(SMTP.Session(wire, offer: offer, isEncrypted: false, policy: policy)) }
            let secured = try await limits.secure(wire.surrender(), by: tls, to: reference)
            return try await start(SMTP.Wire(secured, limits: limits), as: host, policy: policy, isGreeted: true)
        }
    }

    private static func start<Reader: ~Copyable, Writer: ~Copyable, Time>(
        _ wire: consuming SMTP.Wire<Reader, Writer, Time>,
        as host: IETF.RFC.`5321`.Host,
        policy: SMTP.Policy,
        isGreeted: Bool
    ) async throws(SMTP.Error) -> Self {
        var wire = wire
        let offer: IETF.RFC.`5321`.Extension.Offer?
        do throws(SMTP.Error) {
            offer = isGreeted ? try await wire.hello(as: host) : try await wire.greet(as: host)
        } catch {
            await wire.close()
            throw error
        }
        return Self(SMTP.Session(wire, offer: offer, isEncrypted: true, policy: policy))
    }

    private init<Reader: ~Copyable, Writer: ~Copyable, Time>(_ session: SMTP.Session<Reader, Writer, Time>) {
        self.init(
            authenticate: { input throws(SMTP.Error) in try await session.authenticate(input.credential) },
            send: { input throws(SMTP.Error) in try await session.send(input.letter) },
            quit: { _ in await session.quit() }
        )
    }
}
