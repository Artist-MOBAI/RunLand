import SwiftUI

struct ContentView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(EnvironmentModel.self) private var environment
    @Environment(SettingsModel.self) private var settings
    @Environment(CatalogModel.self) private var catalog
    @Environment(WebClearanceGateway.self) private var gateway
    @Environment(AccountModel.self) private var account

    @State private var selection: Section = .store
    @State private var showOnboarding = false
    @State private var importInspectorOpen = false
    @State private var conversion = ConversionModel()

    enum Section: Hashable {
        case store
        case provider(SourceID)
        case myApps
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $selection)
                .navigationSplitViewColumnWidth(min: 240, ideal: 280)
        } detail: {
            detailView
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await environment.refresh() }
                    showOnboarding = true
                } label: {
                    Label("环境体检", systemImage: "stethoscope")
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.pathExtension.lowercased() == "ipa" }) else {
                return false
            }
            selection = .myApps
            importInspectorOpen = true
            ImportStarter.start(url: url, conversion: conversion, settings: settings, library: library)
            return true
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView().environment(environment)
        }
        .sheet(isPresented: Binding(
            get: { gateway.showsChallenge },
            set: { if !$0 { gateway.cancelChallenge() } }
        )) {
            WebGatewaySheet().environment(gateway)
        }
        .sheet(isPresented: Binding(
            get: { account.showLogin },
            set: { if !$0 { account.showLogin = false } }
        )) {
            LoginSheet().environment(account)
        }
        .task {
            await environment.refresh()
            if environment.report?.isSIPDisabled == false {
                showOnboarding = true
            }
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch selection {
        case .store:
            StoreView(providerID: nil)
        case .provider(let id):
            StoreView(providerID: id)
        case .myApps:
            MyAppsView(inspectorOpen: $importInspectorOpen)
                .inspector(isPresented: $importInspectorOpen) {
                    ImportInspectorView(conversion: conversion)
                        .inspectorColumnWidth(min: 280, ideal: 340, max: 420)
                }
        }
    }
}
