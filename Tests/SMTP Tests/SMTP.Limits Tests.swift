import Clock_Concurrency
import SMTP
import SMTP_Test_Support
import Synchronization
import Testing

@Suite struct `SMTP.Limits Tests` {
    @Test(arguments: [
        (SMTP.Step.greeting, IETF.RFC.`5321`.Timeout.greeting), (.hello, .command), (.sender, .mail), (.recipient, .recipient),
        (.content, .dataInitiation),
    ])
    func `a silent server is left when the time of the step is over`(step: SMTP.Step, timeout: IETF.RFC.`5321`.Timeout) async throws {
        #expect(try await Self.error(step, after: timeout) == .lost(.expired(timeout)))
    }

    @Test
    func `silence after the last dot leaves the letter unconfirmed`() async throws {
        #expect(try await Self.error(.letter, after: .dataTermination) == .unconfirmed(.expired(.dataTermination)))
    }

    @Test(arguments: [Duration(attoseconds: .max), .seconds(Int64.max), .seconds(3_153_600_000)])
    func `a limit no clock can reach is no limit`(limit: Duration) async throws {
        #expect(try await Self.opened(within: limit) == nil)
    }

    @Test(arguments: [Duration(attoseconds: .min), .seconds(-1), .zero])
    func `a limit that is over before it starts expires at once`(limit: Duration) async throws {
        #expect(try await Self.opened(within: limit) == .lost(.expired(.greeting)))
    }

    @Test
    func `a server that takes no more of a letter is left when the time of a piece is over`() async throws {
        let clock = Clock.Test()
        let ends = Stream.Memory.pair(capacity: 200)
        var replies = ends.second.writer
        try await replies.write([Byte](utf8: "220 ready\r\n250 mail.test\r\n250 ok\r\n250 ok\r\n354 go on\r\n").span)
        let unread = ends.second.reader
        let begun = AsyncStream<Void>.makeStream()
        let piece = [Byte](utf8: String(repeating: "x", count: 500))
        let content = SMTP.Content { () async throws(SMTP.Content.Unreadable) -> [Byte]? in
            begun.continuation.finish()
            return piece
        }
        let letter = SMTP.Letter(try Letters.envelope(), content)
        let client = try await SMTP.Client.open(over: ends.first, as: .init("home.test"), security: .none, clock: clock)
        async let sent = `SMTP.Client Tests`.result(of: letter, by: client)
        for await _ in begun.stream {}
        let passing = Task { while !Task.isCancelled { await clock.advance(by: .seconds(180)) } }
        #expect(await sent.error == .lost(.expired(.dataBlock)))
        passing.cancel()
        await passing.value
        await unread.close()
        await replies.close()
    }

    @Test
    func `a limit of a hundred years sets no alarm, one a second shorter does`() async throws {
        let century = Duration.seconds(3_153_600_000)
        let none = Alarm()
        #expect(try await Self.opened(within: century, clock: none) == nil)
        #expect(none.set.load(ordering: .relaxed) == 0)
        let some = Alarm()
        #expect(try await Self.opened(within: century - .seconds(1), clock: some) == nil)
        #expect(some.set.load(ordering: .relaxed) > 0)
    }

    final class Alarm: Clock.`Protocol` {
        let clock = Clock.Test()

        let set = Atomic(0)

        var now: Clock.Test.Instant { clock.now }

        func sleep(until deadline: Clock.Test.Instant, tolerance: Duration?) async throws {
            set.wrappingAdd(1, ordering: .relaxed)
            try await clock.sleep(until: deadline, tolerance: tolerance)
        }
    }

    @Test
    func `the clock must have an instant at the end of the limit`() async throws {
        let clock = Clock.Test()
        await clock.advance(by: .seconds(Int64.max - 300))
        #expect(try await Self.opened(within: .seconds(300), clock: clock) == nil)
        await #expect(processExitsWith: .failure) {
            let clock = Clock.Test()
            await clock.advance(by: .seconds(Int64.max - 300))
            _ = try await `SMTP.Limits Tests`.opened(within: .seconds(301), clock: clock)
        }
    }

    static func opened(within limit: Duration) async throws -> SMTP.Error? {
        let clock = Clock.Test()
        await clock.advance(by: .seconds(1))
        return try await Self.opened(within: limit, clock: clock)
    }

    static func opened(within limit: Duration, clock: some Clock.`Protocol`<Duration>) async throws -> SMTP.Error? {
        let host = try IETF.RFC.`5321`.Host("home.test")
        let ends = Stream.Memory.pair()
        var end: Stream.Memory.Duplex? = ends.second
        async let visit = SMTP.Server().serve(&end)
        var failure: SMTP.Error?
        do throws(SMTP.Error) {
            let client = try await SMTP.Client.open(over: ends.first, as: host, security: .none, clock: clock) { _ in limit }
            await client.quit()
        } catch { failure = error }
        _ = await visit
        return failure
    }

    static func error(_ step: SMTP.Step, after timeout: IETF.RFC.`5321`.Timeout) async throws -> SMTP.Error? {
        let clock = Clock.Test()
        let start = clock.now
        let letter = try Letters.letter()
        let silence = AsyncStream<Void>.makeStream()
        var server = SMTP.Server(faults: [step: .silence])
        server.onSilence = { silence.continuation.finish() }
        async let visited = server.visited(clock: clock) { client throws(SMTP.Error) in try await client.send(letter) }
        for await _ in silence.stream {}
        #expect(clock.now == start)
        let passing = Task { while !Task.isCancelled { await clock.advance(by: timeout.duration) } }
        let error = await visited.result.error
        passing.cancel()
        await passing.value
        return error
    }
}
