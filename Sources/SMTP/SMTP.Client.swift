public import Interface

extension SMTP {
    @Interface(inputConformances: ["Swift.Sendable"])
    public struct Client: Client.Interface, Sendable {
        public protocol Interface {
            func authenticate(_ credential: SMTP.Credential) async throws(SMTP.Error)

            func send(_ letter: SMTP.Letter) async throws(SMTP.Error) -> SMTP.Receipt

            func quit() async
        }
    }
}
