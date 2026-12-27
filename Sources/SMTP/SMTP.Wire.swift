import Byte
import Clock_Concurrency
import IETF_RFC_5321
import Stream

extension SMTP {
    struct Wire<
        Reader: Stream.Reader & Sendable & ~Copyable,
        Writer: Stream.Writer & Sendable & ~Copyable,
        Time: Clock.`Protocol`<Duration>
    >: ~Copyable, Sendable where Reader.End == Void, Writer.End == Void {
        var replies: Stream.Messages<Reader, SMTP.Replies>

        var writer: Writer

        let limits: SMTP.Limits<Time>

        var isOpen = true

        init(_ stream: consuming Stream.Duplex<Reader, Writer>, limits: SMTP.Limits<Time>) {
            self.replies = Stream.Messages(stream.reader, SMTP.Replies(), limit: SMTP.Replies.limit)
            self.writer = stream.writer
            self.limits = limits
        }
    }
}

extension SMTP.Wire where Reader: ~Copyable, Writer: ~Copyable {
    var isDrained: Bool {
        replies.buffered == .zero && replies.decoder.replies.isEmpty
    }

    consuming func surrender() -> Stream.Duplex<Stream.Prefixed<Reader>, Writer> {
        Stream.Duplex(reader: replies.surrender(), writer: writer)
    }

    consuming func close() async {
        await surrender().close()
    }
}

extension SMTP.Wire where Reader: ~Copyable, Writer: ~Copyable {
    mutating func transmit(
        _ bytes: [Byte],
        within timeout: IETF.RFC.`5321`.Timeout = .command
    ) async throws(SMTP.Error) {
        do throws(Clock.Interruption<Writer.Failure>) {
            try await limits.clock.within(limits.deadline(timeout)) { () async throws(Writer.Failure) in
                try await writer.write(bytes.span)
            }
        } catch {
            isOpen = false
            switch error {
            case .expired: throw .lost(.expired(timeout))
            case .failed(let failure): throw .lost(Task.isCancelled ? .cancelled : .broken("\(failure)"))
            }
        }
    }

    mutating func reply(within timeout: IETF.RFC.`5321`.Timeout = .command) async throws(SMTP.Error) -> IETF.RFC.`5321`.Reply {
        typealias Failure = Stream.Messages<Reader, SMTP.Replies>.Failure
        let reply: IETF.RFC.`5321`.Reply?
        do throws(Clock.Interruption<Failure>) {
            reply = try await limits.clock.within(limits.deadline(timeout)) { () async throws(Failure) in
                try await replies.next()
            }
        } catch {
            isOpen = false
            switch error {
            case .expired: throw .lost(.expired(timeout))
            case .failed(.below(let failure)): throw .lost(Task.isCancelled ? .cancelled : .broken("\(failure)"))
            case .failed(.message(let failure)): throw .malformed(failure)
            case .failed(.limit): throw .endless
            case .failed(.overrun): throw .lost(.broken("a reply was read past its end"))
            }
        }
        guard let reply else {
            isOpen = false
            throw .lost(.closed)
        }
        if reply.code == .unavailable { isOpen = false }
        return reply
    }

    mutating func ask(
        _ line: [Byte],
        within timeout: IETF.RFC.`5321`.Timeout = .command
    ) async throws(SMTP.Error) -> IETF.RFC.`5321`.Reply {
        try await transmit(line, within: timeout)
        return try await reply(within: timeout)
    }

    mutating func judge(_ reply: IETF.RFC.`5321`.Reply, at step: SMTP.Step) -> SMTP.Error {
        switch reply.code.class {
        case .transientNegative, .permanentNegative:
            return .refused(step, reply)

        case .positiveCompletion, .positiveIntermediate:
            isOpen = false
            return .unexpected(reply)
        }
    }

    static func line(_ command: IETF.RFC.`5321`.Command) throws(SMTP.Error) -> [Byte] {
        do throws(IETF.RFC.`5321`.Command.Error) {
            return try [Byte](command)
        } catch {
            throw .command(error)
        }
    }
}

extension SMTP.Wire where Reader: ~Copyable, Writer: ~Copyable {
    mutating func greet(as host: IETF.RFC.`5321`.Host) async throws(SMTP.Error) -> IETF.RFC.`5321`.Extension.Offer? {
        let greeting = try await reply(within: .greeting)
        guard greeting.code.class == .positiveCompletion else { throw judge(greeting, at: .greeting) }
        return try await hello(as: host)
    }

    mutating func hello(as host: IETF.RFC.`5321`.Host) async throws(SMTP.Error) -> IETF.RFC.`5321`.Extension.Offer? {
        let answer = try await ask(Self.line(.ehlo(host)))
        if let offer = IETF.RFC.`5321`.Extension.Offer(answer) { return offer }
        guard answer.code.class == .permanentNegative, case .domain(let domain) = host else { throw judge(answer, at: .hello) }
        let plain = try await ask(Self.line(.helo(domain)))
        guard plain.code.class == .positiveCompletion else { throw judge(plain, at: .hello) }
        return nil
    }

    mutating func isReady(
        _ offer: IETF.RFC.`5321`.Extension.Offer?,
        isDemanded: Bool
    ) async throws(SMTP.Error) -> Bool {
        guard offer?["STARTTLS"] != nil else {
            guard !isDemanded else { throw .unencryptable }
            return false
        }
        let reply = try await ask([Byte](utf8: "STARTTLS\r\n"))
        guard reply.code == .ready else {
            let error = judge(reply, at: .upgrade)
            guard isOpen, !isDemanded else { throw error }
            return false
        }
        guard isDrained else {
            isOpen = false
            throw .injected
        }
        return true
    }
}
