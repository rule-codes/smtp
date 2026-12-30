extension SMTP {
    @frozen public enum Step: Hashable {
        case greeting
        case hello
        case upgrade
        case authentication
        case sender
        case recipient
        case content
        case letter
    }
}
