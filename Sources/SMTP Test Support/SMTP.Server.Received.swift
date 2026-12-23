public import SMTP

extension SMTP.Server {
    public struct Received: Hashable, Sendable {
        public let sender: IETF.RFC.`5321`.Path.Reverse

        public let recipients: [IETF.RFC.`5321`.Path.Forward]

        public let content: [Byte]
    }
}
