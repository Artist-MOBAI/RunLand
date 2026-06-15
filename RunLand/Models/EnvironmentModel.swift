import Foundation
import Observation

@MainActor
@Observable
final class EnvironmentModel {
    private(set) var report: EnvironmentReport?
    private(set) var developerIdentities: [String] = []
    var isRefreshing = false

    func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        report = await EnvironmentCheck.run()
        developerIdentities = (try? await CodeSigner.availableDeveloperIdentities()) ?? []
    }

    var readyForAdHoc: Bool {
        guard let report else { return false }
        return report.isAppleSilicon && report.isSIPDisabled
    }
}
