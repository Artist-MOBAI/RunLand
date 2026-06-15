import Foundation

nonisolated enum CodeSigner {

    private static let codesign = "/usr/bin/codesign"
    private static let security = "/usr/bin/security"

    static func sign(machO url: URL, identity: SigningIdentity) async throws {
        let result = try await ShellRunner.run(
            codesign,
            ["-f", "-s", identity.codesignArgument, url.path]
        )
        guard result.succeeded else {
            throw ConvertError.signingFailed(
                step: "签名 \(url.lastPathComponent)",
                detail: result.combinedOutput
            )
        }
    }

    static func signBundle(
        _ bundle: URL,
        identity: SigningIdentity,
        entitlements: URL
    ) async throws {
        let result = try await ShellRunner.run(
            codesign,
            ["-f", "-s", identity.codesignArgument,
             "--deep",
             "--entitlements", entitlements.path,
             bundle.path]
        )
        guard result.succeeded else {
            throw ConvertError.signingFailed(step: "整包签名", detail: result.combinedOutput)
        }
    }

    static func verify(_ bundle: URL) async throws -> (valid: Bool, output: String) {
        let result = try await ShellRunner.run(
            codesign,
            ["--verify", "--deep", "--strict", "--verbose=2", bundle.path]
        )
        return (result.succeeded, result.combinedOutput)
    }

    static func availableDeveloperIdentities() async throws -> [String] {
        let result = try await ShellRunner.run(
            security,
            ["find-identity", "-v", "-p", "codesigning"]
        )
        guard result.succeeded else { return [] }
        var names: [String] = []
        for line in result.standardOutput.split(separator: "\n") {
            guard let open = line.firstIndex(of: "\""),
                  let close = line.lastIndex(of: "\""),
                  open < close else { continue }
            let name = String(line[line.index(after: open)..<close])
            if !name.isEmpty { names.append(name) }
        }
        return names
    }
}
