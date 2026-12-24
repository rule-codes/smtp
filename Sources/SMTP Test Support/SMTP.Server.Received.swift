public import SMTP

extension SMTP.Server {
    public struct Received: Hashable, Sendable {
        public let envelope: IETF.RFC.`5321`.Envelope

        public let content: [Byte]
    }
}
