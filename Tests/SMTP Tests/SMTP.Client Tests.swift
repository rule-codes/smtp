import SMTP
import SMTP_Test_Support
import Testing

@Suite struct `SMTP.Client Tests` {
    @Test
    func `a greeting that refuses ends the opening`() async throws {
        let server = SMTP.Server(faults: [.greeting: .reply("554 not today")])
        let (result, visit) = await server.visited { _ throws(SMTP.Error) in }
        #expect(result.error == .refused(.greeting, try Letters.reply(554, "not today")))
        #expect(visit.commands.isEmpty)
    }

    @Test
    func `a server that refuses EHLO is greeted with HELO`() async throws {
        let server = SMTP.Server(faults: [.hello: .reply("502 what")])
        let ends = Stream.Memory.pair()
        var end: Stream.Memory.Duplex? = ends.second
        async let visit = server.serve(&end)
        let client = try await SMTP.Client.open(over: ends.first, as: .init("home.test"), security: .none)
        _ = try await client.send(Letters.letter())
        await client.quit()
        #expect(
            await visit.commands == [
                "EHLO home.test", "HELO home.test", "MAIL FROM:<me@home.test>", "RCPT TO:<ann@mail.test>", "DATA", "QUIT",
            ]
        )
    }

    @Test
    func `a letter to three recipients of whom one is refused reaches the other two`() async throws {
        let server = SMTP.Server(refusals: ["bob@mail.test": "550 5.1.1 no such user"])
        let letter = try Letters.letter(to: ["ann@mail.test", "bob@mail.test", "cas@mail.test"])
        let (result, visit) = await server.visited { client throws(SMTP.Error) in try await client.send(letter) }
        let receipt = try result.get()
        #expect(receipt.recipients.map(\.isAccepted) == [true, false, true])
        #expect(receipt.recipients.map(\.path) == letter.envelope.forwardPaths)
        #expect(receipt.recipients[1].reply == (try Letters.reply(550, "5.1.1 no such user")))
        #expect(receipt.reply == (try Letters.reply(250, "2.0.0 taken")))
        #expect(visit.letters.map(\.envelope.forwardPaths) == [[letter.envelope.forwardPaths[0], letter.envelope.forwardPaths[2]]])
        #expect(visit.commands[1] == "MAIL FROM:<me@home.test> SIZE=29 BODY=8BITMIME")
    }

    @Test
    func `552 to every recipient is a refusal for now`() async throws {
        let server = SMTP.Server(refusals: ["bob@mail.test": "552 too many recipients"])
        let letter = try Letters.letter(to: ["bob@mail.test"])
        let (result, _) = await server.visited { client throws(SMTP.Error) in try await client.send(letter) }
        #expect(result.error?.retry == .sensible)
        #expect(SMTP.Error.refused(.recipient, try Letters.reply(552, "too many")).retry == .sensible)
        #expect(SMTP.Error.refused(.letter, try Letters.reply(552, "too big")).retry == .pointless)
    }

    @Test
    func `when every recipient is refused no letter is sent and the connection serves the next`() async throws {
        let server = SMTP.Server(refusals: ["bob@mail.test": "550 no", "cas@mail.test": "450 later"])
        let none = try Letters.letter(to: ["bob@mail.test", "cas@mail.test"])
        let next = try Letters.letter()
        let (result, visit) = await server.visited { client async throws(SMTP.Error) -> SMTP.Error? in
            var refusal: SMTP.Error?
            do throws(SMTP.Error) { _ = try await client.send(none) } catch { refusal = error }
            _ = try await client.send(next)
            return refusal
        }
        let refusal = try #require(try result.get())
        #expect(refusal.retry == .sensible)
        #expect(
            refusal
                == .undeliverable([
                    SMTP.Recipient(none.envelope.forwardPaths[0], try Letters.reply(550, "no")),
                    SMTP.Recipient(none.envelope.forwardPaths[1], try Letters.reply(450, "later")),
                ])
        )
        #expect(visit.commands.filter { $0 == "RSET" }.count == 1)
        #expect(visit.letters.count == 1)
    }

    @Test(arguments: [SMTP.Step.sender, .content, .letter], [(UInt16(451), SMTP.Retry.sensible), (550, .pointless)])
    func `a step refused for now or for good names itself and leaves the connection usable`(
        step: SMTP.Step,
        refusal: (code: UInt16, retry: SMTP.Retry)
    ) async throws {
        let server = SMTP.Server(faults: [step: .reply("\(refusal.code) refused")])
        let letter = try Letters.letter()
        let (result, visit) = await server.visited { client async throws(SMTP.Error) -> [SMTP.Error?] in
            var errors: [SMTP.Error?] = []
            for _ in 0..<2 {
                do throws(SMTP.Error) {
                    _ = try await client.send(letter)
                    errors.append(nil)
                } catch { errors.append(error) }
            }
            return errors
        }
        let expected = SMTP.Error.refused(step, try Letters.reply(refusal.code, "refused"))
        #expect(try result.get() == [expected, expected])
        #expect(expected.retry == refusal.retry)
        #expect(visit.letters.isEmpty)
    }

    @Test
    func `two letters in a row go over one connection`() async throws {
        let first = try Letters.letter("Subject: one\r\n\r\n1\r\n")
        let second = try Letters.letter("Subject: two\r\n\r\n2\r\n", to: ["bob@mail.test"])
        let (result, visit) = await SMTP.Server().visited { client async throws(SMTP.Error) in
            _ = try await client.send(first)
            _ = try await client.send(second)
        }
        try result.get()
        #expect(visit.letters.map(\.content) == ["Subject: one\r\n\r\n1\r\n", "Subject: two\r\n\r\n2\r\n"].map { [Byte](utf8: $0) })
        #expect(visit.commands.filter { $0.hasPrefix("EHLO") }.count == 1)
        #expect(visit.commands.last == "QUIT")
    }

    @Test
    func `lines that begin with a dot arrive as they were`() async throws {
        let text = ".\r\n..\r\n.one\r\ntwo.\r\n.\r\n"
        let letter = try Letters.letter(text)
        let (result, visit) = await SMTP.Server().visited { client throws(SMTP.Error) in try await client.send(letter) }
        _ = try result.get()
        #expect(visit.letters.map(\.content) == [[Byte](utf8: text)])
    }

    @Test
    func `a connection that ends after the last dot leaves the letter unconfirmed`() async throws {
        let letter = try Letters.letter()
        let (result, _) = await SMTP.Server(faults: [.letter: .end]).visited { client throws(SMTP.Error) in try await client.send(letter) }
        let error = try #require(result.error)
        guard case .unconfirmed = error else {
            Issue.record("\(error)")
            return
        }
        #expect(error.retry == .uncertain)
    }

    @Test
    func `a connection that ends before the letter can be tried again`() async throws {
        let letter = try Letters.letter()
        let (result, _) = await SMTP.Server(faults: [.sender: .end]).visited { client throws(SMTP.Error) in try await client.send(letter) }
        let error = try #require(result.error)
        guard case .lost = error else {
            Issue.record("\(error)")
            return
        }
        #expect(error.retry == .sensible)
    }

    @Test
    func `a server that says 421 ends the connection`() async throws {
        let letter = try Letters.letter()
        let (result, _) = await SMTP.Server(faults: [.sender: .reply("421 closing")]).visited { client async throws(SMTP.Error) -> [SMTP.Error] in
            var errors: [SMTP.Error] = []
            for _ in 0..<2 { do throws(SMTP.Error) { _ = try await client.send(letter) } catch { errors.append(error) } }
            return errors
        }
        #expect(try result.get() == [.refused(.sender, try Letters.reply(421, "closing")), .lost(.closed)])
    }

    @Test
    func `a letter past the size the server states is not sent`() async throws {
        let letter = try Letters.letter()
        let (result, visit) = await SMTP.Server(extensions: ["SIZE 10"]).visited { client throws(SMTP.Error) in try await client.send(letter) }
        #expect(result.error == .oversized(limit: 10))
        #expect(visit.commands.count == 2)
    }

    @Test
    func `a second call while a letter is under way is busy`() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let begun = AsyncStream<Void>.makeStream()
        let slow = SMTP.Content { () async throws(SMTP.Content.Unreadable) -> [Byte]? in
            begun.continuation.finish()
            for await _ in gate.stream {}
            return nil
        }
        let letter = SMTP.Letter(try Letters.envelope(), slow)
        let (result, _) = await SMTP.Server().visited { client async throws(SMTP.Error) -> SMTP.Error? in
            async let sent = Self.result(of: letter, by: client)
            for await _ in begun.stream {}
            var second: SMTP.Error?
            do throws(SMTP.Error) { _ = try await client.send(letter) } catch { second = error }
            gate.continuation.finish()
            _ = try await sent.get()
            return second
        }
        #expect(try result.get() == .busy)
    }

    @Test
    func `the envelope's parameters follow the content's, a keyword the content states only once`() async throws {
        let stated = try ["BODY=7BIT", "RET=HDRS"].map { try IETF.RFC.`5321`.Parameter(ascii: [Byte](utf8: $0)) }
        let plain = try Letters.letter()
        let letter = SMTP.Letter(
            try IETF.RFC.`5321`.Envelope(from: plain.envelope.reversePath, parameters: stated, to: plain.envelope.recipients),
            plain.content
        )
        let (result, visit) = await SMTP.Server().visited { client throws(SMTP.Error) in try await client.send(letter) }
        _ = try result.get()
        #expect(visit.commands[1] == "MAIL FROM:<me@home.test> SIZE=29 BODY=8BITMIME RET=HDRS")
    }

    @Test
    func `a connection that ends inside the greeting is closed`() async throws {
        let ends = Stream.Memory.pair()
        let greeting = [Byte](utf8: "220-mail.test\r\n")
        try await ends.second.writer.finish(greeting.span, ())
        let host: IETF.RFC.`5321`.Host = try .init("home.test")
        var refusal: SMTP.Error?
        do throws(SMTP.Error) {
            _ = try await SMTP.Client.open(over: ends.first, as: host, security: .none)
        } catch { refusal = error }
        #expect(refusal == .lost(.closed))
    }

    static func result(
        of letter: SMTP.Letter,
        by client: SMTP.Client
    ) async -> Result<SMTP.Receipt, SMTP.Error> {
        do throws(SMTP.Error) { return .success(try await client.send(letter)) } catch { return .failure(error) }
    }
}

extension `SMTP.Client Tests` {
    static func opened(_ replies: [String], isCut: Bool = false) async throws -> (error: SMTP.Error?, heard: [String]) {
        let (result, heard) = try await Script.played(replies, isCut: isCut) { _ throws(SMTP.Error) in }
        return (result.error, heard)
    }

    @Test
    func `a greeting that is no greeting ends the opening`() async throws {
        #expect(try await Self.opened(["354 go on"]) == (.unexpected(try Letters.reply(354, "go on")), []))
        #expect(try await Self.opened(["what"]) == (.malformed(.invalidCode), []))
        #expect(try await Self.opened([]) == (.lost(.closed), []))
        #expect(try await Self.opened([], isCut: true) == (.lost(.broken("cut")), []))
    }

    @Test
    func `a reply without an end is not read for ever`() async throws {
        let (error, _) = try await Self.opened(Array(repeating: "220-" + String(repeating: "x", count: 400), count: 200))
        #expect(error == .endless)
    }

    @Test
    func `only a server that knows no EHLO is greeted with HELO`() async throws {
        let (later, heard) = try await Self.opened(["220 ready", "450 later", "250 ok"])
        #expect(later == .refused(.hello, try Letters.reply(450, "later")))
        #expect(heard == ["EHLO home.test"])
        let (never, both) = try await Self.opened(["220 ready", "502 what", "550 no"])
        #expect(never == .refused(.hello, try Letters.reply(550, "no")))
        #expect(both == ["EHLO home.test", "HELO home.test"])
    }

    @Test
    func `a client named by its address has no HELO to fall back on`() async throws {
        let server = SMTP.Server(faults: [.hello: .reply("502 what")])
        let (result, visit) = await server.visited { _ throws(SMTP.Error) in }
        #expect(result.error == .refused(.hello, try Letters.reply(502, "what")))
        #expect(visit.commands == ["EHLO [127.0.0.1]"])
    }

    @Test
    func `a client that has quit sends nothing more`() async throws {
        let letter = try Letters.letter()
        let (result, visit) = await SMTP.Server().visited { client async throws(SMTP.Error) -> SMTP.Receipt in
            await client.quit()
            return try await client.send(letter)
        }
        #expect(result.error == .lost(.closed))
        #expect(visit.commands == ["EHLO [127.0.0.1]", "QUIT"])
    }

    @Test
    func `a client that quits while a letter is under way ends the connection after it`() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let begun = AsyncStream<Void>.makeStream()
        let slow = SMTP.Content { () async throws(SMTP.Content.Unreadable) -> [Byte]? in
            begun.continuation.finish()
            for await _ in gate.stream {}
            return nil
        }
        let letter = SMTP.Letter(try Letters.envelope(), slow)
        let (result, visit) = await SMTP.Server().visited { client async throws(SMTP.Error) -> (SMTP.Receipt, SMTP.Error?) in
            async let sent = Self.result(of: letter, by: client)
            for await _ in begun.stream {}
            await client.quit()
            gate.continuation.finish()
            let receipt = try await sent.get()
            return (receipt, await Self.result(of: letter, by: client).error)
        }
        let (receipt, second) = try result.get()
        #expect(receipt.recipients.map(\.isAccepted) == [true])
        #expect(second == .lost(.closed))
        #expect(visit.letters.count == 1)
        #expect(visit.commands.last == "DATA")
    }

    @Test
    func `a task that is cancelled while it waits for a reply says so`() async throws {
        let silence = AsyncStream<Void>.makeStream()
        var server = SMTP.Server(faults: [.sender: .silence])
        server.onSilence = { silence.continuation.finish() }
        let letter = try Letters.letter()
        let visited = Task { [server] in
            await server.visited { client throws(SMTP.Error) in try await client.send(letter) }.result.error
        }
        for await _ in silence.stream {}
        visited.cancel()
        #expect(await visited.value == .lost(.cancelled))
    }

    @Test
    func `a task that is cancelled while it writes says so`() async throws {
        let line = [Byte](utf8: String(repeating: "x", count: 98) + "\r\n")
        let content = SMTP.Content { () async throws(SMTP.Content.Unreadable) -> [Byte]? in
            unsafe withUnsafeCurrentTask { unsafe $0?.cancel() }
            return line
        }
        let letter = SMTP.Letter(try Letters.envelope(), content)
        let sent = Task {
            let ends = Stream.Memory.pair()
            var end: Stream.Memory.Duplex? = ends.second
            async let visit = SMTP.Server().serve(&end)
            let client = try await SMTP.Client.open(over: ends.first, as: .init("home.test"), security: .none)
            let error = await Self.result(of: letter, by: client).error
            await client.quit()
            _ = await visit
            return error
        }
        #expect(try await sent.value == .lost(.cancelled))
    }
}

extension `SMTP.Client Tests` {
    @Test
    func `both halves of the connection are closed when the opening fails`() async throws {
        let plain = Watched.Closes()
        await #expect(throws: SMTP.Error.self) { try await Watched.opened(["554 not today"], plain) }
        #expect(plain.total == 2)
        let secured = Watched.Closes()
        let security = SMTP.Security.demanded(`SMTP.Security Tests`.client, to: try `SMTP.Security Tests`.reference())
        await #expect(throws: SMTP.Error.self) { try await Watched.opened(["554 not today"], security: security, secured) }
        #expect(secured.total == 2)
    }

    @Test
    func `both halves of the connection are closed when the client quits`() async throws {
        let closes = Watched.Closes()
        try await Watched.opened(["220 ready", "250 mail.test", "221 bye"], closes) { client in
            #expect(closes.total == 0)
            await client.quit()
            #expect(closes.total == 2)
            await client.quit()
            #expect(closes.total == 2)
        }
    }

    @Test
    func `both halves of the connection are closed as soon as it fails`() async throws {
        let closes = Watched.Closes()
        let letter = try Letters.letter()
        let refusal = SMTP.Error.refused(.sender, try Letters.reply(421, "closing"))
        try await Watched.opened(["220 ready", "250 mail.test", "421 closing"], closes) { client in
            #expect(await Self.result(of: letter, by: client).error == refusal)
            #expect(closes.total == 2)
        }
    }
}
