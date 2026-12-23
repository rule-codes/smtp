import SMTP

extension SMTP.Server {
    struct Intake: Sendable {
        var isContent = false

        var text = IETF.RFC.`5321`.Content.Reader()

        var content: [Byte] = []
    }
}

extension SMTP.Server.Intake: Stream.Decoder {
    mutating func decode(
        _ input: Span<Byte>
    ) throws(IETF.RFC.`5321`.Content.Error) -> sending Stream.Decoded<[Byte]> {
        let bytes = input.indices.map { input[$0] }
        guard isContent else {
            guard let feed = bytes.firstIndex(of: Byte(bitPattern: 0x0A)) else { return .more(consumed: 0) }
            return .message([Byte](bytes[...feed]), consumed: feed + 1)
        }
        guard let rest = try text.read(bytes, into: &content) else { return .more(consumed: bytes.count) }
        let whole = content
        self = Self()
        return .message(whole, consumed: bytes.count - rest.count)
    }

    mutating func end(_ rest: Span<Byte>) throws(IETF.RFC.`5321`.Content.Error) -> sending [Byte]? {
        nil
    }
}
