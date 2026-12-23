public import SMTP

extension SMTP.Server {
    public enum Fault: Hashable, Sendable {
        case reply(String)
        case abort(String)
        case silence
        case end
    }
}
