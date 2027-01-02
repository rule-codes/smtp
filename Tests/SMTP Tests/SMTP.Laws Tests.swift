import SMTP
import SMTP_Test_Support
import Testing

@Suite struct `SMTP.Laws Tests` {
    @Test
    func `a sent letter is answered for each recipient, also where one is refused`() async throws {
        let server = SMTP.Server(refusals: ["bob@mail.test": "550 5.1.1 no such user"])
        let letter = try Letters.letter(to: ["ann@mail.test", "bob@mail.test"])
        let (result, _) = await server.visited { client throws(SMTP.Error) in
            try await SMTP.Laws.receipts(client, for: letter)
        }
        #expect(try result.get())
    }
}
