public import IETF_RFC_5321

extension SMTP {
    @frozen public struct Recipient: Hashable, Sendable {
        public let path: IETF.RFC.`5321`.Path.Forward

        public let reply: IETF.RFC.`5321`.Reply

        public init(_ path: IETF.RFC.`5321`.Path.Forward, _ reply: IETF.RFC.`5321`.Reply) {
            self.path = path
            self.reply = reply
        }
    }
}

extension SMTP.Recipient {
    public var isAccepted: Bool {
        reply.code.class == .positiveCompletion
    }
}
