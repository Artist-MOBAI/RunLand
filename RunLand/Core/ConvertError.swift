import Foundation

nonisolated enum ConvertError: LocalizedError, Sendable {
    case invalidIPA(detail: String)
    case appEncrypted(binaryName: String)
    case unsupportedArchitecture(binaryName: String)
    case corruptedMachO(binaryName: String, reason: String)
    case signingFailed(step: String, detail: String)
    case fileSystem(step: String, detail: String)
    case infoPlist(detail: String)

    var errorDescription: String? { title }

    var title: String {
        switch self {
        case .invalidIPA: "IPA 无法读取"
        case .appEncrypted: "检测到加密的 App"
        case .unsupportedArchitecture: "架构不受支持"
        case .corruptedMachO: "二进制文件损坏"
        case .signingFailed: "签名失败"
        case .fileSystem: "文件操作失败"
        case .infoPlist: "Info.plist 处理失败"
        }
    }

    var explanation: String {
        switch self {
        case .invalidIPA(let detail):
            "无法解压该 IPA 或其中找不到 Payload/*.app。\(detail)"
        case .appEncrypted(let name):
            "“\(name)” 仍处于加密状态，无法转换。"
        case .unsupportedArchitecture(let name):
            "二进制 “\(name)” 不含 arm64 切片，仅支持 Apple Silicon（arm64）。"
        case .corruptedMachO(let name, let reason):
            "解析二进制 “\(name)” 时发现结构异常：\(reason)"
        case .signingFailed(let step, _):
            "在“\(step)”阶段对 App 进行 ad-hoc/证书签名时失败。"
        case .fileSystem(let step, let detail):
            "在“\(step)”阶段的文件操作失败：\(detail)"
        case .infoPlist(let detail):
            "读取或写入 App 的 Info.plist 失败：\(detail)"
        }
    }

    var suggestion: String {
        switch self {
        case .invalidIPA:
            "请确认文件是完整的 .ipa，或重新下载后再试。"
        case .appEncrypted:
            "换用已解密的 IPA 后再导入。"
        case .unsupportedArchitecture:
            "该 App 不含 arm64 切片，无法在 Apple Silicon 上原生运行。"
        case .corruptedMachO:
            "重新获取 IPA 后再试。"
        case .signingFailed:
            "检查证书是否有效，或改用 ad-hoc 签名并关闭 SIP。"
        case .fileSystem:
            "检查磁盘空间和安装位置写入权限。必要时授予“完全磁盘访问”。"
        case .infoPlist:
            "重新获取 IPA 后再试。"
        }
    }
}
