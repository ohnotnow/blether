import Foundation

/// Libra-TTS on MLX, spoken to through its own resident helper (Helpers/libra.py) via HelperProcess.
/// Its eight preset voices are listed by the helper when it is ready (ant blether-8PMvD).
final class LibraProvider: Provider, Sendable {
    let name = "libra"
    /// Local and several times faster than real time, so the same allowance as Kokoro.
    let maxMainCharacters = 3000

    private let helper: HelperProcess
    private let requestTimeout: Duration

    /// `requestTimeout` covers a request that arrives during a first-run model download.
    init(executable: URL, arguments: [String], requestTimeout: Duration = .seconds(90), onState: @escaping @Sendable (HelperProcess.State) -> Void) {
        helper = HelperProcess(executable: executable, arguments: arguments, onState: onState)
        self.requestTimeout = requestTimeout
    }

    func start() async { await helper.start() }
    nonisolated func stop() { helper.stop() }

    func voices() async throws -> [Voice] {
        await helper.start()
        try Task.checkCancellation()
        if case .failed(let message) = await helper.state { throw ProviderError.other(message) }
        return await helper.voices.map { Voice(id: $0.id, name: $0.name, language: $0.language) }
    }

    /// `language` and `tone` are ignored: Libra detects each sentence's language from its script, and
    /// a language code with English text gives no accent (tried 2026-11-30). Tone is not expressed yet.
    func synthesise(_ text: String, voice id: String, language: String?, tone: Tone?) async throws -> AudioClip {
        await helper.start()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        do {
            try await helper.request(text: text, voice: id, out: url, timeout: requestTimeout)
        } catch let error as HelperError {
            throw Self.providerError(error)
        }
        return AudioClip(url: url)
    }

    private static func providerError(_ error: HelperError) -> ProviderError {
        switch error {
        case .timedOut: .timedOut
        case .refused(let message): .other(message)
        case .notReady: .other("Libra is not running")
        case .exited(let code): .other("Libra helper exited with \(code)")
        case .badReply(let line): .other(line)
        }
    }
}
