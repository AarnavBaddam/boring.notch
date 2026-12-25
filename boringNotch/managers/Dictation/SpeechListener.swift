//
//  SpeechListener.swift
//  boringNotch
//
//  Writes down what someone says while they say it, with the recogniser that is part of macOS. The sound never leaves this Mac.
//

import AVFoundation
import Speech

@available(macOS 26, *)
@MainActor
final class SpeechListener {
    enum Problem: Error {
        case language
        /// The language isn't on this Mac yet, and getting it didn't work.
        case download
    }

    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let microphone: DictationMicrophone
    private let sound: AsyncStream<AnalyzerInput>
    private let input: AsyncStream<AnalyzerInput>.Continuation

    var level: Double? { microphone.level }

    private init(transcriber: SpeechTranscriber, format: AVAudioFormat) {
        self.transcriber = transcriber
        // It stays in memory for a while, so the next sentence starts sooner.
        analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
        let (sound, input) = AsyncStream<AnalyzerInput>.makeStream()
        (self.sound, self.input) = (sound, input)
        microphone = DictationMicrophone(format: format) { input.yield(AnalyzerInput(buffer: $0)) }
    }

    // MARK: - Getting ready

    /// - Parameter onDownload: Called when the language has to be downloaded first, which happens once.
    static func ready(for language: String, onDownload: () -> Void) async throws -> SpeechListener {
        guard let locale = await locale(for: language) else { throw Problem.language }
        let transcriber = transcriber(for: locale)
        if await AssetInventory.status(forModules: [transcriber]) != .installed {
            onDownload()
            do { try await install(transcriber) } catch { throw Problem.download }
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Problem.language }
        return SpeechListener(transcriber: transcriber, format: format)
    }

    private static func transcriber(for locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    /// - Parameter language: Such as "en_US". The Mac's own when it's empty.
    static func locale(for language: String) async -> Locale? {
        guard language.isEmpty else { return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) }
        for wish in [Locale.current.identifier] + Locale.preferredLanguages {
            if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: wish)) { return locale }
        }
        return nil
    }

    static func isInstalled(_ locale: Locale) async -> Bool {
        await AssetInventory.status(forModules: [transcriber(for: locale)]) == .installed
    }

    static func install(_ locale: Locale) async throws { try await install(transcriber(for: locale)) }

    private static func install(_ transcriber: SpeechTranscriber) async throws {
        try await AssetInventory.assetInstallationRequest(supporting: [transcriber])?.downloadAndInstall()
    }

    // MARK: - Listening

    /// The microphone goes first: what's said while the recogniser gets going is kept for it.
    func start(microphone id: String) throws { try microphone.start(id) }

    /// Runs until `finish` or `cancel`, and returns all of it.
    /// - Parameter onWords: Everything so far. The end of it may still change.
    func listen(onWords: (String) -> Void) async throws -> String {
        try await analyzer.start(inputSequence: sound)
        var settled = "", newest = ""
        for try await result in transcriber.results {
            let text = String(result.text.characters)
            (settled, newest) = result.isFinal ? (settled + text, "") : (settled, text)
            onWords((settled + newest).trimmingCharacters(in: .whitespaces))
        }
        return settled + newest
    }

    /// Nothing more will be said. The rest of the words still come.
    func finish() {
        microphone.stop()
        input.finish()
        Task { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
    }

    func cancel() {
        microphone.stop()
        input.finish()
        Task { await analyzer.cancelAndFinishNow() }
    }
}

@available(macOS 26, *)
enum SpeechLanguages {
    static func all() async -> [Locale] { await SpeechTranscriber.supportedLocales }
}
