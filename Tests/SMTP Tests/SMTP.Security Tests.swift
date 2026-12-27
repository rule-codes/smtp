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

extension `SMTP.Security Tests` {
    static func opened(_ replies: [String], isDemanded: Bool) async throws -> (error: SMTP.Error?, heard: [String]) {
        let reference = try Self.reference()
        let (result, heard) = try await Script.played(
            ["220 mail.test ready", "250-mail.test", "250 STARTTLS"] + replies,
            security: isDemanded ? .demanded(Self.client, to: reference) : .offered(Self.client, to: reference)
        ) { _ throws(SMTP.Error) in }
        return (result.error, heard)
    }

    @Test
    func `STARTTLS refused where it is only offered goes on without TLS`() async throws {
        let (error, heard) = try await Self.opened(["454 later", "221 bye"], isDemanded: false)
        #expect(error == nil)
        #expect(heard == ["EHLO home.test", "STARTTLS", "QUIT"])
    }

    @Test(arguments: [true, false])
    func `a server that closes at STARTTLS ends the opening`(isDemanded: Bool) async throws {
        let (error, heard) = try await Self.opened(["421 closing", "221 bye"], isDemanded: isDemanded)
        #expect(error == .refused(.upgrade, try Letters.reply(421, "closing")))
        #expect(heard == ["EHLO home.test", "STARTTLS"])
    }

    @Test(arguments: [true, false])
    func `another reply to STARTTLS than 220 ends the opening`(isDemanded: Bool) async throws {
        let (error, _) = try await Self.opened(["250 ok", "221 bye"], isDemanded: isDemanded)
        #expect(error == .unexpected(try Letters.reply(250, "ok")))
    }

    @Test
    func `a reply begun before TLS is refused`() async throws {
        let ends = Stream.Memory.pair()
        let text = "220 ready\r\n250-mail.test\r\n250 STARTTLS\r\n220 go ahead\r\n250 inj"
        try await ends.second.writer.finish([Byte](utf8: text).span, ())
        let host = try IETF.RFC.`5321`.Host("home.test")
        let reference = try Self.reference()
        var error: SMTP.Error?
        do throws(SMTP.Error) {
            _ = try await SMTP.Client.open(over: ends.first, as: host, security: .demanded(Self.client, to: reference))
        } catch let failure { error = failure }
        #expect(error == .injected)
    }

    @Test
    func `a connection that breaks in the handshake is lost`() async throws {
        let reference = try Self.reference()
        let (cut, _) = try await Script.played([], isCut: true, security: .immediate(Self.client, to: reference)) { _ throws(SMTP.Error) in }
        #expect(cut.error == .lost(.broken("cut")))
        let (ended, _) = try await Script.played([], security: .immediate(Self.client, to: reference)) { _ throws(SMTP.Error) in }
        #expect(ended.error == .tls(.cut))
    }

    static func hear(_ stream: inout Stream.Memory.Duplex?, whenBegun begun: @Sendable () -> Void) async throws {
        guard let stream = stream.take() else { return }
        var reader = stream.reader
        let writer = stream.writer
        _ = try await Stream.Laws.read(once: &reader, maximum: 1)
        begun()
        _ = await Stream.Laws.collect(&reader)
        await writer.close()
    }

    static func handshake(
        clock: some Clock.`Protocol`<Duration>,
        whenBegun begun: @escaping @Sendable () -> Void
    ) async throws -> SMTP.Error? {
        let ends = Stream.Memory.pair()
        let host = try IETF.RFC.`5321`.Host("home.test")
        let reference = try Self.reference()
        var end: Stream.Memory.Duplex? = ends.second
        async let heard: Void = Self.hear(&end, whenBegun: begun)
        var failure: SMTP.Error?
        do throws(SMTP.Error) {
            _ = try await SMTP.Client.open(over: ends.first, as: host, security: .immediate(Self.client, to: reference), clock: clock)
        } catch { failure = error }
        try await heard
        return failure
    }

    @Test
    func `a server that is silent in the handshake is left when the time is over`() async throws {
        let clock = Clock.Test()
        let begun = AsyncStream<Void>.makeStream()
        async let error = Self.handshake(clock: clock) { begun.continuation.finish() }
        for await _ in begun.stream {}
        let passing = Task { while !Task.isCancelled { await clock.advance(by: .seconds(300)) } }
        #expect(try await error == .lost(.expired(.command)))
        passing.cancel()
        await passing.value
    }

    @Test
    func `a task that is cancelled in the handshake says so`() async throws {
        let begun = AsyncStream<Void>.makeStream()
        let opened = Task { try await Self.handshake(clock: Clock.Test()) { begun.continuation.finish() } }
        for await _ in begun.stream {}
        opened.cancel()
        #expect(try await opened.value == .lost(.cancelled))
    }
}
