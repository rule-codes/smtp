import SMTP

extension SMTP.Server {
    struct Intake: Sendable {
        var isContent = false

        var text = IETF.RFC.`5321`.Content.Reader()

        var content: [Byte] = []
    }
}

extension SMTP.Server.Intake {
    enum Failure: Swift.Error {
        case command(IETF.RFC.`5321`.Command.Error)
        case content(IETF.RFC.`5321`.Content.Error)
    }
}

extension SMTP.Server.Intake: Stream.Decoder {
    mutating func decode(_ input: Span<Byte>) throws(Failure) -> sending Stream.Decoded<[Byte]> {
        let bytes = input.indices.map { input[$0] }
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
