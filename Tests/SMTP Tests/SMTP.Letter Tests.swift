import SMTP
import SMTP_Test_Support
import Testing

@Suite struct `SMTP.Letter Tests` {
    static let opening = ["220 mail.test ready", "250 mail.test"]

    static func sent(_ letter: SMTP.Letter, _ replies: [String]) async throws -> (errors: [SMTP.Error?], heard: [String]) {
        let (result, heard) = try await Script.played(Self.opening + replies) { client async throws(SMTP.Error) -> [SMTP.Error?] in
            var errors: [SMTP.Error?] = []
            for _ in 0..<2 {
                do throws(SMTP.Error) {
                    _ = try await client.send(letter)
                    errors.append(nil)
                } catch { errors.append(error) }
            }
            return errors
        }
        return (try result.get(), heard)
    }

    @Test(arguments: [
        (["250 ok", "250 ok"], SMTP.Step.recipient), (["250 ok"], .sender),
    ])
    func `421 to a command ends the letter and the connection`(accepted: [String], step: SMTP.Step) async throws {
        let letter = try Letters.letter(to: ["ann@mail.test", "bob@mail.test", "cas@mail.test"])
        let replies = step == .sender ? ["421 closing"] : accepted + ["421 closing"]
        let (errors, heard) = try await Self.sent(letter, replies)
        #expect(errors == [.refused(step, try Letters.reply(421, "closing")), .lost(.closed)])
        #expect(heard.last?.hasPrefix(step == .sender ? "MAIL" : "RCPT TO:<bob@mail.test>") == true)
    }

    @Test(arguments: [
        ["354 go on"], ["250 ok", "354 go on"], ["250 ok", "250 ok", "250 ok"],
    ])
    func `a reply that does not belong to the command ends the connection`(replies: [String]) async throws {
        let (errors, _) = try await Self.sent(try Letters.letter(), replies)
        let last = try #require(replies.last)
        let reply = try Letters.reply(last == "250 ok" ? 250 : 354, String(last.dropFirst(4)))
        #expect(errors == [.unexpected(reply), .lost(.closed)])
    }

    @Test
    func `an intermediate reply after the last dot leaves the letter unconfirmed`() async throws {
        let (errors, _) = try await Self.sent(try Letters.letter(), ["250 ok", "250 ok", "354 go on", "354 go on"])
        #expect(errors == [.unconfirmed(.broken("354")), .lost(.closed)])
    }

    @Test
    func `a reply after the last dot that cannot be read leaves the letter unconfirmed`() async throws {
        let (errors, _) = try await Self.sent(try Letters.letter(), ["250 ok", "250 ok", "354 go on", "nonsense"])
        #expect(errors == [.unconfirmed(.broken("\(SMTP.Error.malformed(.invalidCode))")), .lost(.closed)])
    }

    @Test
    func `a connection that ends after the last dot is no longer used`() async throws {
        let (errors, heard) = try await Self.sent(try Letters.letter(), ["250 ok", "250 ok", "354 go on"])
        #expect(errors == [.unconfirmed(.closed), .lost(.closed)])
        #expect(heard.last == ".")
    }

    @Test(arguments: [["550 no", "550 no"], ["550 no"], ["550 no", "421 closing"]])
    func `a server that does not forget a refused letter gets no other`(replies: [String]) async throws {
        let (errors, heard) = try await Self.sent(try Letters.letter(), ["250 ok"] + replies)
        let recipient = SMTP.Recipient(try Letters.mailbox("ann@mail.test"), try Letters.reply(550, "no"))
        #expect(errors == [.undeliverable([recipient]), .lost(.closed)])
        #expect(heard.last == "RSET")
    }

    @Test
    func `content refused before it starts is forgotten and the connection goes on`() async throws {
        let (errors, heard) = try await Self.sent(
            try Letters.letter(),
            ["250 ok", "250 ok", "451 not now", "250 forgotten", "250 ok", "250 ok", "354 go on", "250 taken"]
        )
        #expect(errors == [.refused(.content, try Letters.reply(451, "not now")), nil])
        #expect(heard.filter { $0 == "RSET" }.count == 1)
    }

    @Test(arguments: [("SIZE 29", true), ("SIZE 28", false), ("SIZE 0", true), ("SIZE", true), ("SIZE many", true)])
    func `a letter is as large as the server's limit at most, and 0 or no number is no limit`(offer: String, fits: Bool) async throws {
        let letter = try Letters.letter()
        let (result, visit) = await SMTP.Server(extensions: [offer]).visited { client throws(SMTP.Error) in try await client.send(letter) }
        #expect(result.error == (fits ? nil : .oversized(limit: 28)))
        #expect(visit.letters.count == (fits ? 1 : 0))
        #expect(visit.commands[1] == (fits ? "MAIL FROM:<me@home.test> SIZE=29" : "QUIT"))
    }

    @Test
    func `a server that offers nothing is told nothing`() async throws {
        let letter = try Letters.letter()
        let (_, visit) = await SMTP.Server(extensions: []).visited { client throws(SMTP.Error) in try await client.send(letter) }
        #expect(visit.commands[1] == "MAIL FROM:<me@home.test>")
    }

    @Test
    func `a letter is written to its last dot`() async throws {
        let (errors, heard) = try await Self.sent(
            try Letters.letter("Subject: hello\r\n\r\n.word"),
            ["250 ok", "250 ok", "354 go on", "250 taken", "550 no"]
        )
        #expect(errors == [nil, .refused(.sender, try Letters.reply(550, "no"))])
        #expect(
            heard == [
                "EHLO home.test", "MAIL FROM:<me@home.test>", "RCPT TO:<ann@mail.test>", "DATA", "Subject: hello", "..word", ".",
                "MAIL FROM:<me@home.test>", "QUIT",
            ]
        )
    }

    @Test(arguments: [16_383, 16_384, 16_385, 40_000])
    func `a letter longer than one piece arrives whole`(count: Int) async throws {
        let text = String((0..<count).map { $0 % 80 == 78 ? "\r" : $0 % 80 == 79 ? "\n" : "x" }.map(Character.init)) + "\r\n"
        let content = [Byte](utf8: text.replacing("\r\r\n", with: "x\r\n"))
        let letter = SMTP.Letter(try Letters.envelope(), SMTP.Content(content))
        let (result, visit) = await SMTP.Server().visited { client throws(SMTP.Error) in try await client.send(letter) }
        _ = try result.get()
        #expect(visit.letters.map(\.content) == [content])
    }

    @Test
    func `a command longer than a line can hold is not sent`() async throws {
        let long = try IETF.RFC.`5321`.Parameter(ascii: [Byte](utf8: "X=" + String(repeating: "x", count: 500)))
        let plain = try Letters.letter()
        let letter = SMTP.Letter(
            try IETF.RFC.`5321`.Envelope(from: plain.envelope.reversePath, parameters: [long], to: plain.envelope.recipients),
            plain.content
        )
        let (errors, heard) = try await Self.sent(letter, ["221 bye"])
        #expect(errors == Array(repeating: .command(.tooLong("MAIL FROM:<me@home.test> X=\r\n".utf8.count + 500)), count: 2))
        #expect(heard == ["EHLO home.test", "QUIT"])
    }
}
