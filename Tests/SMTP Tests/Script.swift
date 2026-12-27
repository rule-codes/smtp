import Kernel
import Random
import SMTP
import SMTP_Test_Support

enum Script {
    static func played<Value: Sendable>(
        _ replies: [String],
        isCut: Bool = false,
        security: SMTP.Security = .none,
        by mechanisms: [SMTP.Mechanism] = SMTP.Mechanism.allCases,
        random: some Random.Generator = Random.System(),
        _ work: (SMTP.Client) async throws(SMTP.Error) -> Value
    ) async throws -> (result: Result<Value, SMTP.Error>, heard: [String]) {
        let ends = Stream.Memory.pair(capacity: 1_000_000)
        let text = [Byte](utf8: replies.map { "\($0)\r\n" }.joined())
        var writer = ends.second.writer
        try await writer.write(text.span)
        if isCut { await writer.close() } else { try await writer.finish() }
        let host = try IETF.RFC.`5321`.Host("home.test")
        let result: Result<Value, SMTP.Error>
        do throws(SMTP.Error) {
            let client = try await SMTP.Client.open(
                over: ends.first,
                as: host,
                security: security,
                exposure: .anywhere,
                by: mechanisms,
                random: random
            )
            do throws(SMTP.Error) { result = .success(try await work(client)) } catch { result = .failure(error) }
            await client.quit()
        } catch {
            result = .failure(error)
        }
        var reader = ends.second.reader
        return (result, Self.lines(of: await Stream.Laws.collect(&reader)))
    }

    static func answers(
        of server: SMTP.Server,
        to lines: [String],
        from step: SMTP.Step = .greeting
    ) async throws -> (answers: [String], visit: SMTP.Server.Visit) {
        let ends = Stream.Memory.pair(capacity: 1_000_000)
        try await ends.first.writer.finish([Byte](utf8: lines.map { "\($0)\r\n" }.joined()).span, ())
        var end: Stream.Memory.Duplex? = ends.second
        let visit = await server.serve(&end, from: step)
        var reader = ends.first.reader
        return (Self.lines(of: await Stream.Laws.collect(&reader)), visit)
    }

    static func challenge(_ text: String) throws -> String {
        String(String(decoding: try [Byte](IETF.RFC.`4954`.Challenge([Byte](utf8: text))), as: UTF8.self).dropLast())
    }

    static func response(_ text: String) throws -> String {
        String(String(decoding: try [Byte](IETF.RFC.`4954`.Answer.response(.init([Byte](utf8: text)))), as: UTF8.self).dropLast())
    }

    private static func lines<Failure: Swift.Error>(of got: Stream.Laws.Got<Failure>) -> [String] {
        String(decoding: got.bytes, as: UTF8.self).split(separator: "\r\n").map(String.init)
    }
}

struct Repeated: Random.Generator {
    let byte: UInt8?

    mutating func fill(_ bytes: inout MutableRawSpan) throws(Random.Error) {
        guard let byte else { throw .entropyNotReady }
        for offset in bytes.byteOffsets { bytes.storeBytes(of: byte, toByteOffset: offset, as: UInt8.self) }
    }
}
