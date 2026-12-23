import IETF_RFC_5321

extension IETF.RFC.`5321`.Extension.Offer {
    func named(_ keyword: String) -> IETF.RFC.`5321`.Extension? {
        extensions.first { $0.keyword.description == keyword }
    }
}
