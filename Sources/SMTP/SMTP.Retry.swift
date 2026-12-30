extension SMTP {
    @frozen public enum Retry: Hashable {
        case sensible
        case pointless
        case uncertain
    }
}
