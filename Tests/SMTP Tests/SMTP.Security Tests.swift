import IETF_RFC_1123
import SMTP
import SMTP_Test_Support
import TLS
import Testing

@Suite struct `SMTP.Security Tests` {
    static let client = TLS.Client(verification: .unverified)

    static func reference() throws -> IETF.RFC.`9525`.Reference { .dns(try IETF.RFC.`1123`.Domain("server.test")) }

    @Test
    func `where TLS is demanded a server without STARTTLS gets no letter`() async throws {
        let letter = try Letters.letter()
        let (result, visit) = await SMTP.Server().visited(security: .demanded(Self.client, to: try Self.reference())) { client throws(SMTP.Error) in
            try await client.send(letter)
        }
        #expect(result.error == .unencryptable)
        #expect(visit.commands == ["EHLO [127.0.0.1]"])
    }

    @Test
    func `where TLS is offered a server without STARTTLS gets the letter, and no credential`() async throws {
        let letter = try Letters.letter()
        let credential = try Letters.password()
        let server = SMTP.Server(extensions: ["AUTH PLAIN"])
        let (result, visit) = await server.visited(security: .offered(Self.client, to: try Self.reference())) { client async throws(SMTP.Error) in
            _ = try await client.send(letter)
            try await client.authenticate(credential)
        }
        #expect(result.error == .unencrypted)
        #expect(visit.letters.count == 1)
    }

    @Test(arguments: [("454 4.7.0 later", SMTP.Retry.sensible), ("502 no", .pointless)])
    func `STARTTLS refused ends a connection that demands it`(line: String, retry: SMTP.Retry) async throws {
        let server = SMTP.Server(extensions: ["STARTTLS"], faults: [.upgrade: .reply(line)])
        let (result, _) = await server.visited(security: .demanded(Self.client, to: try Self.reference())) { _ throws(SMTP.Error) in }
        let error = try #require(result.error)
        guard case .refused(.upgrade, _) = error else {
            Issue.record("\(error)")
            return
        }
        #expect(error.retry == retry)
    }

    @Test(arguments: [true, false])
    func `text put in before TLS is refused`(isDemanded: Bool) async throws {
        let server = SMTP.Server(extensions: ["STARTTLS"], faults: [.upgrade: .reply("220 go ahead\r\n250 injected")])
        let reference = try Self.reference()
        let security = isDemanded ? SMTP.Security.demanded(Self.client, to: reference) : .offered(Self.client, to: reference)
        let (result, visit) = await server.visited(security: security) { _ throws(SMTP.Error) in }
        #expect(result.error == .injected)
        #expect(visit.commands == ["EHLO [127.0.0.1]", "STARTTLS"])
    }
}
