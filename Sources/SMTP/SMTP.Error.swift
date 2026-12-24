public import Cardinal
public import IETF_RFC_4954
public import IETF_RFC_5321
public import TLS

extension SMTP {
    public enum Error: Swift.Error, Hashable {
        case refused(SMTP.Step, IETF.RFC.`5321`.Reply)
        case undeliverable([SMTP.Recipient])
        case lost(SMTP.Loss)
        case unconfirmed(SMTP.Loss)
        case busy
        case unencryptable
        case injected
        case tls(TLS.Error)
        case unencrypted
        case mechanism([IETF.RFC.`4954`.Mechanism])
        case credential
        case impostor
        case random
        case oversized(limit: Cardinal)
        case unreadable
        case content(IETF.RFC.`5321`.Content.Error)
        case command(IETF.RFC.`5321`.Command.Error)
        case malformed(IETF.RFC.`5321`.Reply.Error)
        case endless
        case unexpected(IETF.RFC.`5321`.Reply)
    }
}

extension SMTP.Error {
    public var retry: SMTP.Retry {
        switch self {
        case .unconfirmed: .uncertain

        case .lost, .busy, .random: .sensible

        case .refused(.recipient, let reply): reply.code.recipientClass == .transientNegative ? .sensible : .pointless

        case .refused(_, let reply): reply.code.class == .transientNegative ? .sensible : .pointless

        case .undeliverable(let recipients):
            recipients.contains { $0.reply.code.recipientClass == .transientNegative } ? .sensible : .pointless

        case .tls(.cut), .tls(.random): .sensible

        case .unencryptable, .injected, .tls, .unencrypted, .mechanism, .credential, .impostor, .oversized, .unreadable,
            .content, .command, .malformed, .endless, .unexpected:
            .pointless
        }
    }
}
