import Random
import SMTP
import SMTP_Test_Support
import Testing

@Suite struct `SMTP.Error Tests` {
    @Test
    func `what may pass by itself is worth another try`() throws {
        let sensible: [SMTP.Error] = [
            .lost(.closed), .busy, .random, .tls(.cut), .tls(.random(.entropyNotReady)),
            .refused(.recipient, try Letters.reply(450, "later")),
            .refused(.sender, try Letters.reply(451, "later")),
            .undeliverable([
                SMTP.Recipient(try Letters.mailbox("ann@mail.test"), try Letters.reply(550, "no")),
                SMTP.Recipient(try Letters.mailbox("bob@mail.test"), try Letters.reply(552, "full")),
            ]),
        ]
        #expect(sensible.filter { $0.retry != .sensible } == [])
    }

    @Test
    func `what stays wrong is not worth another try`() throws {
        let pointless: [SMTP.Error] = [
            .unencryptable, .injected, .tls(.aborted(.handshakeFailure)), .unencrypted, .mechanism([]), .credential, .impostor,
            .oversized(limit: 1), .unreadable, .content(.loneLineFeed), .command(.unterminated), .malformed(.invalidCode), .endless,
            .unexpected(try Letters.reply(250, "ok")),
            .refused(.recipient, try Letters.reply(550, "no")),
            .refused(.sender, try Letters.reply(552, "full")),
            .undeliverable([SMTP.Recipient(try Letters.mailbox("ann@mail.test"), try Letters.reply(550, "no"))]),
        ]
        #expect(pointless.filter { $0.retry != .pointless } == [])
        #expect(SMTP.Error.unconfirmed(.closed).retry == .uncertain)
    }
}
