public import IETF_RFC_5321

extension SMTP {
    @frozen public struct Receipt: Hashable, Sendable {
        public let recipients: [SMTP.Recipient]

        public let reply: IETF.RFC.`5321`.Reply

        public init(recipients: [SMTP.Recipient], reply: IETF.RFC.`5321`.Reply) {
            self.recipients = recipients
            self.reply = reply
        }
    }
}
