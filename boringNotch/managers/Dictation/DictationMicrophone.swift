//
//  DictationMicrophone.swift
//  boringNotch
//
//  The microphone while someone dictates: the sound in the form the recogniser wants, and how loud it is.
//

import AVFoundation

final class DictationMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Problem: Error {
        case notAllowed, notFound
    }

    private let queue = DispatchQueue(label: "DictationMicrophone", qos: .userInteractive)
    private let lock = NSLock()
    private let format: AVAudioFormat
    private let onSound: @Sendable (AVAudioPCMBuffer) -> Void
    private var session: AVCaptureSession?
    private var observer: Any?

    // Loudness, the way OpenWhispr measures it for the bars.
    private var latest: Float?
    private var sum: Float = 0
    private var count = 0
    private let window: Int

    /// The last 35 ms, or nil until there is any.
    var level: Double? { lock.withLock { latest.map(Double.init) } }

    /// - Parameter onSound: Called on a queue of its own, for every few milliseconds.
    init(format: AVAudioFormat, onSound: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        (self.format, self.onSound) = (format, onSound)
        window = Int(format.sampleRate * 0.035)
    }

    static func isAllowed() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
        default: false
        }
    }

    static var all: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }

    /// - Parameter id: The microphone to use. The Mac's current one when it's empty or not connected.
    func start(_ id: String) throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw Problem.notAllowed }
        try queue.sync {
            guard let device = AVCaptureDevice(uniqueID: id) ?? .default(for: .audio) else { throw Problem.notFound }
            let session = AVCaptureSession(), input = try AVCaptureDeviceInput(device: device), output = AVCaptureAudioDataOutput()
            output.audioSettings = format.settings
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddInput(input), session.canAddOutput(output) else { throw Problem.notFound }
            session.addInput(input)
            session.addOutput(output)
            session.startRunning()
            self.session = session
            // Headphones that run out of power in the middle of a sentence: go on with what's left.
            observer = NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) { [weak self] _ in
                self?.queue.async { self?.changeDevice() }
            }
        }
    }

    /// What was said before this arrives first.
    func stop() {
        queue.sync { end() }
    }

    private func end() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        session?.stopRunning()
        session = nil
        lock.withLock { latest = nil }
    }

    private func changeDevice() {
        guard let session, let device = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        if session.canAddInput(input) { session.addInput(input) }
        session.commitConfiguration()
        if !session.isRunning { session.startRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0, let sound = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
        sound.frameLength = AVAudioFrameCount(frames)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(frames), into: sound.mutableAudioBufferList) == noErr else { return }
        measure(sound)
        onSound(sound)
    }

    private func measure(_ sound: AVAudioPCMBuffer) {
        let frames = Int(sound.frameLength)
        for frame in 0..<frames {
            let sample: Float = if let whole = sound.int16ChannelData { Float(whole[0][frame]) / 32_768 } else { sound.floatChannelData?[0][frame] ?? 0 }
            sum += sample * sample
            count += 1
            guard count >= window else { continue }
            let rms = (sum / Float(count)).squareRoot()
            lock.withLock { latest = rms }
            (sum, count) = (0, 0)
        }
    }
}
