public import IETF_RFC_5321

extension SMTP {
    public struct Letter: Sendable {
        public let sender: IETF.RFC.`5321`.Path.Reverse

        public let recipients: [IETF.RFC.`5321`.Path.Forward]

        public let content: SMTP.Content

        public init(
            from sender: IETF.RFC.`5321`.Path.Reverse,
            to recipients: [IETF.RFC.`5321`.Path.Forward],
            _ content: SMTP.Content
        ) {
            self.sender = sender
            self.recipients = recipients
            self.content = content
        }
    }
}
