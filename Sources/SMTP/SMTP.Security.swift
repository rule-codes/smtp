public import IETF_RFC_9525
public import TLS

extension SMTP {
    public enum Security: Sendable {
        case immediate(TLS.Client, to: IETF.RFC.`9525`.Reference)
        case demanded(TLS.Client, to: IETF.RFC.`9525`.Reference)
        case offered(TLS.Client, to: IETF.RFC.`9525`.Reference)
        case none
    }
}
