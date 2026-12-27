import Byte
import IETF_RFC_4013
import IETF_RFC_4616
import IETF_RFC_4648
import IETF_RFC_4954
import IETF_RFC_5321
import IETF_RFC_5802
import Random
import Stream

extension SMTP.Wire where Reader: ~Copyable, Writer: ~Copyable {
    mutating func authenticate(
        by method: SMTP.Method,
        named name: IETF.RFC.`4954`.Mechanism,
        random: some Random.Generator
    ) async throws(SMTP.Error) {
        switch method {
        case .plain(let user, let password):
            let message = IETF.RFC.`4616`.Message(authentication: user, password: password)
            try close(await begin(name, [Byte](message)))

        case .login(let user, let password):
            _ = try challenge(await ask(Self.line(name)))
            _ = try challenge(await answer([Byte](utf8: user.value)))
            try close(await answer([Byte](utf8: password.value)))

        case .scram(let mechanism, let user, let password):
            try await prove(user, password, by: mechanism, named: name, random: random)

        case .bearer(let user, let token):
            guard !user.value.utf8.contains(1) else { throw .credential }
            let reply = try await begin(name, [Byte](utf8: "user=\(user.value)\u{1}auth=Bearer \(token.value)\u{1}\u{1}"))
            try close(reply.code.class == .positiveIntermediate ? await answer([]) : reply)
        }
    }

    private mutating func prove(
        _ user: IETF.RFC.`4616`.Part,
        _ password: IETF.RFC.`4616`.Password,
        by mechanism: IETF.RFC.`5802`.Mechanism,
        named name: IETF.RFC.`4954`.Mechanism,
        random: some Random.Generator
    ) async throws(SMTP.Error) {
        let (first, secret) = try Self.opening(user, password, nonce: Self.nonce(from: random))
        let answered = try challenge(await begin(name, [Byte](utf8: first.text)))
        let exchange: IETF.RFC.`5802`.Exchange
        let keys: IETF.RFC.`5802`.Keys
        do throws(IETF.RFC.`5802`.Error) {
            let server = try IETF.RFC.`5802`.Message.Server.First(String(decoding: answered, as: UTF8.self))
            guard SMTP.Mechanism.bears(iterations: server.iterations) else { throw .value("i") }
            keys = try mechanism.keys(password: secret, salt: server.salt, iterations: server.iterations)
            let final = try mechanism.final(after: first, server, keys: keys)
            exchange = IETF.RFC.`5802`.Exchange(first: first, server: server, final: final)
        } catch {
            isOpen = false
            throw .impostor
        }
        let proof = try challenge(await answer([Byte](utf8: exchange.final.text)))
        guard Self.isSigned(proof, by: mechanism, for: exchange, keys: keys) else {
            isOpen = false
            throw .impostor
        }
        try close(await answer([]))
    }

    private static func opening(
        _ user: IETF.RFC.`4616`.Part,
        _ password: IETF.RFC.`4616`.Password,
        nonce: String
    ) throws(SMTP.Error) -> (IETF.RFC.`5802`.Message.Client.First, IETF.RFC.`4013`.Prepared) {
        do {
            let name = try IETF.RFC.`5802`.Name(IETF.RFC.`4013`.Prepared(user.value).value)
            let first = try IETF.RFC.`5802`.Message.Client.First(user: name, nonce: IETF.RFC.`5802`.Nonce(nonce))
            return (first, try IETF.RFC.`4013`.Prepared(password.value))
        } catch {
            throw .credential
        }
    }

    private static func isSigned(
        _ proof: [Byte],
        by mechanism: IETF.RFC.`5802`.Mechanism,
        for exchange: IETF.RFC.`5802`.Exchange,
        keys: IETF.RFC.`5802`.Keys
    ) -> Bool {
        do throws(IETF.RFC.`5802`.Error) {
            let final = try IETF.RFC.`5802`.Message.Server.Final(String(decoding: proof, as: UTF8.self))
            return mechanism.verify(final, for: exchange, keys: keys)
        } catch {
            return false
        }
    }

    private static func nonce(from random: some Random.Generator) throws(SMTP.Error) -> String {
        var random = random
        var bytes = [UInt8](repeating: 0, count: 18)
        do throws(Random.Error) {
            var span = bytes.mutableSpan
            var raw = span.mutableBytes
            try random.fill(&raw)
        } catch {
            throw .random
        }
        return bytes.map(Byte.init(bitPattern:)).base64.encoded()
    }
}

extension SMTP.Wire where Reader: ~Copyable, Writer: ~Copyable {
    private static func line(_ mechanism: IETF.RFC.`4954`.Mechanism) -> [Byte] {
        [Byte](utf8: "AUTH \(mechanism.name)\r\n")
    }

    private mutating func begin(
        _ mechanism: IETF.RFC.`4954`.Mechanism,
        _ initial: [Byte]
    ) async throws(SMTP.Error) -> IETF.RFC.`5321`.Reply {
        let line: [Byte]
        do throws(IETF.RFC.`4954`.Line.Error) {
            line = try [Byte](IETF.RFC.`4954`.Auth(mechanism, initial: .init(initial)))
        } catch {
            _ = try challenge(await ask(Self.line(mechanism)))
            return try await answer(initial)
        }
        return try await ask(line)
    }

    private mutating func answer(_ bytes: [Byte]) async throws(SMTP.Error) -> IETF.RFC.`5321`.Reply {
        let line: [Byte]
        do throws(IETF.RFC.`4954`.Line.Error) {
            line = try [Byte](IETF.RFC.`4954`.Answer.response(.init(bytes)))
        } catch {
            isOpen = false
            throw .credential
        }
        return try await ask(line)
    }

    private mutating func challenge(_ reply: IETF.RFC.`5321`.Reply) throws(SMTP.Error) -> [Byte] {
        do throws(IETF.RFC.`4954`.Challenge.Error) {
            return try IETF.RFC.`4954`.Challenge(reply).bytes
        } catch {
            throw judge(reply, at: .authentication)
        }
    }

    private mutating func close(_ reply: IETF.RFC.`5321`.Reply) throws(SMTP.Error) {
        guard reply.code.class == .positiveCompletion else { throw judge(reply, at: .authentication) }
    }
}
