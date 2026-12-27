import SMTP

extension SMTP.Server {
    struct Intake: Sendable {
        var isContent = false

        var text = IETF.RFC.`5321`.Content.Reader()

        var content: [Byte] = []
    }
}

extension SMTP.Server.Intake: Stream.Decoder {
    mutating func decode(_ input: Span<Byte>) throws(Failure) -> sending Stream.Decoded<[Byte]> {
        var bytes: [Byte] = []
        bytes.reserveCapacity(input.count)
        for index in input.indices { bytes.append(input[index]) }
        guard isContent else {
            var lines = IETF.RFC.`5321`.Command.Stream(limit: .content)
            lines.append(bytes)
            do throws(IETF.RFC.`5321`.Command.Error) {
                guard let line = try lines.next() else { return .more(consumed: 0) }
                return .message(line, consumed: line.count)
            } catch {
                throw .command(error)
            }
        }
        do throws(IETF.RFC.`5321`.Content.Error) {
            guard let rest = try text.read(bytes, into: &content) else { return .more(consumed: bytes.count) }
            let whole = content
            self = Self()
            return .message(whole, consumed: bytes.count - rest.count)
        } catch {
            throw .content(error)
        }
    }

    mutating func end(_ rest: Span<Byte>) throws(Failure) -> sending [Byte]? {
        nil
    }
}
