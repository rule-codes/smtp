extension SMTP {
    @frozen public enum Exposure: Hashable, Sendable {
        case encrypted
        case anywhere
    }
}
