import Foundation
import Observation

@MainActor
@Observable
final class InstallCoordinator {

    enum Phase: Equatable {
        case resolving
        case clearing
        case downloading(Double)
        case converting(Double)
        case failed(String)
        case needsLogin(String)
        case premiumOnly(String)
        case rateLimited(String)

        var fraction: Double {
            switch self {
            case .resolving, .clearing: 0
            case .downloading(let f): 0.4 * f
            case .converting(let f): 0.4 + 0.6 * f
            case .failed, .needsLogin, .premiumOnly, .rateLimited: 0
            }
        }

        var isActive: Bool {
            switch self {
            case .resolving, .clearing, .downloading, .converting: true
            default: false
            }
        }
    }

    private(set) var phases: [String: Phase] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

    func phase(for offerID: String) -> Phase? { phases[offerID] }

    func install(
        app: CatalogApp,
        offer: ProviderOffer,
        identity: SigningIdentity,
        allowDebugging: Bool,
        outputDirectory: URL,
        catalog: CatalogModel,
        gateway: WebClearanceGateway,
        onSuccess: @escaping (ConvertedApp) -> Void
    ) {
        let id = offer.id
        guard tasks[id] == nil else { return }
        phases[id] = .resolving

        tasks[id] = Task {
            do {
                let intent = await catalog.resolveDownload(for: offer)
                let ipa: URL
                switch intent {
                case .direct(let request):
                    phases[id] = .downloading(0)
                    ipa = try await Downloader.download(request: request) { fraction in
                        Task { @MainActor in
                            if case .downloading = self.phases[id] {
                                self.phases[id] = .downloading(fraction)
                            }
                        }
                    }
                case .needsClearance(let challenge):
                    phases[id] = .clearing
                    ipa = try await gateway.acquire(challenge) { fraction in
                        self.phases[id] = .downloading(fraction)
                    }
                case .needsLogin(let message):
                    phases[id] = .needsLogin(message)
                    tasks[id] = nil
                    return
                case .rateLimited(let message):
                    phases[id] = .rateLimited(message)
                    tasks[id] = nil
                    return
                case .premiumOnly(let message):
                    phases[id] = .premiumOnly(message)
                    tasks[id] = nil
                    return
                case .unsupported(let message):
                    phases[id] = .failed(message)
                    tasks[id] = nil
                    return
                }
                defer { try? FileManager.default.removeItem(at: ipa) }
                try await convert(ipa: ipa, id: id, identity: identity,
                                  allowDebugging: allowDebugging,
                                  outputDirectory: outputDirectory,
                                  onSuccess: onSuccess)
            } catch is CancellationError {
                phases[id] = nil
            } catch let error as ConvertError {
                phases[id] = .failed(error.title)
            } catch {
                phases[id] = .failed("安装失败")
            }
            tasks[id] = nil
        }
    }

    func installDownloaded(
        offerID: String,
        ipaURL: URL,
        identity: SigningIdentity,
        allowDebugging: Bool,
        outputDirectory: URL,
        onSuccess: @escaping (ConvertedApp) -> Void
    ) {
        guard tasks[offerID] == nil else { return }
        phases[offerID] = .converting(0)
        tasks[offerID] = Task {
            do {
                defer { try? FileManager.default.removeItem(at: ipaURL) }
                try await convert(ipa: ipaURL, id: offerID, identity: identity,
                                  allowDebugging: allowDebugging,
                                  outputDirectory: outputDirectory,
                                  onSuccess: onSuccess)
            } catch is CancellationError {
                phases[offerID] = nil
            } catch let error as ConvertError {
                phases[offerID] = .failed(error.title)
            } catch {
                phases[offerID] = .failed("安装失败")
            }
            tasks[offerID] = nil
        }
    }

    func cancel(_ offerID: String) {
        tasks[offerID]?.cancel()
        tasks[offerID] = nil
        phases[offerID] = nil
    }

    func dismiss(_ offerID: String) {
        switch phases[offerID] {
        case .failed, .needsLogin, .premiumOnly, .rateLimited:
            phases[offerID] = nil
        default:
            break
        }
    }

    private func convert(
        ipa: URL,
        id: String,
        identity: SigningIdentity,
        allowDebugging: Bool,
        outputDirectory: URL,
        onSuccess: @escaping (ConvertedApp) -> Void
    ) async throws {
        phases[id] = .converting(0)
        let options = ConvertOptions(signingIdentity: identity,
                                     allowDebugging: allowDebugging,
                                     outputDirectory: outputDirectory)
        let result = try await AppConverter.convert(ipaURL: ipa, options: options) { progress in
            self.phases[id] = .converting(progress.fraction)
        }
        onSuccess(result)
        phases[id] = nil
    }
}
