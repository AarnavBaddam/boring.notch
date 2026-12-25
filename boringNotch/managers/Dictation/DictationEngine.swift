//
//  DictationEngine.swift
//  boringNotch
//
//  The notch's own dictation, from the first word to the text at the cursor.
//

import AppKit
import Combine
import Defaults
import KeyboardShortcuts
import SwiftUI

/// Turns the microphone into words.
@MainActor
protocol DictationListener: AnyObject {
    var level: Double? { get }
    func start(microphone id: String) throws
    /// Runs until `finish` or `cancel`, and returns everything. `onWords` gets what's there so far, if it can say.
    func listen(onWords: (String) -> Void) async throws -> String
    func finish()
    func cancel()
}

@available(macOS 26, *)
extension SpeechListener: DictationListener {}

@MainActor
final class DictationEngine: DictationProvider {
    static let shared = DictationEngine()

    private enum Problem: Error {
        case microphone, macOS
    }

    /// Someone who hasn't said anything for this long has forgotten about it.
    private static let longestSilence = 90.0

    /// What was said last, in case it ended up in the wrong place. Not kept beyond that.
    private(set) var lastText: String?

    private var monitor: DictationMonitor { .shared }
    private var listener: DictationListener?
    private var dictation: Task<Void, Never>?
    private var isFinishing = false
    private var words = ""
    private var lastWord = Date.now
    private let key = DictationKeyWatcher()
    private lazy var escape = EscapeKey { [weak self] in self?.cancel() }
    private var cancellables: Set<AnyCancellable> = []

    private var messages: [HelperDictation.Message] = []
    private var lastMessage = 0
    private var onPress: () -> Void = {}
    private var messageEnd: Task<Void, Never>?

    var level: Double? { listener?.level }

    private init() {
        key.onBegin = { [weak self] in self?.begin() }
        key.onFinish = { [weak self] in self?.finish() }
        key.onCancel = { [weak self] in self?.cancel() }
        key.isBusy = { [weak self] in self?.dictation != nil }
    }

    // MARK: - Provider

    func start() {
        guard cancellables.isEmpty else { return }
        KeyboardShortcuts.onKeyDown(for: .dictate) { MainActor.assumeIsolated { DictationEngine.shared.toggle() } }
        AccessibilityStatus.shared.start()
        AccessibilityStatus.shared.$isGranted.removeDuplicates()
            .combineLatest(Defaults.publisher(.dictationKey).map(\.newValue))
            .receive(on: RunLoop.main)
            .sink { _, new in MainActor.assumeIsolated { DictationEngine.shared.key.start(new) } }
            .store(in: &cancellables)
    }

    func stop() {
        cancel()
        cancellables = []
        KeyboardShortcuts.disable(.dictate)
        key.stop()
    }

    func perform(_ action: String) {
        switch action {
        case "start": begin()
        case "stop": finish()
        case "cancel": cancel()
        case "press":
            let press = onPress
            dismiss()
            press()
        case "dismiss": dismiss()
        // The pointer is on the message, so someone reads it.
        case "hover": messageEnd?.cancel()
        case "leave": dismissLater()
        default: break
        }
    }

    // MARK: - One dictation

    func toggle() { dictation == nil ? begin() : finish() }

    func begin() {
        guard dictation == nil else { return }
        dictation = Task {
            await run()
            guard !Task.isCancelled else { return }
            end()
        }
    }

    func finish() {
        guard !isFinishing else { return }
        // Let go before it had started.
        guard let listener else { return cancel() }
        isFinishing = true
        show(.processing)
        listener.finish()
    }

    func cancel() {
        guard dictation != nil else { return }
        dictation?.cancel()
        listener?.cancel()
        end()
        monitor.isPointerInside = false
        show(.idle)
    }

    private func end() {
        (listener, dictation) = (nil, nil)
        (isFinishing, words) = (false, "")
        escape.stop()
    }

    private func run() async {
        dismiss()
        show(.preparing)
        do {
            guard await DictationMicrophone.isAllowed() else { throw Problem.microphone }
            let new = try await makeListener()
            guard !Task.isCancelled else { return }
            try new.start(microphone: Defaults[.dictationMicrophone])
            listener = new
            escape.start()
            (words, lastWord) = ("", .now)
            show(.recording)
            let watch = Task { await watchForSilence() }
            defer { watch.cancel() }
            let heard = try await new.listen { [weak self] text in self?.hear(text) }
            guard !Task.isCancelled else { return }
            isFinishing = true
            show(.processing)
            let text = await polished(heard)
            guard !Task.isCancelled else { return }
            if !text.isEmpty { await place(text) }
            guard !Task.isCancelled else { return }
            words = text
            show(.idle)
        } catch {
            guard !Task.isCancelled else { return }
            show(.idle)
            explain(error)
        }
    }

    private func makeListener() async throws -> DictationListener {
        let language = Defaults[.dictationLanguage]
        if Defaults[.dictationSource] == DictationSource.server {
            let server = DictationServer.load()
            guard server.url != nil else { throw DictationServer.Problem.address }
            return ServerListener(server, language: Locale(identifier: language).language.languageCode?.identifier ?? "")
        }
        guard #available(macOS 26, *) else { throw Problem.macOS }
        return try await SpeechListener.ready(for: language) {
            say("Getting your language ready", "macOS downloads it once. After that dictation works without the internet.", isError: false, stays: true)
        }
    }

    private func hear(_ text: String) {
        guard text != words else { return }
        (words, lastWord) = (text, .now)
        show(isFinishing ? .processing : .recording)
    }

    private func watchForSilence() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            // The bars move for noise as well, so only words count. A server says them all at the end.
            guard Defaults[.dictationSource] != DictationSource.server, -lastWord.timeIntervalSinceNow > Self.longestSilence else { continue }
            return finish()
        }
    }

    // MARK: - The text

    private func polished(_ heard: String) async -> String {
        let language = Defaults[.dictationLanguage].isEmpty ? Locale.current : Locale(identifier: Defaults[.dictationLanguage])
        let code = language.language.languageCode?.identifier ?? "en"
        let text = DictationText.clean(heard, language: code, leavesOutFillers: Defaults[.dictationLeavesOutFillers], words: Defaults[.dictationWords]) { word in
            NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: code, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
        return Defaults[.dictationTidiesUp] ? await LocalModel.tidied(text) : text
    }

    private func place(_ text: String) async {
        lastText = text
        guard await !XPCHelperClient.shared.insertText(text) else { return }
        copyLast()
        say("Copied", "Press ⌘V to paste it. With Accessibility allowed, the notch types it where your cursor is.", isError: false, button: "Allow") {
            AccessibilityStatus.shared.request()
        }
    }

    func copyLast() {
        guard let lastText else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastText, forType: .string)
    }

    // MARK: - In the notch

    private func show(_ phase: DictationMonitor.Phase) {
        let hasWords = Defaults[.dictationShowsWords] && (phase == .recording || phase == .processing) && Defaults[.dictationSource] != DictationSource.server
        monitor.show(phase, transcript: hasWords ? words : nil, messages: messages)
    }

    private func explain(_ error: Error) {
        switch error {
        case Problem.microphone, DictationMicrophone.Problem.notAllowed:
            say("The notch can't hear you", "Allow the microphone for it in System Settings.", button: "Open Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            }
        case DictationMicrophone.Problem.notFound: say("No microphone found", "Connect one and try again.")
        case Problem.macOS:
            say("Dictation needs macOS 26", "On this version you can use another dictation app or your own server.", button: "Choose", action: Self.openSettings)
        case is DictationServer.Problem, is URLError:
            say("Your server didn't answer", error.localizedDescription, button: "Settings", action: Self.openSettings)
        default:
            if #available(macOS 26, *), let problem = error as? SpeechListener.Problem {
                switch problem {
                case .language: return say("No dictation in this language yet", "Choose another one in the settings.", button: "Choose", action: Self.openSettings)
                case .download: return say("The language didn't download", "Check the internet connection and try again.")
                }
            }
            say("That didn't work", error.localizedDescription)
        }
    }

    private static func openSettings() { SettingsWindowController.shared.showWindow(page: "Dictation") }

    private func say(_ title: String, _ text: String, isError: Bool = true, stays: Bool = false, button: String? = nil, action: @escaping () -> Void = {}) {
        lastMessage += 1
        messages = [.init(id: lastMessage, title: title, text: text, isError: isError, actions: button.map { [$0] } ?? [], canDismiss: true)]
        onPress = action
        monitor.show(monitor.phase, transcript: monitor.transcript, messages: messages)
        if !stays { dismissLater() }
    }

    private func dismissLater() {
        messageEnd?.cancel()
        messageEnd = Task {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            dismiss()
        }
    }

    private func dismiss() {
        messageEnd?.cancel()
        guard !messages.isEmpty else { return }
        messages = []
        monitor.show(monitor.phase, transcript: monitor.transcript, messages: [])
    }
}
