//
//  StayAwake.swift
//  boringNotch
//
//  Keeps the Mac awake: for a while, until it's stopped, while an app is open, or while Claude works.
//

import AppKit
import Combine
import Defaults
import IOKit.pwr_mgt

extension Defaults.Keys {
    static let awakeLetsScreenSleep = Key<Bool>("awakeLetsScreenSleep", default: false)
    static let awakeWithLidClosed = Key<Bool>("awakeWithLidClosed", default: false)
    /// On battery, a session ends at this charge. 0 for never.
    static let awakeBatteryLimit = Key<Int>("awakeBatteryLimit", default: 10)
}

@MainActor
final class StayAwake: ObservableObject {
    static let shared = StayAwake()

    enum Session: Equatable {
        case off
        case untilStopped
        case until(Date)
        /// For as long as this app is open.
        case whileOpen(id: String, name: String)
        /// For as long as any Claude Code session on this Mac is working.
        case whileClaudeWorks
    }

    @Published private(set) var session = Session.off
    /// Why the last one ended by itself, until another one starts.
    @Published private(set) var ending: String?
    /// macOS refused to leave the lid alone.
    @Published private(set) var lidProblem = false

    /// Between two steps Claude is idle for a moment. That isn't the end of its work.
    private static let claudePause: TimeInterval = 90
    private static let checkInterval: TimeInterval = 15

    private var assertion = IOPMAssertionID(kIOPMNullAssertionID)
    private var holdsLid = false
    private var lastWork = Date.distantPast
    private var watch: Task<Void, Never>?
    private var options: AnyCancellable?

    private init() {
        options = Publishers.Merge(Defaults.publisher(.awakeLetsScreenSleep), Defaults.publisher(.awakeWithLidClosed))
            .receive(on: RunLoop.main)
            .sink { _ in MainActor.assumeIsolated { StayAwake.shared.hold() } }
    }

    var isAwake: Bool { session != .off }

    // MARK: - Sessions

    /// Without minutes it runs until it's stopped, or the notch quits.
    func start(minutes: Int? = nil) {
        begin(minutes.map { .until(.now + TimeInterval($0 * 60)) } ?? .untilStopped)
    }

    func start(whileOpen app: NSRunningApplication) {
        guard let id = app.bundleIdentifier else { return }
        begin(.whileOpen(id: id, name: app.localizedName ?? "The app"))
    }

    func startWhileClaudeWorks() { begin(.whileClaudeWorks) }

    func stop() { begin(.off) }

    func toggle() { isAwake ? stop() : start() }

    private func begin(_ new: Session, because reason: String? = nil) {
        session = new
        ending = reason
        lastWork = .now
        hold()
        watch?.cancel()
        watch = isAwake ? Task { await follow() } : nil
    }

    private func follow() async {
        while !Task.isCancelled {
            var wait = Self.checkInterval
            if case .until(let end) = session { wait = min(wait, max(0, end.timeIntervalSinceNow)) }
            try? await Task.sleep(for: .seconds(wait))
            let reason = await reasonToEnd()
            guard !Task.isCancelled else { return }
            if let reason { return begin(.off, because: reason) }
            // macOS decides about the lid anew whenever a charger or a display comes or goes.
            if holdsLid { holdLid() }
        }
    }

    private func reasonToEnd() async -> String? {
        let battery = BatteryStatusViewModel.shared, limit = Defaults[.awakeBatteryLimit]
        if limit > 0, !battery.isPluggedIn, battery.levelBattery > 0, battery.levelBattery <= Float(limit) {
            return "Stopped at \(Int(battery.levelBattery))% battery"
        }
        switch session {
        case .off, .untilStopped:
            return nil
        case .until(let end):
            return end <= .now ? "Time's up" : nil
        case .whileOpen(let id, let name):
            return NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty ? "\(name) was closed" : nil
        case .whileClaudeWorks:
            let sessions = await XPCHelperClient.shared.claudeSessions(withActivity: false)
            if sessions?.contains(where: { $0.state == .working }) == true { lastWork = .now }
            return -lastWork.timeIntervalSinceNow > Self.claudePause ? "Claude is done" : nil
        }
    }

    // MARK: - What macOS is told

    private func hold() {
        let old = assertion
        assertion = IOPMAssertionID(kIOPMNullAssertionID)
        if isAwake {
            // The one for the screen covers the whole Mac.
            let kind = Defaults[.awakeLetsScreenSleep] ? kIOPMAssertPreventUserIdleSystemSleep : kIOPMAssertPreventUserIdleDisplaySleep
            IOPMAssertionCreateWithName(kind as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "The notch keeps this Mac awake" as CFString, &assertion)
        }
        if old != IOPMAssertionID(kIOPMNullAssertionID) { IOPMAssertionRelease(old) }
        holdLid()
    }

    private func holdLid() {
        let holds = isAwake && Defaults[.awakeWithLidClosed]
        guard holds || holdsLid else { return }
        holdsLid = holds
        Task {
            let isDone = await XPCHelperClient.shared.setLidSleepAllowed(!holds)
            if lidProblem == isDone { lidProblem = !isDone }
        }
    }
}
