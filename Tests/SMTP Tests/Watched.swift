import SMTP
import SMTP_Test_Support
import Synchronization

enum Watched {
    final class Closes: Sendable {
        let count = Atomic(0)

        var total: Int { count.load(ordering: .relaxed) }
    }

    struct Reader<Below: Stream.Reader & Sendable & ~Copyable>: ~Copyable, Sendable, Stream.Reader {
        var below: Below

        let closes: Closes

        mutating func read(into output: inout OutputSpan<Byte>) async throws(Below.Failure) -> Below.End? {
            try await below.read(into: &output)
        }

        consuming func close() async {
            closes.count.wrappingAdd(1, ordering: .relaxed)
            await below.close()
        }
    }

    struct Writer<Below: Stream.Writer & Sendable & ~Copyable>: ~Copyable, Sendable, Stream.Writer {
        var below: Below

        let closes: Closes

        mutating func write(_ bytes: Span<Byte>) async throws(Below.Failure) { try await below.write(bytes) }

        consuming func finish(_ bytes: Span<Byte>, _ end: consuming Below.End) async throws(Below.Failure) { try await below.finish(bytes, end) }

        consuming func close() async {
            closes.count.wrappingAdd(1, ordering: .relaxed)
            await below.close()
        }
    }

    static func opened(
        _ replies: [String],
        security: SMTP.Security = .none,
        _ closes: Closes,
        _ work: (SMTP.Client) async throws -> Void = { _ in }
    ) async throws {
        let ends = Stream.Memory.pair()
        let peer = ends.second.reader
        try await ends.second.writer.finish([Byte](utf8: replies.map { "\($0)\r\n" }.joined()).span, ())
        let client = try await SMTP.Client.open(
            over: Stream.Duplex(
                reader: Reader(below: ends.first.reader, closes: closes),
                writer: Writer(below: ends.first.writer, closes: closes)
            ),
            as: .init("home.test"),
            security: security
        )
        try await work(client)
        await peer.close()
    }
}
