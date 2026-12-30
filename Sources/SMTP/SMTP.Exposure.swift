extension SMTP {
    @frozen public enum Exposure: Hashable {
        case encrypted
        case anywhere
    }
}
