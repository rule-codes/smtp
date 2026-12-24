public import IETF_RFC_5321

extension SMTP {
    public struct Letter: Sendable {
        public let envelope: IETF.RFC.`5321`.Envelope

        public let content: SMTP.Content

        public init(_ envelope: IETF.RFC.`5321`.Envelope, _ content: SMTP.Content) {
            self.envelope = envelope
            self.content = content
        }
    }
}
