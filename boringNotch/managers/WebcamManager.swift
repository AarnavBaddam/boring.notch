//
//  WebcamManager.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 19/08/24.
//

@preconcurrency import AVFoundation
import Combine

/// The mirror's camera. It's on from `start` to `stop` and at no other time.
@MainActor
final class WebcamManager: ObservableObject {
    static let shared = WebcamManager()

    enum Status {
        case off, starting, on
        /// macOS doesn't let the app use the camera.
        case blocked
        case missing, failed
    }

    @Published private(set) var status = Status.off
    @Published private(set) var previewLayer: AVCaptureVideoPreviewLayer?

    /// Starting and stopping take a moment and must not overlap.
    private let queue = DispatchQueue(label: "BoringNotch.WebcamManager.SessionQueue", qos: .userInitiated)
    private var session: AVCaptureSession?
    private var camera: AVCaptureDevice?
    private var task: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    private init() {
        // Other cameras come and go as well, above all an iPhone nearby.
        NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)
            .receive(on: RunLoop.main)
            .sink { notice in
                MainActor.assumeIsolated {
                    guard let camera = Self.shared.camera, notice.object as? AVCaptureDevice == camera else { return }
                    Self.shared.end(as: .missing)
                }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: AVCaptureSession.runtimeErrorNotification)
            .receive(on: RunLoop.main)
            .sink { notice in
                MainActor.assumeIsolated {
                    guard let session = Self.shared.session, notice.object as? AVCaptureSession === session else { return }
                    Self.shared.end(as: .failed)
                }
            }
            .store(in: &cancellables)
    }

    func start() {
        guard status != .starting, status != .on else { return }
        status = .starting
        task = Task {
            // macOS asks the user the first time only.
            let isAllowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            guard isAllowed else { return status = .blocked }
            guard let camera = Self.bestCamera else { return status = .missing }

            let session = AVCaptureSession(), layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            (self.session, self.camera) = (session, camera)
            let isRunning = await run(session, with: camera)
            guard !Task.isCancelled else { return }
            guard isRunning else { return end(as: .failed) }
            // The view turns the picture round, so nothing else may.
            if let connection = layer.connection, connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            (previewLayer, status) = (layer, .on)
        }
    }

    func stop() { end(as: .off) }

    private func end(as new: Status) {
        task?.cancel()
        // One that is still starting has its turn first, so it ends up off as well.
        if let session { queue.async { session.stopRunning() } }
        (session, camera, previewLayer, status) = (nil, nil, nil, new)
    }

    private func run(_ session: AVCaptureSession, with camera: AVCaptureDevice) async -> Bool {
        await withCheckedContinuation { done in
            queue.async {
                guard let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return done.resume(returning: false) }
                session.addInput(input)
                session.startRunning()
                done.resume(returning: session.isRunning)
            }
        }
    }

    /// The Mac's own first, unless the lid is closed, then one that's plugged in. An iPhone may lie anywhere, so it comes last.
    private static var bestCamera: AVCaptureDevice? {
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified)
            .devices.filter { !$0.isSuspended }
        let own = all.filter { !$0.isContinuityCamera }
        return own.first { $0.deviceType == .builtInWideAngleCamera } ?? own.first ?? all.first
    }
}
