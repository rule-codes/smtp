import SMTP
import SMTP_Test_Support
import Testing

@Suite struct `SMTP.Server Tests` {
    static let server = SMTP.Server(
        extensions: ["AUTH LOGIN PLAIN XOAUTH2 SCRAM-SHA-1 SCRAM-SHA-256"],
        passwords: ["me": "s3cret-word"],
        tokens: ["me": "t0ken"]
    )

    @Test
    func `each command gets the answer of its RFC`() async throws {
        let (answers, visit) = try await Script.answers(
            of: SMTP.Server(),
            to: ["HELO home.test", "NOOP", "VRFY ann", "HELP", "what", "RSET", "QUIT", "NOOP"]
        )
        #expect(
            answers == [
                "220 mail.test ready", "250 mail.test", "250 mail.test", "502 5.5.1 not here", "502 5.5.1 not here",
                "500 5.5.2 not understood", "250 2.0.0 forgotten", "221 2.0.0 bye",
            ]
        )
        #expect(visit.commands == ["HELO home.test", "NOOP", "VRFY ann", "HELP", "what", "RSET", "QUIT"])
    }

    @Test
    func `the extensions follow the name of the server`() async throws {
        let (answers, _) = try await Script.answers(of: SMTP.Server(extensions: ["8BITMIME", "SIZE 5"]), to: ["ehlo home.test"], from: .hello)
        #expect(answers == ["250-mail.test", "250-8BITMIME", "250 SIZE 5"])
        let (bare, _) = try await Script.answers(of: SMTP.Server(extensions: []), to: ["EHLO home.test"], from: .hello)
        #expect(bare == ["250 mail.test"])
    }

    @Test
    func `a command out of its order is refused, and a letter needs a sender and a recipient`() async throws {
        let (answers, visit) = try await Script.answers(
            of: SMTP.Server(),
            to: ["MAIL FROM:<>", "HELO home.test", "RCPT TO:<ann@mail.test>", "MAIL FROM:<>", "DATA", "RCPT TO:<ann@mail.test>", "DATA", "word", ".", "DATA"],
            from: .hello
        )
        let refused = "503 5.5.1 bad sequence of commands"
        #expect(answers == [refused, "250 mail.test", refused, "250 2.1.0 ok", refused, "250 2.1.5 ok", "354 go on", "250 2.0.0 taken", refused])
        #expect(visit.letters.map(\.content) == [[Byte](utf8: "word\r\n")])
        #expect(visit.letters.first?.envelope == (try Letters.envelope()))
    }

    @Test
    func `a stream that was taken is not served`() async {
        var none: Stream.Memory.Duplex?
        let visit = await SMTP.Server().serve(&none)
        #expect(visit.commands.isEmpty && visit.users.isEmpty && visit.letters.isEmpty)
    }

    @Test
    func `STARTTLS without an upgrade ends the visit`() async throws {
        let (answers, visit) = try await Script.answers(of: SMTP.Server(extensions: ["STARTTLS"]), to: ["STARTTLS", "NOOP"])
        #expect(answers == ["220 mail.test ready", "220 go ahead"])
        #expect(visit.commands == ["STARTTLS"])
    }

    @Test
    func `a letter with a lone line break ends the visit`() async throws {
        let (answers, visit) = try await Script.answers(
            of: SMTP.Server(),
            to: ["HELO home.test", "MAIL FROM:<>", "RCPT TO:<ann@mail.test>", "DATA", "a\nb", ".", "QUIT"],
            from: .hello
        )
        #expect(answers.last == "354 go on")
        #expect(visit.letters.isEmpty)
    }

    @Test
    func `a line past the limit ends the visit`() async throws {
        let (answers, visit) = try await Script.answers(of: SMTP.Server(), to: [String(repeating: "x", count: 70_000), "NOOP"], from: .hello)
        #expect(answers.isEmpty)
        #expect(visit.commands.isEmpty)
    }

    static let refused = "535 5.7.8 not signed in"

    static func signedIn(_ lines: [String]) async throws -> (answers: [String], users: [String]) {
        let (answers, visit) = try await Script.answers(of: Self.server, to: lines, from: .hello)
        return (answers, visit.users)
    }

    @Test
    func `a sign-in that is no AUTH, or by a mechanism the server lacks, is refused`() async throws {
        #expect(try await Self.signedIn(["AUTH", "AUTH CRAM-MD5"]) == (["501 5.5.4 not understood", "504 5.5.4 unknown mechanism"], []))
    }

    @Test
    func `a password goes by PLAIN with the command or after it`() async throws {
        let right = try Script.response("\0me\0s3cret-word")
        #expect(try await Self.signedIn(["AUTH PLAIN \(right)"]) == (["235 2.7.0 signed in"], ["me"]))
        #expect(try await Self.signedIn(["AUTH PLAIN", right]) == (["334 ", "235 2.7.0 signed in"], ["me"]))
        #expect(try await Self.signedIn(["AUTH PLAIN \(try Script.response("me"))"]) == ([Self.refused], []))
        #expect(try await Self.signedIn(["AUTH PLAIN", "*"]) == (["334 ", Self.refused], []))
    }

    @Test(arguments: [["*"], ["bWU=", "*"], ["bWU=", "?"]])
    func `a sign-in by LOGIN that is broken off is refused`(lines: [String]) async throws {
        let (answers, users) = try await Self.signedIn(["AUTH LOGIN"] + lines)
        #expect(answers.last == Self.refused)
        #expect(users.isEmpty)
    }

    @Test
    func `a sign-in by XOAUTH2 that is broken off is refused`() async throws {
        #expect(try await Self.signedIn(["AUTH XOAUTH2", "*"]) == (["334 ", Self.refused], []))
    }

    @Test
    func `a sign-in by SCRAM that is broken off, wrong or by a stranger is refused`() async throws {
        let first = try Script.response("n,,n=me,r=abc")
        #expect(try await Self.signedIn(["AUTH SCRAM-SHA-1", "*"]).answers == ["334 ", Self.refused])
        #expect(try await Self.signedIn(["AUTH SCRAM-SHA-1 \(try Script.response("nonsense"))"]).answers == [Self.refused])
        #expect(try await Self.signedIn(["AUTH SCRAM-SHA-1 \(try Script.response("n,,n=you,r=abc"))"]).answers == [Self.refused])
        #expect(try await Self.signedIn(["AUTH SCRAM-SHA-1 \(first)", "*"]).answers.last == Self.refused)
        let wrong = try Script.response("c=biws,r=abcserver,p=AAAA")
        #expect(try await Self.signedIn(["AUTH SCRAM-SHA-1 \(first)", wrong]).answers.last == Self.refused)
    }
}
