import SwiftUI

@main
struct RunLandApp: App {
    @State private var library = LibraryModel()
    @State private var environment = EnvironmentModel()
    @State private var settings = SettingsModel()
    @State private var catalog = CatalogModel()
    @State private var installer = InstallCoordinator()
    @State private var gateway = WebClearanceGateway()
    @State private var account = AccountModel()

    init() {
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(library)
                .environment(environment)
                .environment(settings)
                .environment(catalog)
                .environment(installer)
                .environment(gateway)
                .environment(account)
                .frame(minWidth: 940, minHeight: 600)
                .task {
                    library.reload()
                    catalog.load()
                    gateway.warmUp()
                    await environment.refresh()
                    await catalog.initialLoadIfNeeded()
                }
        }
        .windowToolbarStyle(.unified)

        Settings {
            SettingsView()
                .environment(settings)
                .environment(environment)
                .environment(catalog)
                .environment(account)
        }
    }
}
