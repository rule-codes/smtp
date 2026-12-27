import IETF_RFC_4616
import IETF_RFC_5802

extension SMTP {
    enum Method {
        case plain(IETF.RFC.`4616`.Part, IETF.RFC.`4616`.Password)
        case login(IETF.RFC.`4616`.Part, IETF.RFC.`4616`.Password)
        case scram(IETF.RFC.`5802`.Mechanism, IETF.RFC.`4616`.Part, IETF.RFC.`4616`.Password)
        case bearer(IETF.RFC.`4616`.Part, SMTP.Token)
    }
}
