import Foundation
import Observation

@MainActor
@Observable
final class SettingsModel {
    enum SigningMode: String, CaseIterable, Identifiable {
        case adHoc
        case developer
        var id: String { rawValue }
        var label: String {
            switch self {
            case .adHoc: "Ad-hoc（需关闭 SIP）"
            case .developer: "开发者证书（可能免关 SIP）"
            }
        }
    }

    var signingMode: SigningMode {
        didSet { defaults.set(signingMode.rawValue, forKey: "signingMode") }
    }
    var developerIdentityName: String {
        didSet { defaults.set(developerIdentityName, forKey: "developerIdentityName") }
    }
    var allowDebugging: Bool {
        didSet { defaults.set(allowDebugging, forKey: "allowDebugging") }
    }
    var outputDirectoryPath: String {
        didSet { defaults.set(outputDirectoryPath, forKey: "outputDirectoryPath") }
    }

    private let defaults = UserDefaults.standard

    static let defaultOutputDirectoryPath = "/Applications/RunLand"

    init() {
        let defaults = UserDefaults.standard
        signingMode = SigningMode(rawValue: defaults.string(forKey: "signingMode") ?? "") ?? .adHoc
        developerIdentityName = defaults.string(forKey: "developerIdentityName") ?? ""
        allowDebugging = defaults.bool(forKey: "allowDebugging")
        let stored = defaults.string(forKey: "outputDirectoryPath")
        if let stored, stored != "/Applications" {
            outputDirectoryPath = stored
        } else {
            outputDirectoryPath = Self.defaultOutputDirectoryPath
            defaults.set(Self.defaultOutputDirectoryPath, forKey: "outputDirectoryPath")
        }
    }

    func resolvedIdentity() -> SigningIdentity {
        switch signingMode {
        case .adHoc:
            return .adHoc
        case .developer:
            return developerIdentityName.isEmpty ? .adHoc : .developer(name: developerIdentityName)
        }
    }

    var outputDirectory: URL {
        URL(fileURLWithPath: outputDirectoryPath, isDirectory: true)
    }
}
