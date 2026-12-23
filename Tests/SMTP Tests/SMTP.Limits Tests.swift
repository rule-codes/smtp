import Clock_Concurrency
import SMTP
import SMTP_Test_Support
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
