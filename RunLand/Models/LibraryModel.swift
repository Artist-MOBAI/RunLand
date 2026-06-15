import Foundation
import Observation

@MainActor
@Observable
final class LibraryModel {
    private(set) var apps: [ConvertedAppRecord] = []

    func reload() {
        apps = LibraryStore.load()
    }

    func add(_ app: ConvertedApp) {
        let record = ConvertedAppRecord(
            bundleID: app.bundleID,
            displayName: app.displayName,
            version: app.version,
            installedPath: app.installedURL.path,
            signingDescription: app.signingIdentity.displayName,
            machOCount: app.machOCount,
            convertedAt: Date()
        )
        apps = LibraryStore.upsert(record, into: apps)
    }

    func uninstall(_ record: ConvertedAppRecord, removeData: Bool) {
        LibraryStore.uninstall(record, removeData: removeData)
        apps.removeAll { $0.bundleID == record.bundleID }
        LibraryStore.save(apps)
    }

    func dataSize(_ record: ConvertedAppRecord) -> String {
        let bytes = LibraryStore.dataContainerSize(record)
        guard bytes > 0 else { return "无数据" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    enum InstallState: Equatable {
        case notInstalled
        case installed
        case updateAvailable
    }

    func installState(bundleID: String, sourceVersion: String) -> InstallState {
        guard let record = apps.first(where: { $0.bundleID == bundleID }) else {
            return .notInstalled
        }
        if record.version.compare(sourceVersion, options: .numeric) == .orderedAscending {
            return .updateAvailable
        }
        return .installed
    }

    func record(bundleID: String) -> ConvertedAppRecord? {
        apps.first { $0.bundleID == bundleID }
    }
}
