import Byte
import IETF_RFC_5321
import Stream

extension SMTP {
    struct Replies: Sendable {
        var replies = IETF.RFC.`5321`.Reply.Stream()
    }
}

extension SMTP.Replies {
    static let limit: Cardinal = 65_536
}

extension SMTP.Replies: Stream.Decoder {
    mutating func decode(
        _ input: Span<Byte>
    ) throws(IETF.RFC.`5321`.Reply.Error) -> sending Stream.Decoded<IETF.RFC.`5321`.Reply> {
        var bytes: [Byte] = []
        bytes.reserveCapacity(input.count)
        for index in input.indices { bytes.append(input[index]) }
        replies.append(bytes)
        guard let reply = try replies.next() else { return .more(consumed: input.count) }
        return .message(reply, consumed: input.count)
    }

    mutating func end(_ rest: Span<Byte>) throws(IETF.RFC.`5321`.Reply.Error) -> sending IETF.RFC.`5321`.Reply? {
        nil
    }
}
