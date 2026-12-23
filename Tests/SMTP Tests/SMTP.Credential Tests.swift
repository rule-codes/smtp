import SMTP
import SMTP_Test_Support
import Testing

@Suite struct `SMTP.Credential Tests` {
    static let server = SMTP.Server(
        extensions: ["AUTH LOGIN PLAIN XOAUTH2 SCRAM-SHA-1 SCRAM-SHA-256"],
        passwords: ["me": "s3cret-word"],
        tokens: ["me": "t0ken"]
    )

    @Test(arguments: [SMTP.Mechanism.scramSHA256, .scramSHA1, .plain, .login])
    func `a password signs in by each mechanism`(mechanism: SMTP.Mechanism) async throws {
        let credential = try Letters.password()
        let (result, visit) = await Self.server.visited(exposure: .anywhere, by: [mechanism]) { client throws(SMTP.Error) in
            try await client.authenticate(credential)
        }
        try result.get()
        #expect(visit.users == ["me"])
        #expect(visit.commands.contains("AUTH \(mechanism.name)"))
    }

    @Test
    func `SCRAM comes first where the server offers all`() async throws {
        let credential = try Letters.password()
        let (result, visit) = await Self.server.visited(exposure: .anywhere) { client throws(SMTP.Error) in try await client.authenticate(credential) }
        try result.get()
        #expect(visit.commands.contains("AUTH SCRAM-SHA-256"))
    }

    @Test(arguments: [SMTP.Mechanism.scramSHA256, .plain, .login])
    func `a wrong password is refused for good`(mechanism: SMTP.Mechanism) async throws {
        let credential = try Letters.password("wrong")
        let (result, visit) = await Self.server.visited(exposure: .anywhere, by: [mechanism]) { client throws(SMTP.Error) in
            try await client.authenticate(credential)
        }
        #expect(result.error == .refused(.authentication, try Letters.reply(535, "5.7.8 not signed in")))
        #expect(result.error?.retry == .pointless)
        #expect(visit.users.isEmpty)
    }

    @Test(arguments: ["t0ken", String(repeating: "t", count: 2000)])
    func `a token signs in by XOAUTH2, a long one after the command`(token: String) async throws {
        var server = Self.server
        server.tokens = ["me": token]
        let credential = SMTP.Credential.token(user: try .init("me"), try SMTP.Token(token))
        let (result, visit) = await server.visited(exposure: .anywhere) { client throws(SMTP.Error) in try await client.authenticate(credential) }
        try result.get()
        #expect(visit.users == ["me"])
    }

    @Test
    func `a refused token is answered to its end`() async throws {
        let credential = SMTP.Credential.token(user: try .init("me"), try SMTP.Token("old"))
        let (result, _) = await Self.server.visited(exposure: .anywhere) { client throws(SMTP.Error) in try await client.authenticate(credential) }
        #expect(result.error == .refused(.authentication, try Letters.reply(535, "5.7.8 not signed in")))
    }

    @Test
    func `without TLS nothing of a credential is sent unless the caller says so`() async throws {
        let credential = try Letters.password()
        let (result, visit) = await Self.server.visited { client throws(SMTP.Error) in try await client.authenticate(credential) }
        #expect(result.error == .unencrypted)
        #expect(visit.commands.map { $0.prefix(4) } == ["EHLO", "QUIT"])
    }

    @Test
    func `a server without a mechanism that fits is named`() async throws {
        let credential = try Letters.password()
        let server = SMTP.Server(extensions: ["AUTH XOAUTH2"])
        let (result, _) = await server.visited(exposure: .anywhere) { client throws(SMTP.Error) in try await client.authenticate(credential) }
        #expect(result.error == .mechanism([try .init("XOAUTH2")]))
    }

    @Test
    func `a server that cannot prove it knows the password is an impostor`() async throws {
        let credential = try Letters.password()
        let server = SMTP.Server(extensions: ["AUTH SCRAM-SHA-256"], faults: [.authentication: .reply("334 cj14LHM9eA==")])
        let (result, _) = await server.visited(exposure: .anywhere) { client throws(SMTP.Error) in try await client.authenticate(credential) }
        #expect(result.error == .impostor)
    }

    @Test
    func `a sign-in put off says that trying again makes sense`() async throws {
        let credential = try Letters.password()
        var server = Self.server
        server.faults = [.authentication: .reply("454 4.7.0 later")]
        let (result, _) = await server.visited(exposure: .anywhere) { client throws(SMTP.Error) in try await client.authenticate(credential) }
        #expect(result.error == .refused(.authentication, try Letters.reply(454, "4.7.0 later")))
        #expect(result.error?.retry == .sensible)
    }

    @Test
    func `a secret stands in no description`() throws {
        for credential in [try Letters.password("hush"), .token(user: try .init("me"), try SMTP.Token("hush"))] {
            var dumped = ""
            dump(credential, to: &dumped)
            for text in ["\(credential)", String(reflecting: credential), dumped] { #expect(!text.contains("hush")) }
        }
    }

    @Test(arguments: ["", "a b", "a\u{1}b", "a\r\nb"])
    func `a token with a space or a control character is none`(token: String) {
        #expect(throws: SMTP.Error.credential) { try SMTP.Token(token) }
    }
}
