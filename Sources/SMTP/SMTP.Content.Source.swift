import Byte
import Cardinal

extension SMTP.Content {
    enum Source: Sendable {
        case whole([Byte])
        case pieces(size: Cardinal?, next: @Sendable () async throws(Unreadable) -> [Byte]?)
    }
}
