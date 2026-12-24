import SMTP

extension SMTP.Server {
    struct Talk<
        Reader: Stream.Reader & Sendable & ~Copyable,
        Writer: Stream.Writer & Sendable & ~Copyable
    >: ~Copyable where Reader.End == Void, Writer.End == Void {
        var messages: Stream.Messages<Reader, Intake>

        var writer: Writer

        var visit = Visit()

        var session = IETF.RFC.`5321`.Session()

        var isOver = false

        let onSilence: @Sendable () -> Void

        init(_ stream: consuming Stream.Duplex<Reader, Writer>, onSilence: @escaping @Sendable () -> Void) {
            self.onSilence = onSilence
            self.messages = Stream.Messages(stream.reader, Intake(), limit: 67_108_864)
            self.writer = stream.writer
        }
    }
}

extension SMTP.Server.Talk where Reader: ~Copyable, Writer: ~Copyable {
    consuming func surrender() -> Stream.Duplex<Stream.Prefixed<Reader>, Writer> {
        Stream.Duplex(reader: messages.surrender(), writer: writer)
    }

    mutating func next() async -> [Byte]? {
        guard !isOver else { return nil }
        do throws(Stream.Messages<Reader, SMTP.Server.Intake>.Failure) {
            if let message = try await messages.next() { return message }
        } catch {}
        isOver = true
        return nil
    }

    mutating func say(_ line: String) async {
        do throws(Writer.Failure) {
            try await writer.write([Byte](utf8: "\(line)\r\n").span)
        } catch {
            isOver = true
        }
    }

    mutating func accept(_ command: IETF.RFC.`5321`.Command) async {
        do throws(IETF.RFC.`5321`.Session.Error) {
            try session.accept(command)
        } catch {
            await say("\(error.code.rawValue) 5.5.1 bad sequence of commands")
            isOver = true
        }
    }

    mutating func say(_ line: String, unless fault: SMTP.Server.Fault?) async -> Bool {
        switch fault {
        case nil:
            await say(line)
            return true

        case .reply(let other):
            await say(other)

        case .abort(let other):
            await say(other)
            isOver = true

        case .silence:
            onSilence()
            while await next() != nil {}

        case .end:
            isOver = true
        }
        return false
    }
}
