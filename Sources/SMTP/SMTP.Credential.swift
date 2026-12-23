public import IETF_RFC_4616

extension SMTP {
    @frozen public enum Credential: Hashable, Sendable {
        case password(user: IETF.RFC.`4616`.Part, IETF.RFC.`4616`.Password)
        case token(user: IETF.RFC.`4616`.Part, SMTP.Token)
    }
}

extension SMTP.Credential {
    func fits(_ mechanism: SMTP.Mechanism) -> Bool {
        switch self {
        case .password: mechanism != .xoauth2
        case .token: mechanism == .xoauth2
        }
    }
}
