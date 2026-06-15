import Foundation
import Observation

@MainActor
@Observable
final class ConversionModel {

    enum Phase: Equatable {
        case idle
        case running(ConvertProgressSnapshot)
        case finished(name: String)
        case failed(ConvertErrorSnapshot)
    }

    struct ConvertProgressSnapshot: Equatable {
        var step: String
        var fraction: Double
        var message: String
    }

    struct ConvertErrorSnapshot: Equatable {
        var title: String
        var explanation: String
        var suggestion: String
    }

    private(set) var phase: Phase = .idle
    private var task: Task<Void, Never>?

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    func start(
        ipaURL: URL,
        identity: SigningIdentity,
        allowDebugging: Bool,
        outputDirectory: URL,
        onSuccess: @escaping (ConvertedApp) -> Void
    ) {
        task?.cancel()
        let options = ConvertOptions(
            signingIdentity: identity,
            allowDebugging: allowDebugging,
            outputDirectory: outputDirectory
        )
        phase = .running(.init(step: ConvertStep.unpack.rawValue, fraction: 0, message: "准备中…"))

        task = Task {
            do {
                let result = try await AppConverter.convert(ipaURL: ipaURL, options: options) { progress in
                    self.phase = .running(.init(
                        step: progress.step.rawValue,
                        fraction: progress.fraction,
                        message: progress.message
                    ))
                }
                self.phase = .finished(name: result.displayName)
                onSuccess(result)
            } catch let error as ConvertError {
                self.phase = .failed(.init(
                    title: error.title,
                    explanation: error.explanation,
                    suggestion: error.suggestion
                ))
            } catch is CancellationError {
                self.phase = .idle
            } catch {
                self.phase = .failed(.init(
                    title: "转换失败",
                    explanation: error.localizedDescription,
                    suggestion: "请重试，或更换 IPA 来源。"
                ))
            }
        }
    }

    func cancel() {
        task?.cancel()
        phase = .idle
    }

    func reset() {
        phase = .idle
    }
}
