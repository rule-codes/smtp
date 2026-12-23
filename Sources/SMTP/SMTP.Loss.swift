public import IETF_RFC_5321

extension SMTP {
    @frozen public enum Loss: Hashable, Sendable {
        case closed
        case cancelled
        case expired(IETF.RFC.`5321`.Timeout)
        case broken(String)
    }
}
