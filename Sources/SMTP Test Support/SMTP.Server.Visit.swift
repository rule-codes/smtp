public import SMTP

extension SMTP.Server {
    public struct Visit: Hashable, Sendable {
        public internal(set) var commands: [String] = []

        public internal(set) var users: [String] = []

        public internal(set) var letters: [SMTP.Server.Received] = []
    }
}
