#if os(Linux)
    import IETF_RFC_1123
    import IO
    import SMTP
    import SMTP_Test_Support
    import Socket
    import Socket_Event
    import Testing

    @Suite struct `SMTP.Client.open Tests` {
        static let server = SMTP.Server(extensions: ["AUTH PLAIN SCRAM-SHA-256"], passwords: ["me": "s3cret-word"])

        static func security(_ terminator: borrowing Terminator) throws -> (TLS.Client, IETF.RFC.`9525`.Reference) {
            (TLS.Client(verification: .trusted(terminator.trust)), .dns(try IETF.RFC.`1123`.Domain("server.test")))
        }

        static func use(_ client: SMTP.Client) async throws -> SMTP.Receipt {
            try await client.authenticate(Letters.password())
            let receipt = try await client.send(Letters.letter(to: ["ann@mail.test", "bob@mail.test"]))
            await client.quit()
            return receipt
        }

        @Test
        func `over a socket with TLS from the start a client signs in and hands over a letter`() async throws {
            let io = try IO.platform()
            var terminator = try await Terminator(io: io)
            let (tls, reference) = try Self.security(terminator)
            var end = terminator.end.take()
            async let visit = Self.server.serve(&end)
            let client = try await SMTP.Client.open(
                over: Socket.connect(to: .ipv4(.loopback(port: terminator.port)), io: io),
                as: .init("home.test"),
                security: .immediate(tls, to: reference)
            )
            let receipt = try await Self.use(client)
            let seen = await visit
            #expect(receipt.recipients.map(\.isAccepted) == [true, true])
            #expect(seen.users == ["me"])
            #expect(seen.letters.map(\.content) == [[Byte](utf8: "Subject: hello\r\n\r\nGood day.\r\n")])
        }

        @Test
        func `after STARTTLS the client greets again and trusts nothing it heard before`() async throws {
            let io = try IO.platform()
            var terminator = try await Terminator(io: io)
            let (tls, reference) = try Self.security(terminator)
            var end = terminator.end.take()
            let port = terminator.port
            let listener = try await Terminator.listen(io: io)
            let front = try Terminator.port(of: listener)
            let socket = try await Socket.connect(to: .ipv4(.loopback(port: front)), io: io)
            let accepted = try await listener.accept()
            let connection = accepted.connection
            var outer: Socket.Connection? = consume connection
            async let before = SMTP.Server(extensions: ["STARTTLS", "AUTH LOGIN"]).serve(&outer) { upgraded in
                let inner: Socket.Connection
                do throws(Socket.Failure) { inner = try await Socket.connect(to: .ipv4(.loopback(port: port)), io: io) } catch {
                    return await upgraded.close()
                }
                var from: Stream.Prefixed<Socket.Reader>? = consume upgraded.reader
                var forth: Socket.Writer? = consume upgraded.writer
                var back: Socket.Reader? = consume inner.reader
                var to: Socket.Writer? = consume inner.writer
                async let sent: Void = pump(&from, &to)
                await pump(&back, &forth)
                await sent
            }
            async let after = Self.server.serve(&end, from: .hello)
            let client = try await SMTP.Client.open(
                over: socket,
                as: .init("home.test"),
                security: .demanded(tls, to: reference)
            )
            _ = try await Self.use(client)
            #expect(await before.commands == ["EHLO home.test", "STARTTLS"])
            let seen = await after
            #expect(seen.commands.prefix(2) == ["EHLO home.test", "AUTH SCRAM-SHA-256"])
            #expect(seen.users == ["me"])
            #expect(seen.letters.count == 1)
        }

        @Test
        func `a server that refuses inside TLS ends the opening`() async throws {
            let io = try IO.platform()
            var terminator = try await Terminator(io: io)
            let (tls, reference) = try Self.security(terminator)
            var end = terminator.end.take()
            async let visit = SMTP.Server(faults: [.greeting: .reply("554 not today")]).serve(&end)
            let socket = try await Socket.connect(to: .ipv4(.loopback(port: terminator.port)), io: io)
            let host = try IETF.RFC.`5321`.Host("home.test")
            let closes = Watched.Closes()
            let stream = Stream.Duplex(
                reader: Watched.Reader(below: socket.reader, closes: closes),
                writer: Watched.Writer(below: socket.writer, closes: closes)
            )
            var failure: SMTP.Error?
            do throws(SMTP.Error) {
                _ = try await SMTP.Client.open(over: stream, as: host, security: .immediate(tls, to: reference))
            } catch { failure = error }
            #expect(failure == .refused(.greeting, try Letters.reply(554, "not today")))
            #expect(closes.total == 2)
            #expect(await visit.commands.isEmpty)
        }

        @Test
        func `a certificate for another name ends the opening`() async throws {
            let io = try IO.platform()
            var terminator = try await Terminator(io: io)
            let (tls, _) = try Self.security(terminator)
            var end = terminator.end.take()
            async let visit = Self.server.serve(&end)
            let socket = try await Socket.connect(to: .ipv4(.loopback(port: terminator.port)), io: io)
            let host = try IETF.RFC.`5321`.Host("home.test")
            let other = IETF.RFC.`9525`.Reference.dns(try IETF.RFC.`1123`.Domain("other.test"))
            var failure: SMTP.Error?
            do throws(SMTP.Error) {
                _ = try await SMTP.Client.open(
                    over: socket,
                    as: host,
                    security: .immediate(tls, to: other)
                )
            } catch { failure = error }
            #expect(failure == .tls(.certificate(.identity)))
            #expect(failure?.retry == .pointless)
            #expect(await visit.commands.isEmpty)
        }
    }
#endif
