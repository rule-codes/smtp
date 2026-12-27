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

extension `SMTP.Credential Tests` {
    static func opening(_ mechanism: SMTP.Mechanism) -> [String] {
        ["220 mail.test ready", "250-mail.test", "250 AUTH \(mechanism.name)"]
    }

    static func signedIn(
        _ credential: SMTP.Credential,
        by mechanism: SMTP.Mechanism,
        _ replies: [String]
    ) async throws -> (errors: [SMTP.Error?], heard: [String]) {
        let (result, heard) = try await Script.played(
            Self.opening(mechanism) + replies,
            by: [mechanism],
            random: Repeated(byte: 0)
        ) { client async throws(SMTP.Error) -> [SMTP.Error?] in
            var errors: [SMTP.Error?] = []
            for _ in 0..<2 {
                do throws(SMTP.Error) {
                    try await client.authenticate(credential)
                    errors.append(nil)
                } catch { errors.append(error) }
            }
            return errors
        }
        return (try result.get(), heard)
    }

    static let nonce = String(repeating: "A", count: 24)

    @Test(arguments: [SMTP.Mechanism.login, .scramSHA256])
    func `an answer in place of a challenge ends the sign-in`(mechanism: SMTP.Mechanism) async throws {
        let (errors, _) = try await Self.signedIn(try Letters.password(), by: mechanism, ["250 ok"])
        #expect(errors == [.unexpected(try Letters.reply(250, "ok")), .lost(.closed)])
    }

    @Test
    func `a challenge in place of an answer ends the sign-in`() async throws {
        let (errors, _) = try await Self.signedIn(try Letters.password(), by: .plain, ["334 "])
        #expect(errors == [.unexpected(try Letters.reply(334, "")), .lost(.closed)])
    }

    @Test
    func `the opening of SCRAM holds the user and a nonce of 18 bytes`() async throws {
        let (_, heard) = try await Self.signedIn(try Letters.password(), by: .scramSHA256, ["535 no", "535 no"])
        #expect(heard[1] == "AUTH SCRAM-SHA-256 \(try Script.response("n,,n=me,r=\(Self.nonce)"))")
    }

    @Test(arguments: ["v=AAAA", "e=other-error", "nonsense"])
    func `a server that signs wrongly is an impostor`(final: String) async throws {
        let first = try Script.challenge("r=\(Self.nonce)server,s=c2FsdA==,i=1")
        let (errors, heard) = try await Self.signedIn(try Letters.password(), by: .scramSHA256, [first, try Script.challenge(final), "235 in"])
        #expect(errors == [.impostor, .lost(.closed)])
        #expect(heard.count == 3)
    }

    @Test
    func `a server that asks for more than a million rounds is an impostor`() async throws {
        let first = try Script.challenge("r=\(Self.nonce)server,s=c2FsdA==,i=1000001")
        let (errors, heard) = try await Self.signedIn(try Letters.password(), by: .scramSHA256, [first])
        #expect(errors == [.impostor, .lost(.closed)])
        #expect(heard.count == 2)
    }

    @Test
    func `a million rounds of SCRAM are the most a client does`() {
        #expect(SMTP.Mechanism.bears(iterations: 1_000_000))
        #expect(!SMTP.Mechanism.bears(iterations: 1_000_001))
    }

    @Test
    func `without random bytes no sign-in by SCRAM begins`() async throws {
        let credential = try Letters.password()
        let (result, heard) = try await Script.played(Self.opening(.scramSHA256) + ["221 bye"], random: Repeated(byte: nil)) { client throws(SMTP.Error) in
            try await client.authenticate(credential)
        }
        #expect(result.error == .random)
        #expect(heard == ["EHLO home.test", "QUIT"])
    }

    @Test
    func `a name or a password that SCRAM cannot prepare is no credential`() async throws {
        for credential in [
            SMTP.Credential.password(user: try .init("a\u{7}b"), try .init("word")), .password(user: try .init("me"), try .init("a\u{7}b")),
        ] {
            let (errors, heard) = try await Self.signedIn(credential, by: .scramSHA1, ["221 bye"])
            #expect(errors == [.credential, .credential])
            #expect(heard == ["EHLO home.test", "QUIT"])
        }
    }

    @Test
    func `a user that would forge a field of XOAUTH2 is no credential`() async throws {
        let credential = SMTP.Credential.token(user: try .init("me\u{1}auth=Bearer x"), try SMTP.Token("t0ken"))
        let (errors, heard) = try await Self.signedIn(credential, by: .xoauth2, ["221 bye"])
        #expect(errors == [.credential, .credential])
        #expect(heard == ["EHLO home.test", "QUIT"])
    }

    @Test
    func `an answer longer than a line can hold ends the sign-in`() async throws {
        let credential = try Letters.password(String(repeating: "x", count: 10_000))
        let (errors, heard) = try await Self.signedIn(credential, by: .login, [try Script.challenge("Username:"), try Script.challenge("Password:")])
        #expect(errors == [.credential, .lost(.closed)])
        #expect(heard.last == (try Script.response("me")))
    }

    @Test
    func `a mechanism is chosen in the caller's order, and only one that fits the credential`() async throws {
        let password = try Letters.password()
        let token = SMTP.Credential.token(user: try .init("me"), try SMTP.Token("t0ken"))
        let (_, first) = await Self.server.visited(exposure: .anywhere, by: [.xoauth2, .login, .plain]) { client throws(SMTP.Error) in
            try await client.authenticate(password)
        }
        #expect(first.commands.contains("AUTH LOGIN"))
        let (result, second) = await Self.server.visited(exposure: .anywhere, by: [.plain, .login]) { client throws(SMTP.Error) in
            try await client.authenticate(token)
        }
        #expect(result.error == .mechanism(try ["LOGIN", "PLAIN", "XOAUTH2", "SCRAM-SHA-1", "SCRAM-SHA-256"].map { try .init($0) }))
        #expect(second.users.isEmpty)
    }

    @Test
    func `a server that offers no mechanism is named with none`() async throws {
        let credential = try Letters.password()
        let (result, _) = await SMTP.Server().visited(exposure: .anywhere) { client throws(SMTP.Error) in try await client.authenticate(credential) }
        #expect(result.error == .mechanism([]))
    }
}
