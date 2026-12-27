import Byte
import Clock_Concurrency
import IETF_RFC_4954
import IETF_RFC_5321
import Random
import Stream

extension SMTP {
    actor Session<
        Reader: Stream.Reader & Sendable & ~Copyable,
        Writer: Stream.Writer & Sendable & ~Copyable,
        Time: Clock.`Protocol`<Duration>
    > where Reader.End == Void, Writer.End == Void {
        var wire: SMTP.Wire<Reader, Writer, Time>?

        var isOver = false

        let offer: IETF.RFC.`5321`.Extension.Offer?

        let isEncrypted: Bool

        let policy: SMTP.Policy

        init(
            _ wire: consuming SMTP.Wire<Reader, Writer, Time>,
            offer: IETF.RFC.`5321`.Extension.Offer?,
            isEncrypted: Bool,
            policy: SMTP.Policy
        ) {
            self.wire = consume wire
            self.offer = offer
            self.isEncrypted = isEncrypted
            self.policy = policy
        }
    }
}

extension SMTP.Session where Reader: ~Copyable, Writer: ~Copyable {
    func authenticate(_ credential: SMTP.Credential) async throws(SMTP.Error) {
        guard isEncrypted || policy.exposure == .anywhere else { throw .unencrypted }
        let offered = offer.flatMap(IETF.RFC.`4954`.Mechanism.offered(by:)) ?? []
        let names = offered.reduce(into: [:]) { $0[$1.name] = $1 }
        for mechanism in policy.mechanisms {
            guard let method = credential.method(by: mechanism), let name = names[mechanism.name] else { continue }
            let random = policy.random
            return try await withWire { wire throws(SMTP.Error) in
                try await wire.authenticate(by: method, named: name, random: random)
            }
        }
        throw .mechanism(offered)
    }

    func send(_ letter: SMTP.Letter) async throws(SMTP.Error) -> SMTP.Receipt {
        let offer = offer
        return try await withWire { wire throws(SMTP.Error) in try await wire.deliver(letter, offer: offer) }
    }

    func quit() async {
        isOver = true
        guard var wire = wire.take() else { return }
        do throws(SMTP.Error) {
            _ = try await wire.ask(SMTP.Wire<Reader, Writer, Time>.line(.quit))
        } catch {}
        await wire.close()
    }

    private func withWire<Value: Sendable>(
        _ work: (inout SMTP.Wire<Reader, Writer, Time>) async throws(SMTP.Error) -> Value
    ) async throws(SMTP.Error) -> Value {
        guard !isOver else { throw .lost(.closed) }
        guard var wire = wire.take() else { throw .busy }
        let result: Result<Value, SMTP.Error>
        do throws(SMTP.Error) { result = .success(try await work(&wire)) } catch { result = .failure(error) }
        if wire.isOpen, !isOver {
            self.wire = consume wire
        } else {
            isOver = true
            await wire.close()
        }
        switch result {
        case .success(let value): return value
        case .failure(let error): throw error
        }
    }
}
