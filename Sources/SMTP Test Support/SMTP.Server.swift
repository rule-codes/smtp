public import SMTP

extension SMTP {
    public struct Server: Sendable {
        public var extensions: [String]

        public var passwords: [String: String]

        public var tokens: [String: String]

        public var refusals: [String: String]

        public var faults: [SMTP.Step: Fault]

        public var onSilence: @Sendable () -> Void = {}

        public init(
            extensions: [String] = ["PIPELINING", "8BITMIME", "SIZE 1000000"],
            passwords: [String: String] = [:],
            tokens: [String: String] = [:],
            refusals: [String: String] = [:],
            faults: [SMTP.Step: Fault] = [:]
        ) {
            self.extensions = extensions
            self.passwords = passwords
            self.tokens = tokens
            self.refusals = refusals
            self.faults = faults
        }
    }
}

extension SMTP.Server {
    public func serve<Reader: Stream.Reader & Sendable & ~Copyable, Writer: Stream.Writer & Sendable & ~Copyable>(
        _ stream: inout Stream.Duplex<Reader, Writer>?,
        from step: SMTP.Step = .greeting,
        upgrading upgrade: (consuming Stream.Duplex<Stream.Prefixed<Reader>, Writer>) async -> Void = { await $0.close() }
    ) async -> Visit where Reader.End == Void, Writer.End == Void {
        guard let stream = stream.take() else { return Visit() }
        var talk = Talk(stream, onSilence: onSilence)
        if step == .greeting { _ = await talk.say("220 mail.test ready", unless: faults[.greeting]) }
        while let bytes = await talk.next() {
            let line = String(String(decoding: bytes, as: UTF8.self).prefix { !$0.isNewline })
            let verb = line.prefix { $0 != " " }.uppercased()
            talk.visit.commands.append(verb == "AUTH" ? line.split(separator: " ").prefix(2).joined(separator: " ") : line)
            switch verb {
            case "STARTTLS":
                guard await talk.say("220 go ahead", unless: faults[.upgrade]) else { continue }
                let visit = talk.visit
                await upgrade(talk.surrender())
                return visit

            case "AUTH": await authenticate(bytes, &talk)
            default: await answer(bytes, &talk)
            }
        }
        let visit = talk.visit
        await talk.surrender().close()
        return visit
    }
}

extension SMTP.Server {
    private func answer<Reader: ~Copyable, Writer: ~Copyable>(_ line: [Byte], _ talk: inout Talk<Reader, Writer>) async {
        let command: IETF.RFC.`5321`.Command
        do throws(IETF.RFC.`5321`.Command.Error) { command = try IETF.RFC.`5321`.Command(ascii: line) } catch {
            return await talk.say("500 5.5.2 not understood")
        }
        guard talk.session.allows(command) else { return await talk.say("503 5.5.1 bad sequence of commands") }
        switch command {
        case .ehlo:
            let lines = ["mail.test"] + extensions
            let text = lines.dropLast().map { "250-\($0)\r\n" }.joined() + "250 \(lines.last ?? "")"
            guard await talk.say(text, unless: faults[.hello]) else { return }
            await talk.accept(command)

        case .mail:
            guard await talk.say("250 2.1.0 ok", unless: faults[.sender]) else { return }
            await talk.accept(command)

        case .rcpt(let path, _):
            let mailbox = String("\(path)".dropFirst().dropLast())
            let refusal = refusals[mailbox].map(Fault.reply) ?? faults[.recipient]
            guard await talk.say("250 2.1.5 ok", unless: refusal) else { return }
            await talk.accept(command)

        case .data: await take(&talk)

        case .rset:
            await talk.accept(command)
            await talk.say("250 2.0.0 forgotten")

        case .quit:
            await talk.accept(command)
            await talk.say("221 2.0.0 bye")
            talk.isOver = true

        case .helo:
            await talk.accept(command)
            await talk.say("250 mail.test")

        case .noop: await talk.say("250 mail.test")
        case .vrfy, .expn, .help: await talk.say("502 5.5.1 not here")
        }
    }

    private func take<Reader: ~Copyable, Writer: ~Copyable>(_ talk: inout Talk<Reader, Writer>) async {
        guard await talk.say("354 go on", unless: faults[.content]) else { return }
        if case .abort = faults[.letter] {
            _ = await talk.next()
            _ = await talk.say("", unless: faults[.letter])
            return
        }
        await talk.accept(.data)
        talk.messages.decoder.isContent = true
        guard let content = await talk.next() else { return }
        let envelope: IETF.RFC.`5321`.Envelope
        do throws(IETF.RFC.`5321`.Session.Error) {
            envelope = try talk.session.endData()
        } catch {
            return await talk.say("503 5.5.1 bad sequence of commands")
        }
        let received = Received(envelope: envelope, content: content)
        guard await talk.say("250 2.0.0 taken", unless: faults[.letter]) else { return }
        talk.visit.letters.append(received)
    }
}

extension SMTP.Server {
    func authenticate<Reader: ~Copyable, Writer: ~Copyable>(_ line: [Byte], _ talk: inout Talk<Reader, Writer>) async {
        let auth: IETF.RFC.`4954`.Auth
        do throws(IETF.RFC.`4954`.Auth.Error) { auth = try IETF.RFC.`4954`.Auth(ascii: line) } catch {
            return await talk.say("501 5.5.4 not understood")
        }
        if let fault = faults[.authentication] {
            _ = await talk.say("", unless: fault)
            return
        }
        let user: String?
        switch auth.mechanism.name {
        case SMTP.Mechanism.login.name: user = await login(&talk)
        case SMTP.Mechanism.scramSHA256.name: user = await prove(auth, by: IETF.RFC.`7677`.Mechanism.sha256, &talk)
        case SMTP.Mechanism.scramSHA1.name: user = await prove(auth, by: .sha1, &talk)
        case SMTP.Mechanism.plain.name: user = await plain(auth, &talk)
        case SMTP.Mechanism.xoauth2.name: user = await token(auth, &talk)
        default: return await talk.say("504 5.5.4 unknown mechanism")
        }
        guard let user else { return await talk.say("535 5.7.8 not signed in") }
        talk.visit.users.append(user)
        await talk.say("235 2.7.0 signed in")
    }

    private func login<Reader: ~Copyable, Writer: ~Copyable>(_ talk: inout Talk<Reader, Writer>) async -> String? {
        guard let user = await ask("Username:", &talk), let password = await ask("Password:", &talk) else { return nil }
        return passwords[user] == password ? user : nil
    }

    private func plain<Reader: ~Copyable, Writer: ~Copyable>(
        _ auth: IETF.RFC.`4954`.Auth,
        _ talk: inout Talk<Reader, Writer>
    ) async -> String? {
        guard let bytes = await initial(auth, &talk) else { return nil }
        do throws(IETF.RFC.`4616`.Message.Error) {
            let message = try IETF.RFC.`4616`.Message(utf8: bytes)
            return passwords[message.authentication.value] == message.password.value ? message.authentication.value : nil
        } catch {
            return nil
        }
    }

    private func token<Reader: ~Copyable, Writer: ~Copyable>(
        _ auth: IETF.RFC.`4954`.Auth,
        _ talk: inout Talk<Reader, Writer>
    ) async -> String? {
        guard let bytes = await initial(auth, &talk) else { return nil }
        let text = String(decoding: bytes, as: UTF8.self)
        if let known = tokens.first(where: { text == "user=\($0.key)\u{1}auth=Bearer \($0.value)\u{1}\u{1}" }) { return known.key }
        _ = await ask("{\"status\":\"400\"}", &talk)
        return nil
    }

    private func prove<Reader: ~Copyable, Writer: ~Copyable>(
        _ auth: IETF.RFC.`4954`.Auth,
        by mechanism: IETF.RFC.`5802`.Mechanism,
        _ talk: inout Talk<Reader, Writer>
    ) async -> String? {
        guard let opening = await initial(auth, &talk) else { return nil }
        do {
            let first = try IETF.RFC.`5802`.Message.Client.First(String(decoding: opening, as: UTF8.self))
            guard let password = passwords[first.user.value] else { return nil }
            let salt = [Byte](utf8: "salt of the server")
            let server = try IETF.RFC.`5802`.Message.Server.First(
                nonce: IETF.RFC.`5802`.Nonce("\(first.nonce.text)server"),
                salt: salt,
                iterations: 4096
            )
            guard let answer = await ask(server.text, &talk) else { return nil }
            let exchange = IETF.RFC.`5802`.Exchange(first: first, server: server, final: try .init(answer))
            let credential = try mechanism.credential(password: try .init(password), salt: salt, iterations: 4096)
            guard mechanism.verify(exchange, credential: credential) else { return nil }
            let signature = mechanism.final(for: exchange, credential: credential).text
            return await ask(signature, &talk) == nil ? nil : first.user.value
        } catch {
            return nil
        }
    }

    private func initial<Reader: ~Copyable, Writer: ~Copyable>(
        _ auth: IETF.RFC.`4954`.Auth,
        _ talk: inout Talk<Reader, Writer>
    ) async -> [Byte]? {
        guard let initial = auth.initial else { return await ask("", &talk).map { [Byte](utf8: $0) } }
        return initial.bytes
    }

    private func ask<Reader: ~Copyable, Writer: ~Copyable>(
        _ text: String,
        _ talk: inout Talk<Reader, Writer>
    ) async -> String? {
        do throws(IETF.RFC.`4954`.Line.Error) {
            let challenge = try [Byte](IETF.RFC.`4954`.Challenge([Byte](utf8: text)))
            await talk.say(String(decoding: challenge.dropLast(2), as: UTF8.self))
            guard let line = await talk.next(), case .response(let response) = try IETF.RFC.`4954`.Answer(ascii: line) else {
                return nil
            }
            return String(decoding: response.bytes, as: UTF8.self)
        } catch {
            return nil
        }
    }
}

extension SMTP.Server {
    public func visited<Value: Sendable>(
        security: SMTP.Security = .none,
        exposure: SMTP.Exposure = .encrypted,
        by mechanisms: [SMTP.Mechanism] = SMTP.Mechanism.allCases,
        clock: some Clock.`Protocol`<Duration> = ContinuousClock(),
        _ work: (SMTP.Client) async throws(SMTP.Error) -> Value
    ) async -> (result: Result<Value, SMTP.Error>, visit: Visit) {
        let ends = Stream.Memory.pair()
        var end: Stream.Memory.Duplex? = ends.second
        async let visit = serve(&end)
        let result: Result<Value, SMTP.Error>
        do throws(SMTP.Error) {
            let host: IETF.RFC.`5321`.Host
            do throws(IETF.RFC.`5321`.Host.Error) { host = try .init("[127.0.0.1]") } catch { throw .command(.invalidHost(error)) }
            let client = try await SMTP.Client.open(
                over: ends.first,
                as: host,
                security: security,
                exposure: exposure,
                by: mechanisms,
                clock: clock
            )
            do throws(SMTP.Error) { result = .success(try await work(client)) } catch { result = .failure(error) }
            await client.quit()
        } catch {
            result = .failure(error)
        }
        return (result, await visit)
    }
}
