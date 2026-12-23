public import Byte
public import Cardinal

extension SMTP {
    public struct Content: Sendable {
        let source: Source
    }
}

extension SMTP.Content {
    static let piece = 16_384

    public init(_ bytes: [Byte]) {
        self.source = .whole(bytes)
    }

    public init(size: Cardinal? = nil, pieces next: @escaping @Sendable () async throws(Unreadable) -> [Byte]?) {
        self.source = .pieces(size: size, next: next)
    }

    public var size: Cardinal? {
        switch source {
        case .whole(let bytes): Cardinal(UInt(bytes.count))
        case .pieces(let size, _): size
        }
    }
}

extension SMTP.Content: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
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
