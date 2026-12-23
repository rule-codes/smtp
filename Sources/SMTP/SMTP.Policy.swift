import Random

extension SMTP {
    struct Policy: Sendable {
        let exposure: SMTP.Exposure

        let mechanisms: [SMTP.Mechanism]

        let random: any Random.Generator
    }
}
