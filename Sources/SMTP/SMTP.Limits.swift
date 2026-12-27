import Clock_Concurrency
import IETF_RFC_5321
import IETF_RFC_9525
import Stream
import TLS

extension SMTP {
    struct Limits<Time: Clock.`Protocol`<Duration>>: Sendable {
        let clock: Time

        let duration: @Sendable (IETF.RFC.`5321`.Timeout) -> Duration
    }
}

extension SMTP.Limits {
    private static var longest: Duration { .seconds(3_153_600_000) }

    func deadline(_ timeout: IETF.RFC.`5321`.Timeout) -> Clock.Deadline<Time.Instant> {
        let limit = duration(timeout)
        guard limit < Self.longest else { return .never }
        return .at(clock.now.advanced(by: max(limit, .zero)))
    }

    func secure<Reader: Stream.Reader & Sendable & ~Copyable, Writer: Stream.Writer & Sendable & ~Copyable>(
        _ stream: consuming Stream.Duplex<Reader, Writer>,
        by client: TLS.Client,
        to reference: IETF.RFC.`9525`.Reference
    ) async throws(SMTP.Error) -> Stream.Duplex<TLS.Reader<Reader>, TLS.Writer<Writer>>
    where Reader.End == Void, Writer.End == Void, Reader.Failure == Writer.Failure {
        var client = client
        client.protocols = []
        var below: Stream.Duplex<Reader, Writer>? = consume stream
        do throws(Clock.Interruption<TLS.Failure<Reader.Failure>>) {
            let connection = try await clock.within(deadline(.command)) { () async throws(TLS.Failure<Reader.Failure>) in
                guard let below = below.take() else { throw .right(.cut) }
                return try await client.connect(below, to: reference)
            }
            return connection.stream
        } catch {
            switch error {
            case .expired: throw .lost(.expired(.command))
            case .failed(.left(let failure)): throw .lost(Task.isCancelled ? .cancelled : .broken("\(failure)"))
            case .failed(.right(let failure)): throw .tls(failure)
            }
        }
    }
}
