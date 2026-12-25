import Foundation
import Cocoa
import AsyncXPCConnection

final class XPCHelperClient {
    nonisolated static let shared = XPCHelperClient()
    
    private let serviceName = "theboringteam.boringnotch.BoringNotchXPCHelper"
    
    private var remoteService: RemoteXPCService<BoringNotchXPCHelperProtocol>?
    private var connection: NSXPCConnection?
    private var lastKnownAuthorization: Bool?
    
    nonisolated private init() {}
    
    deinit {
        connection?.invalidate()
    }
    
    // MARK: - Connection Management (Main Actor Isolated)
    
    @MainActor
    private func ensureRemoteService() -> RemoteXPCService<BoringNotchXPCHelperProtocol> {
        if let existing = remoteService {
            return existing
        }
        
        let conn = NSXPCConnection(serviceName: serviceName)
        
        conn.interruptionHandler = { [weak self] in
            Task { @MainActor in
                self?.connection = nil
                self?.remoteService = nil
            }
        }
        
        conn.invalidationHandler = { [weak self] in
            Task { @MainActor in
                self?.connection = nil
                self?.remoteService = nil
            }
        }
        
        conn.resume()
        
        let service = RemoteXPCService<BoringNotchXPCHelperProtocol>(
            connection: conn,
            remoteInterface: BoringNotchXPCHelperProtocol.self
        )
        
        connection = conn
        remoteService = service
        return service
    }
    
    @MainActor
    private func getRemoteService() -> RemoteXPCService<BoringNotchXPCHelperProtocol>? {
        remoteService
    }
    
    @MainActor
    private func notifyAuthorizationChange(_ granted: Bool) {
        guard lastKnownAuthorization != granted else { return }
        lastKnownAuthorization = granted
        NotificationCenter.default.post(
            name: .accessibilityAuthorizationChanged,
            object: nil,
            userInfo: ["granted": granted]
        )
    }
    
    // MARK: - Accessibility
    
    nonisolated func requestAccessibilityAuthorization() {
        Task {
            let service = await MainActor.run {
                ensureRemoteService()
            }
            try? await service.withService { service in
                service.requestAccessibilityAuthorization()
            }
        }
    }
    
    nonisolated func isAccessibilityAuthorized() async -> Bool {
        do {
            let service = await MainActor.run {
                ensureRemoteService()
            }
            let result: Bool = try await service.withContinuation { service, continuation in
                service.isAccessibilityAuthorized { authorized in
                    continuation.resume(returning: authorized)
                }
            }
            await MainActor.run {
                notifyAuthorizationChange(result)
            }
            return result
        } catch {
            return false
        }
    }
    
    nonisolated func ensureAccessibilityAuthorization(promptIfNeeded: Bool) async -> Bool {
        do {
            let service = await MainActor.run {
                ensureRemoteService()
            }
            let result: Bool = try await service.withContinuation { service, continuation in
                service.ensureAccessibilityAuthorization(promptIfNeeded) { authorized in
                    continuation.resume(returning: authorized)
                }
            }
            await MainActor.run {
                notifyAuthorizationChange(result)
            }
            return result
        } catch {
            return false
        }
    }
    
    // MARK: - Keyboard Brightness
    
    nonisolated func isKeyboardBrightnessAvailable() async -> Bool {
        do {
            let service = await MainActor.run {
                ensureRemoteService()
            }
            return try await service.withContinuation { service, continuation in
                service.isKeyboardBrightnessAvailable { available in
                    continuation.resume(returning: available)
                }
            }
        } catch {
            return false
        }
    }
    
    nonisolated func currentKeyboardBrightness() async -> Float? {
        do {
            let service = await MainActor.run {
                ensureRemoteService()
            }
            let result: NSNumber? = try await service.withContinuation { service, continuation in
                service.currentKeyboardBrightness { value in
                    continuation.resume(returning: value)
                }
            }
            return result?.floatValue
        } catch {
            return nil
        }
    }
    
    nonisolated func setKeyboardBrightness(_ value: Float) async -> Bool {
        do {
            let service = await MainActor.run {
                ensureRemoteService()
            }
            return try await service.withContinuation { service, continuation in
                service.setKeyboardBrightness(value) { success in
                    continuation.resume(returning: success)
                }
            }
        } catch {
            return false
        }
    }
    
    // MARK: - Screen Brightness
    
    nonisolated func isScreenBrightnessAvailable() async -> Bool {
        do {
            let service = await MainActor.run {
                ensureRemoteService()
            }
            return try await service.withContinuation { service, continuation in
                service.isScreenBrightnessAvailable { available in
                    continuation.resume(returning: available)
                }
            }
        } catch {
            return false
        }
    }
    
    nonisolated func currentScreenBrightness() async -> Float? {
        do {
            let service = await MainActor.run {
                ensureRemoteService()
            }
            let result: NSNumber? = try await service.withContinuation { service, continuation in
                service.currentScreenBrightness { value in
                    continuation.resume(returning: value)
                }
            }
            return result?.floatValue
        } catch {
            return nil
        }
    }
    
    nonisolated func setScreenBrightness(_ value: Float) async -> Bool {
        do {
            let service = await MainActor.run {
                ensureRemoteService()
            }
            return try await service.withContinuation { service, continuation in
                service.setScreenBrightness(value) { success in
                    continuation.resume(returning: success)
                }
            }
        } catch {
            return false
        }
    }
    
    // MARK: - External Display Brightness
    
    nonisolated func externalDisplayBrightness(displayID: CGDirectDisplayID) async -> Float? {
        do {
            let service = await MainActor.run {
                ensureRemoteService()
            }
            let result: NSNumber? = try await service.withContinuation { service, continuation in
                service.externalDisplayBrightness(displayID) { value in
                    continuation.resume(returning: value)
                }
            }
            return result?.floatValue
        } catch {
            return nil
        }
    }
    
    nonisolated func setExternalDisplayBrightness(_ value: Float, displayID: CGDirectDisplayID) async -> Bool {
        do {
            let service = await MainActor.run {
                ensureRemoteService()
            }
            return try await service.withContinuation { service, continuation in
                service.setExternalDisplayBrightness(value, displayID: displayID) { success in
                    continuation.resume(returning: success)
                }
            }
        } catch {
            return false
        }
    }
    
    // MARK: - Dictation
    
    nonisolated func dictation(hidingCircle: Bool) async -> HelperDictation? {
        await decoded(HelperDictation.self) { $0.dictation(hidingCircle: hidingCircle, with: $1) }
    }
    
    nonisolated func performDictationAction(_ action: String, message: Int = 0, button: Int = 0) async {
        let service = await MainActor.run { ensureRemoteService() }
        try? await service.withService { $0.performDictationAction(action, message: message, button: button) }
    }
    
    /// The reply comes on a background queue, so the app can wait for it while quitting.
    @MainActor func showDictationCircle(_ done: @escaping @Sendable () -> Void) {
        let helper = connection?.remoteObjectProxyWithErrorHandler { _ in done() } as? BoringNotchXPCHelperProtocol
        guard let helper else { return done() }
        helper.showDictationCircle(with: done)
    }

    // MARK: - Typing and the lid

    /// False when Accessibility isn't allowed.
    nonisolated func insertText(_ text: String) async -> Bool {
        let service = await MainActor.run { ensureRemoteService() }
        let result: Bool? = try? await service.withContinuation { service, continuation in
            service.insertText(text) { continuation.resume(returning: $0) }
        }
        return result ?? false
    }

    nonisolated func pressKeys(_ key: Int, modifiers: UInt64) async -> Bool {
        let service = await MainActor.run { ensureRemoteService() }
        let result: Bool? = try? await service.withContinuation { service, continuation in
            service.pressKeys(key, modifiers: modifiers) { continuation.resume(returning: $0) }
        }
        return result ?? false
    }

    nonisolated func setLidSleepAllowed(_ isAllowed: Bool) async -> Bool {
        let service = await MainActor.run { ensureRemoteService() }
        let result: Bool? = try? await service.withContinuation { service, continuation in
            service.setLidSleepAllowed(isAllowed) { continuation.resume(returning: $0) }
        }
        return result ?? false
    }
    
    // MARK: - Claude Code
    
    nonisolated func claudeRequests(after version: Int) async -> HelperClaudeRequests? {
        await decoded(HelperClaudeRequests.self) { $0.claudeRequests(after: version, with: $1) }
    }
    
    /// False when Claude doesn't wait for it anymore.
    nonisolated func answerClaudeRequest(_ id: String, with answer: HelperClaudeAnswer) async -> Bool {
        guard let data = try? JSONEncoder().encode(answer) else { return false }
        let service = await MainActor.run { ensureRemoteService() }
        let result: Bool? = try? await service.withContinuation { service, continuation in
            service.answerClaudeRequest(id, with: data) { continuation.resume(returning: $0) }
        }
        return result ?? false
    }
    
    nonisolated func stopClaudeRequests() async {
        let service = await MainActor.run { ensureRemoteService() }
        try? await service.withService { $0.stopClaudeRequests() }
    }
    
    nonisolated func claudeFolders() async -> [HelperClaudeFolder] {
        await decoded([HelperClaudeFolder].self) { $0.claudeFolders(with: $1) } ?? []
    }
    
    /// What went wrong, or nil.
    nonisolated func connectClaude(_ folder: String, isOn: Bool) async -> String? {
        await text { $0.connectClaude(folder, isOn: isOn, with: $1) }
    }
    
    nonisolated func claudeSessions(withActivity: Bool) async -> [HelperClaudeSession]? {
        await decoded([HelperClaudeSession].self) { $0.claudeSessions(withActivity: withActivity, with: $1) }
    }
    
    /// What went wrong, or nil.
    nonisolated func openClaudeSession(_ id: String) async -> String? {
        await text { $0.openClaudeSession(id, with: $1) }
    }

    /// Of those that answered.
    nonisolated func agentLimits() async -> [HelperLimits] {
        await decoded([HelperLimits].self) { $0.agentLimits(with: $1) } ?? []
    }
    
    private nonisolated func text(
        _ request: @escaping (BoringNotchXPCHelperProtocol, @escaping (String?) -> Void) -> Void
    ) async -> String? {
        let service = await MainActor.run { ensureRemoteService() }
        let result: String?? = try? await service.withContinuation { service, continuation in
            request(service) { continuation.resume(returning: $0) }
        }
        guard let result else { return "The notch's helper didn't answer. Try again." }
        return result
    }
    
    // MARK: - Windows of other apps
    
    /// Nil when Accessibility access is missing or the helper can't be reached.
    nonisolated func appWindows(pids: [pid_t]) async -> [HelperWindow]? {
        await decoded([HelperWindow].self) { service, reply in
            service.appWindows(pids.map { NSNumber(value: $0) }, with: reply)
        }
    }
    
    nonisolated func dockItem(at point: CGPoint) async -> HelperAppIcon? {
        await decoded(HelperAppIcon.self) { $0.dockItem(atX: point.x, y: point.y, with: $1) }
    }
    
    nonisolated func spotifyPlaylists() async -> [HelperPlaylist]? {
        await decoded([HelperPlaylist].self) { $0.spotifyPlaylists(with: $1) }
    }
    
    nonisolated func appSwitcherSelection() async -> HelperAppIcon? {
        await decoded(HelperAppIcon.self) { $0.appSwitcherSelection(with: $1) }
    }
    
    @discardableResult
    nonisolated func performWindowAction(_ action: String, windowID: CGWindowID, pid: pid_t) async -> Bool {
        let service = await MainActor.run { ensureRemoteService() }
        let result: Bool? = try? await service.withContinuation { service, continuation in
            service.performWindowAction(action, windowID: windowID, pid: pid) { continuation.resume(returning: $0) }
        }
        return result ?? false
    }
    
    private nonisolated func decoded<T: Decodable>(
        _ type: T.Type, _ request: @escaping (BoringNotchXPCHelperProtocol, @escaping (Data?) -> Void) -> Void
    ) async -> T? {
        let service = await MainActor.run { ensureRemoteService() }
        let data: Data?? = try? await service.withContinuation { service, continuation in
            request(service) { continuation.resume(returning: $0) }
        }
        guard let data, let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

extension Notification.Name {
    static let accessibilityAuthorizationChanged = Notification.Name("accessibilityAuthorizationChanged")
}


