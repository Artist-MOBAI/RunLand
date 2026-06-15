import Foundation

nonisolated enum SigningIdentity: Sendable, Hashable {
    case adHoc
    case developer(name: String)

    var codesignArgument: String {
        switch self {
        case .adHoc: "-"
        case .developer(let name): name
        }
    }

    var displayName: String {
        switch self {
        case .adHoc: "Ad-hoc 签名（需关闭 SIP）"
        case .developer(let name): name
        }
    }

    var requiresSIPDisabled: Bool {
        switch self {
        case .adHoc: true
        case .developer: false
        }
    }
}
