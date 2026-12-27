import Byte
import Cardinal
import IETF_RFC_5321
import Stream

extension SMTP.Wire where Reader: ~Copyable, Writer: ~Copyable {
    mutating func deliver(
        _ letter: SMTP.Letter,
        offer: IETF.RFC.`5321`.Extension.Offer?
    ) async throws(SMTP.Error) -> SMTP.Receipt {
        let envelope = letter.envelope
        var declared = try Self.parameters(of: letter.content, offer: offer)
        let keywords = Set(declared.map(\.keyword))
        declared += envelope.parameters.filter { !keywords.contains($0.keyword) }
        let sender = try Self.line(.mail(from: envelope.reversePath, declared))
        var lines: [[Byte]] = []
        lines.reserveCapacity(envelope.recipients.count)
        for recipient in envelope.recipients {
            lines.append(try Self.line(.rcpt(to: recipient.path, recipient.parameters)))
        }

        let opened = try await ask(sender, within: .mail)
        guard opened.code.class == .positiveCompletion else { throw judge(opened, at: .sender) }
        var recipients: [SMTP.Recipient] = []
        recipients.reserveCapacity(lines.count)
        for (path, line) in zip(envelope.forwardPaths, lines) {
            let reply = try await ask(line, within: .recipient)
            guard isOpen else { throw .refused(.recipient, reply) }
            guard reply.code.class != .positiveIntermediate else { throw judge(reply, at: .recipient) }
            recipients.append(SMTP.Recipient(path, reply))
        }
        guard recipients.contains(where: \.isAccepted) else {
            await reset()
            throw .undeliverable(recipients)
        }
        let start = try await ask(Self.line(.data), within: .dataInitiation)
        guard start.code == .startInput else {
            let error = judge(start, at: .content)
            await reset()
            throw error
        }
        let isEightBitOffered = offer?["8BITMIME"] != nil
        let reply = try await transfer(letter.content, allowsEightBit: isEightBitOffered)
        return SMTP.Receipt(recipients: recipients, reply: reply)
    }

    private static func parameters(
        of content: SMTP.Content,
        offer: IETF.RFC.`5321`.Extension.Offer?
    ) throws(SMTP.Error) -> [IETF.RFC.`5321`.Parameter] {
        var parameters: [IETF.RFC.`5321`.Parameter] = []
        if let size = content.size, let limit = offer?["SIZE"] {
            if let maximum = limit.parameters.first.flatMap({ UInt($0) }).map(Cardinal.init), maximum > .zero, size > maximum {
                throw .oversized(limit: maximum)
            }
            parameters.append(try parameter("SIZE=\(UInt(size))"))
        }
        if offer?["8BITMIME"] != nil { parameters.append(try parameter("BODY=8BITMIME")) }
        return parameters
    }

    private static func parameter(_ text: String) throws(SMTP.Error) -> IETF.RFC.`5321`.Parameter {
        do throws(IETF.RFC.`5321`.Parameter.Error) {
            return try IETF.RFC.`5321`.Parameter(ascii: [Byte](utf8: text))
        } catch {
            throw .command(.invalidParameter(error))
        }
    }

    private mutating func reset() async {
        guard isOpen else { return }
        do throws(SMTP.Error) {
            let reply = try await ask(Self.line(.rset))
            if reply.code.class != .positiveCompletion { isOpen = false }
        } catch {
            isOpen = false
        }
    }
}

extension SMTP.Wire where Reader: ~Copyable, Writer: ~Copyable {
    private mutating func transfer(
        _ content: SMTP.Content,
        allowsEightBit: Bool
    ) async throws(SMTP.Error) -> IETF.RFC.`5321`.Reply {
        var text = IETF.RFC.`5321`.Content.Writer(allowsEightBit: allowsEightBit)
        switch content.source {
        case .whole(let bytes):
            var rest = bytes[...]
            while !rest.isEmpty {
                try await pass(rest.prefix(SMTP.Content.piece), through: &text)
                rest = rest.dropFirst(SMTP.Content.piece)
            }

        case .pieces(_, let next):
            while let piece = try await take(next) { try await pass(piece[...], through: &text) }
        }
        var mark: [Byte] = []
        do throws(IETF.RFC.`5321`.Content.Error) { try text.finish(into: &mark) } catch {
            isOpen = false
            throw .content(error)
        }
        let reply: IETF.RFC.`5321`.Reply
        do throws(SMTP.Error) {
            try await transmit(mark, within: .dataBlock)
            reply = try await self.reply(within: .dataTermination)
        } catch {
            guard case .lost(let loss) = error else { throw .unconfirmed(.broken("\(error)")) }
            throw .unconfirmed(loss)
        }
        switch reply.code.class {
        case .positiveCompletion: return reply

        case .positiveIntermediate:
            isOpen = false
            throw .unconfirmed(.broken("\(reply.code)"))

        case .transientNegative, .permanentNegative: throw .refused(.letter, reply)
        }
    }

    private mutating func take(
        _ next: @Sendable () async throws(SMTP.Content.Unreadable) -> [Byte]?
    ) async throws(SMTP.Error) -> [Byte]? {
        do throws(SMTP.Content.Unreadable) {
            return try await next()
        } catch {
            isOpen = false
            throw .unreadable
        }
    }

    private mutating func pass(
        _ piece: ArraySlice<Byte>,
        through text: inout IETF.RFC.`5321`.Content.Writer
    ) async throws(SMTP.Error) {
        var output: [Byte] = []
        output.reserveCapacity(piece.count)
        do throws(IETF.RFC.`5321`.Content.Error) { try text.write(piece, into: &output) } catch {
            isOpen = false
            throw .content(error)
        }
        do throws(SMTP.Error) { try await transmit(output, within: .dataBlock) } catch {
            guard case .lost(.broken) = error else { throw error }
            throw await parting() ?? error
        }
    }

    private mutating func parting() async -> SMTP.Error? {
        do throws(SMTP.Error) {
            let reply = try await self.reply()
            return reply.code.class == .positiveCompletion ? nil : judge(reply, at: .letter)
        } catch {
            return nil
        }
    }
}
