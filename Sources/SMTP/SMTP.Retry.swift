extension SMTP {
    @frozen public enum Retry: Hashable, Sendable {
        case sensible
        case pointless
        case uncertain
    }
}
