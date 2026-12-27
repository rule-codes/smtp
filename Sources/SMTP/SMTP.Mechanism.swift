package import Cardinal

extension SMTP {
    @frozen public enum Mechanism: Hashable, Sendable, CaseIterable {
        case scramSHA256
        case scramSHA1
        case plain
        case login
        case xoauth2
    }
}

extension SMTP.Mechanism {
    package static func bears(iterations: Cardinal) -> Bool {
        iterations <= 1_000_000
    }

    public var name: String {
        switch self {
        case .scramSHA256: "SCRAM-SHA-256"
        case .scramSHA1: "SCRAM-SHA-1"
        case .plain: "PLAIN"
        case .login: "LOGIN"
        case .xoauth2: "XOAUTH2"
        }
    }
}
