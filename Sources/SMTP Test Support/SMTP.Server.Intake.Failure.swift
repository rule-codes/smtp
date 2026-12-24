import SMTP

extension SMTP.Server.Intake {
    enum Failure: Swift.Error {
        case command(IETF.RFC.`5321`.Command.Error)
        case content(IETF.RFC.`5321`.Content.Error)
    }
}
