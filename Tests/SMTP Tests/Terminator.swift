#if os(Linux)
    import Byte
    import IO
    import Process
    import SMTP
    import Socket
    import Socket_Event
    import Stream
    import Stream_Test_Support
    import Thread_Event_Stream

    struct Terminator: ~Copyable {
        let port: IETF.RFC.`768`.Port

        let trust: TLS.Trust

        let server: Task<Void, any Swift.Error>

        var end: Socket.Connection?

        struct Unavailable: Swift.Error {
            let output: String
        }

        static let script = """
            d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
            openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 2 -subj /CN=server.test \\
              -addext subjectAltName=DNS:server.test -keyout "$d/key" -out "$d/chain" 2>/dev/null
            cat "$d/chain"
            exec 3<>"/dev/tcp/127.0.0.1/$2"
            timeout 50 openssl s_server -accept "127.0.0.1:$1" -naccept 1 -tls1_3 -brief -cert "$d/chain" -key "$d/key" \\
              <&3 >&3 2>/dev/null &
            exec 3>&-
            until grep -q "0100007F:$(printf %04X "$1") 00000000:0000 0A" /proc/net/tcp; do
              kill -0 $! || exit 1
              sleep 0.01
            done
            echo READY
            wait
            """

        init(io: IO<Socket.Capabilities>) async throws {
            let spare = try await Self.listen(io: io)
            let port = try Self.port(of: spare)
            await spare.close()
            let listener = try await Self.listen(io: io)
            let inner = try Self.port(of: listener)
            let (answers, answer) = AsyncStream.makeStream(of: [UInt8].self)
            let configuration = Process.Spawn.Configuration(
                executable: "bash",
                arguments: ["-c", Self.script, "bash", "\(port.rawValue)", "\(inner.rawValue)"],
                stdout: .pipe
            )
            let server = Task<Void, any Swift.Error> {
                defer { answer.finish() }
                _ = try await Process.Spawn.running(configuration) { child throws in
                    guard var reader = child.output.take() else { throw Unavailable(output: "no standard output") }
                    var said: [UInt8] = []
                    var ended = false
                    while !ended, !String(decoding: said, as: UTF8.self).contains("READY\n") {
                        let next = try await Stream.Laws.read(once: &reader, maximum: 4096)
                        said += next.bytes.map { UInt8(bitPattern: $0) }
                        ended = next.ended
                    }
                    answer.yield(said)
                    try await child.exited()
                    await reader.close()
                }
            }
            var iterator = answers.makeAsyncIterator()
            let output = await iterator.next() ?? []
            guard String(decoding: output, as: UTF8.self).contains("READY\n") else {
                throw Unavailable(output: String(decoding: output, as: UTF8.self))
            }
            let trust = try TLS.Trust(pem: output)
            let accepted = try await listener.accept()
            let connection = accepted.connection
            self.port = port
            self.trust = trust
            self.server = server
            self.end = consume connection
        }

        static func listen(io: IO<Socket.Capabilities>) async throws -> Socket.Listener {
            try await Socket.Listener(on: .ipv4(.loopback(port: 0)), io: io)
        }

        static func port(of listener: borrowing Socket.Listener) throws -> IETF.RFC.`768`.Port {
            guard case .ipv4(let address)? = try listener.address else { throw Unavailable(output: "no address") }
            return address.port
        }
    }

    struct Chunks: Stream.Decoder, Sendable {
        mutating func decode(_ input: Span<Byte>) -> sending Stream.Decoded<[Byte]> {
            input.isEmpty ? .more(consumed: 0) : .message(input.indices.map { input[$0] }, consumed: input.count)
        }

        mutating func end(_ rest: Span<Byte>) -> sending [Byte]? { nil }
    }

    func pump<Reader: Stream.Reader & Sendable & ~Copyable, Writer: Stream.Writer & Sendable & ~Copyable>(
        _ reader: inout Reader?,
        _ writer: inout Writer?
    ) async where Reader.End == Void, Writer.End == Void {
        guard let reader = reader.take(), var writer = writer.take() else { return }
        var chunks = Stream.Messages(reader, Chunks(), limit: 65_536)
        do {
            while let chunk = try await chunks.next() { try await writer.write(chunk.span) }
            try await writer.finish()
        } catch {}
        await chunks.surrender().close()
    }
#endif
