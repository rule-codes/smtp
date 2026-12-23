extension SMTP.Content {
    @frozen public struct Unreadable: Swift.Error, Hashable {
        public init() {}
    }
}
