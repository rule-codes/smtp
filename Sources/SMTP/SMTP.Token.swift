import ASCII

extension SMTP {
    @frozen public struct Token: Hashable, Sendable {
        public let value: String

        public init(_ value: String) throws(SMTP.Error) {
            guard !value.isEmpty, value.utf8.allSatisfy({ ASCII.Classification.isVisible($0) }) else { throw .credential }
            self.value = value
        }
    }
}

extension SMTP.Token: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "<redacted>"
    }

    public var debugDescription: String {
        description
    }

    public var customMirror: Mirror {
        Mirror(self, children: [:])
    }
}
