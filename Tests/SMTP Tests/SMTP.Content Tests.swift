import SMTP
import SMTP_Test_Support
import Synchronization
import Testing

@Suite struct `SMTP.Content Tests` {
    static func letter(_ content: SMTP.Content) throws -> SMTP.Letter {
        SMTP.Letter(try Letters.envelope(), content)
    }

    @Test
    func `a letter in pieces is asked for one piece at a time`() async throws {
        let line = [Byte](utf8: String(repeating: "x", count: 98) + "\r\n")
        let piece = Array(repeatElement(line, count: 100).joined())
        let given = Atomic(0)
        let content = SMTP.Content { () async throws(SMTP.Content.Unreadable) -> [Byte]? in
            given.wrappingAdd(1, ordering: .relaxed).oldValue < 200 ? piece : nil
        }
        let letter = try Self.letter(content)
        let (result, visit) = await SMTP.Server().visited { client throws(SMTP.Error) in try await client.send(letter) }
        _ = try result.get()
        #expect(visit.letters.map(\.content.count) == [2_000_000])
        #expect(given.load(ordering: .relaxed) == 201)
    }

    @Test
    func `a letter that cannot be read to its end is never handed over`() async throws {
        let given = Atomic(0)
        let letter = try Self.letter(
            SMTP.Content { () async throws(SMTP.Content.Unreadable) -> [Byte]? in
                guard given.wrappingAdd(1, ordering: .relaxed).oldValue == 0 else { throw SMTP.Content.Unreadable() }
                return [Byte](utf8: "half\r\n")
            }
        )
        let (result, visit) = await SMTP.Server().visited { client throws(SMTP.Error) in try await client.send(letter) }
        #expect(result.error == .unreadable)
        #expect(visit.letters.isEmpty)
    }

    @Test(arguments: [("a\nb\r\n", IETF.RFC.`5321`.Content.Error.loneLineFeed), ("a\rb\r\n", .loneCarriageReturn)])
    func `a lone line break never reaches the server as a letter`(text: String, error: IETF.RFC.`5321`.Content.Error) async throws {
        let letter = try Letters.letter(text)
        let (result, visit) = await SMTP.Server().visited { client throws(SMTP.Error) in try await client.send(letter) }
        #expect(result.error == .content(error))
        #expect(visit.letters.isEmpty)
    }

    @Test
    func `a server that refuses in the middle of a letter is heard`() async throws {
        let line = [Byte](utf8: String(repeating: "x", count: 98) + "\r\n")
        let letter = try Self.letter(SMTP.Content(Array(repeatElement(line, count: 10_000).joined())))
        let server = SMTP.Server(faults: [.letter: .abort("552 5.3.4 too big")])
        let (result, _) = await server.visited { client throws(SMTP.Error) in try await client.send(letter) }
        #expect(result.error == .refused(.letter, try Letters.reply(552, "5.3.4 too big")))
    }

    @Test
    func `a letter stands in no description`() throws {
        let letter = try Letters.letter("Subject: private\r\n\r\nword\r\n")
        var dumped = ""
        dump(letter, to: &dumped)
        for text in ["\(letter)", String(reflecting: letter), dumped] {
            #expect(!text.contains("private"))
            #expect(!text.contains("source"))
        }
        #expect("\(letter.content)" == "<redacted>")
    }
}

extension `SMTP.Content Tests` {
    @Test
    func `eight bit content goes only to a server that offered to take it`() async throws {
        let letter = try Letters.letter("Subject: hello\r\n\r\né\r\n")
        let (offered, taken) = await SMTP.Server().visited { client throws(SMTP.Error) in try await client.send(letter) }
        _ = try offered.get()
        #expect(taken.letters.count == 1)

        let (result, visit) = await SMTP.Server(extensions: []).visited { client throws(SMTP.Error) in
            try await client.send(letter)
        }
        #expect(result.error == .content(.eightBitByte))
        #expect(visit.letters.isEmpty)
    }
}

extension `SMTP.Content Tests` {
    @Test
    func `the size is that of the bytes, or what the caller says of the pieces`() {
        let next: @Sendable () async throws(SMTP.Content.Unreadable) -> [Byte]? = { () async throws(SMTP.Content.Unreadable) in nil }
        #expect(SMTP.Content([Byte](utf8: "four")).size == 4)
        #expect(SMTP.Content(size: 9, pieces: next).size == 9)
        #expect(SMTP.Content(pieces: next).size == nil)
    }

    @Test
    func `a letter that ends inside a line break is not finished`() async throws {
        let letter = try Letters.letter("word\r")
        let (result, visit) = await SMTP.Server().visited { client async throws(SMTP.Error) -> [SMTP.Error] in
            var errors: [SMTP.Error] = []
            for _ in 0..<2 { do throws(SMTP.Error) { _ = try await client.send(letter) } catch { errors.append(error) } }
            return errors
        }
        #expect(try result.get() == [.content(.loneCarriageReturn), .lost(.closed)])
        #expect(visit.letters.isEmpty)
        #expect(!visit.commands.contains("QUIT"))
    }

    @Test(arguments: [
        (SMTP.Server.Fault.end, SMTP.Error.lost(.broken("closed"))), (.abort("250 taken"), .lost(.broken("closed"))),
    ])
    func `a connection that ends in the middle of a letter is lost`(fault: SMTP.Server.Fault, error: SMTP.Error) async throws {
        let line = [Byte](utf8: String(repeating: "x", count: 98) + "\r\n")
        let letter = try Self.letter(SMTP.Content(Array(repeatElement(line, count: 10_000).joined())))
        let server = SMTP.Server(faults: fault == .end ? [.content: .abort("354 go on")] : [.letter: fault])
        let (result, _) = await server.visited { client throws(SMTP.Error) in try await client.send(letter) }
        #expect(result.error == error)
    }
}
