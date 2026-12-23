import SMTP
import SMTP_Test_Support
import Stream

enum Letters {
    static func mailbox(_ address: String) throws -> IETF.RFC.`5321`.Path.Forward {
        .mailbox(try .init(address))
    }

    static func letter(
        _ text: String = "Subject: hello\r\n\r\nGood day.\r\n",
        to recipients: [String] = ["ann@mail.test"]
    ) throws -> SMTP.Letter {
        SMTP.Letter(from: .mailbox(try .init("me@home.test")), to: try recipients.map(mailbox), SMTP.Content([Byte](utf8: text)))
    }

    static func password(_ secret: String = "s3cret-word") throws -> SMTP.Credential {
        .password(user: try .init("me"), try .init(secret))
    }

    static func reply(_ code: UInt16, _ text: String) throws -> IETF.RFC.`5321`.Reply {
        guard let code = IETF.RFC.`5321`.Reply.Code(rawValue: code) else { throw SMTP.Error.endless }
        return IETF.RFC.`5321`.Reply(code, try .init(text))
    }
}

extension Result where Success: ~Copyable {
    var error: Failure? {
        switch self {
        case .success: nil
        case .failure(let error): error
        }
    }
}
