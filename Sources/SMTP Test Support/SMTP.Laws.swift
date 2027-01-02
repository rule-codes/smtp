internal import IETF_RFC_5321
public import SMTP

extension SMTP {
    public enum Laws {}
}

extension SMTP.Laws {
    public static func receipts(_ client: SMTP.Client, for letter: SMTP.Letter) async throws(SMTP.Error) -> Bool {
        let receipt = try await client.send(letter)
        return receipt.recipients.map(\.path) == letter.envelope.forwardPaths
            && receipt.recipients.contains(where: \.isAccepted)
            && receipt.reply.code.class == .positiveCompletion
    }
}
