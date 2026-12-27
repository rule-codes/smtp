public import IETF_RFC_4616
import IETF_RFC_5802
import IETF_RFC_7677

extension SMTP {
    @frozen public enum Credential: Hashable, Sendable {
        case password(user: IETF.RFC.`4616`.Part, IETF.RFC.`4616`.Password)
        case token(user: IETF.RFC.`4616`.Part, SMTP.Token)
    }
}

extension SMTP.Credential {
    func method(by mechanism: SMTP.Mechanism) -> SMTP.Method? {
        switch (self, mechanism) {
        case (.password(let user, let password), .plain): .plain(user, password)
        case (.password(let user, let password), .login): .login(user, password)
        case (.password(let user, let password), .scramSHA256): .scram(IETF.RFC.`7677`.Mechanism.sha256, user, password)
        case (.password(let user, let password), .scramSHA1): .scram(.sha1, user, password)
        case (.token(let user, let token), .xoauth2): .bearer(user, token)
        case (.password, .xoauth2), (.token, _): nil
        }
    }
}
