//
//  DictationMonitor.swift
//  boringNotch
//
//  Dictation as the notch shows it, whoever listens: the words, the messages, and how loud the microphone is.
//  OpenWhispr is followed right here. For everyone else see DictationSource.swift.
//

import AVFoundation
import AppKit
import Combine
import Defaults
import SwiftUI

@MainActor
final class DictationMonitor: ObservableObject {
    enum Phase: String {
        case idle, preparing, recording, processing
    }

    static let shared = DictationMonitor()
    static let appID = "com.gizmolabs.openwhispr"

    @Published private(set) var phase = Phase.idle
    /// Nil while OpenWhispr's live transcript is closed.
    @Published private(set) var transcript: String?
    /// OpenWhispr's own messages, such as "Added to your dictionary".
    @Published private(set) var messages: [HelperDictation.Message] = []
    /// What starts a dictation, as OpenWhispr writes it.
    @Published private(set) var shortcut: String?
    @Published private(set) var isRunning = false
    @Published private(set) var isReachable = false
    /// True while OpenWhispr reports everything its circle shows. Otherwise the notch has to listen for itself.
    @Published private(set) var isLinked = false
    @Published private(set) var microphoneAccess = AVCaptureDevice.authorizationStatus(for: .audio)

    var isShowing: Bool { phase != .idle || transcript != nil || !messages.isEmpty }

    /// What the moving bars follow: OpenWhispr's microphone, or the notch's own when that can't be read.
    var level: Double? { DictationSource.provider?.level ?? heard ?? microphone.level }
    private var heard: Double?

    /// Keeps the finished words up while the pointer is on them, so they can be copied.
    var isPointerInside = false
    private var isCollapsed = false
    /// Messages closed here, until OpenWhispr has closed them too.
    private var dismissed: Set<Int> = []

    private let microphone = MicrophoneLevel()
    private var isListening = false
    private var silentSince: Date?
    private var unlinkedSince: Date?
    private var loop: Task<Void, Never>?
    private var observers: [Any] = []
    private var cancellables: Set<AnyCancellable> = []

    private init() {}

    func start() {
        guard observers.isEmpty else { return }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { DictationMonitor.shared.update() }
            })
        }
        Defaults.publisher(keys: .dictationInNotch, .dictationSource)
            .receive(on: RunLoop.main)
            .sink { _ in MainActor.assumeIsolated { DictationMonitor.shared.update() } }
            .store(in: &cancellables)
        update()
    }

    /// Leaves OpenWhispr's circle where it was.
    func stop() {
        loop?.cancel()
        let isDone = DispatchSemaphore(value: 0)
        XPCHelperClient.shared.showDictationCircle { isDone.signal() }
        _ = isDone.wait(timeout: .now() + 0.4)
    }

    private func update() {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.appID).isEmpty
        if running != isRunning { isRunning = running }
        DictationSource.update()
        if running && Defaults[.dictationInNotch] && DictationSource.provider == nil {
            guard loop == nil else { return }
            loop = Task { await follow() }
        } else if loop != nil {
            loop?.cancel()
            loop = nil
            (isReachable, isLinked, heard) = (false, false, nil)
            show(.idle, transcript: nil)
            listenIfNeeded()
            XPCHelperClient.shared.showDictationCircle {}
        }
    }

    private func follow() async {
        while !Task.isCancelled {
            let dictation = await XPCHelperClient.shared.dictation(hidingCircle: Defaults[.hideDictationCircle])
            guard !Task.isCancelled else { return }
            if (dictation != nil) != isReachable { isReachable = dictation != nil }
            if (dictation?.isLinked == true) != isLinked { isLinked = dictation?.isLinked == true }
            if dictation?.state == "idle", let label = dictation?.label, label != shortcut { shortcut = label }
            heard = dictation?.level
            show(dictation.flatMap { Phase(rawValue: $0.state) } ?? .idle, transcript: dictation?.transcript, messages: dictation?.messages ?? [])
            listenIfNeeded()
            let wait = dictation == nil ? 2000 : isShowing ? 60 : 120
            try? await Task.sleep(for: .milliseconds(wait))
        }
    }

    /// OpenWhispr says how loud it is. The notch's own microphone is only for when that doesn't arrive.
    private func listenIfNeeded() {
        let isMissing = heard == nil && (phase == .recording || (phase == .preparing && !isLinked))
        silentSince = isMissing ? silentSince ?? Date() : nil
        let shouldListen = silentSince.map { -$0.timeIntervalSinceNow >= (isLinked ? 0.7 : 0) } ?? false
        if shouldListen != isListening {
            isListening = shouldListen
            if shouldListen { microphone.start() } else { microphone.stop() }
        }
        // Connecting takes a few seconds. If it doesn't work out, ask before the next dictation rather than during it.
        unlinkedSince = isReachable && !isLinked ? unlinkedSince ?? Date() : nil
        if let since = unlinkedSince, -since.timeIntervalSinceNow > 20, microphoneAccess == .notDetermined, !isAsking { requestMicrophone() }
    }

    func show(_ new: Phase, transcript words: String?, messages all: [HelperDictation.Message] = []) {
        var words = words
        if phase == .idle && new != .idle { isCollapsed = false }
        if isCollapsed {
            words = nil
        } else if words == nil && new == .idle && isPointerInside {
            words = transcript
        }
        if all.isEmpty { dismissed = [] }
        let shown = all.filter { !dismissed.contains($0.id) }
        guard new != phase || words != transcript || shown != messages else { return }
        withAnimation(new == .idle && words == nil && shown.isEmpty ? Motion.close : Motion.open) {
            phase = new
            transcript = words
            messages = shown
        }
    }

    // MARK: - What the circle can do

    func begin() { act("start") }
    func finish() { act("stop") }
    func cancel() { act("cancel") }
    func askAssistant() { act("assistant") }
    func startMeeting() { act("meeting") }

    func press(_ button: Int, of message: HelperDictation.Message) { act("press", message: message.id, button: button) }

    /// OpenWhispr keeps a message for as long as the pointer is on it.
    func hover(_ isInside: Bool, over message: HelperDictation.Message) { act(isInside ? "hover" : "leave", message: message.id) }

    /// Goes at once here; OpenWhispr takes a moment.
    func dismiss(_ message: HelperDictation.Message) {
        dismissed.insert(message.id)
        withAnimation(Motion.close) { messages.removeAll { $0.id == message.id } }
        act("dismiss", message: message.id)
    }

    /// Closes the words here and in OpenWhispr; dictation goes on.
    func collapse() {
        isCollapsed = true
        isPointerInside = false
        withAnimation(Motion.close) { transcript = nil }
        act("collapse")
    }

    private func act(_ action: String, message: Int = 0, button: Int = 0) {
        if let provider = DictationSource.provider { return provider.perform(action) }
        Task { await XPCHelperClient.shared.performDictationAction(action, message: message, button: button) }
    }

    // MARK: - The notch's own microphone

    private var isAsking = false

    func requestMicrophone() {
        checkMicrophone()
        guard microphoneAccess == .notDetermined else { return }
        isAsking = true
        Task {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            isAsking = false
            checkMicrophone()
        }
    }

    func checkMicrophone() {
        let access = AVCaptureDevice.authorizationStatus(for: .audio)
        if access != microphoneAccess { microphoneAccess = access }
    }
}

/// Measures loudness only. Nothing is kept or passed on.
final class MicrophoneLevel: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "MicrophoneLevel")
    private let lock = NSLock()
    private var session: AVCaptureSession?
    private var latest: Float?
    private var sum: Float = 0
    private var count = 0

    private static let sampleRate = 16_000
    private static let window = 560 // 35 ms

    /// The last 35 ms, or nil while the microphone is off.
    var level: Double? { lock.withLock { latest.map(Double.init) } }

    func start() {
        queue.async { [self] in
            guard session == nil, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                  let device = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: device) else { return }
            let output = AVCaptureAudioDataOutput()
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Self.sampleRate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ]
            output.setSampleBufferDelegate(self, queue: queue)
            let session = AVCaptureSession()
            guard session.canAddInput(input), session.canAddOutput(output) else { return }
            session.addInput(input)
            session.addOutput(output)
            (sum, count) = (0, 0)
            session.startRunning()
            self.session = session
        }
    }

    func stop() {
        queue.async { [self] in
            session?.stopRunning()
            session = nil
            lock.withLock { latest = nil }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        try? sampleBuffer.withAudioBufferList { buffers, _ in
            for buffer in buffers {
                for sample in UnsafeBufferPointer<Float>(buffer) {
                    sum += sample * sample
                    count += 1
                    guard count == Self.window else { continue }
                    let rms = (sum / Float(count)).squareRoot()
                    lock.withLock { latest = rms }
                    (sum, count) = (0, 0)
                }
            }
        }
    }
}
