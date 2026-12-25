//
//  LimitsMonitor.swift
//  boringNotch
//
//  How much of the five-hour and the weekly limit is used up, for Claude and Codex.
//

import Combine
import Defaults
import SwiftUI

extension Defaults.Keys {
    static let showLimits = Key<Bool>("showLimits", default: true)
    static let showWorkingAgents = Key<Bool>("showWorkingAgents", default: true)
    static let limitWarnings = Key<Bool>("limitWarnings", default: true)
    /// Which windows the user was told about, and at how many percent.
    static let warnedLimits = Key<[String: Int]>("warnedLimits", default: [:])
}

@MainActor
final class LimitsMonitor: ObservableObject {
    static let shared = LimitsMonitor()

    @Published private(set) var limits: [HelperLimits] = []
    @Published private(set) var isReading = false
    /// Whose bars the tab shows, when there are several.
    @Published var chosen: HelperAgent?

    private var lastRead = Date.distantPast
    private var loop: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    private static let warnings = [95, 80]

    private init() {}

    var shown: HelperLimits? { limits.first { $0.agent == chosen } ?? limits.first }

    func of(_ kind: AgentKind) -> HelperLimits? { limits.first { $0.agent.kind == kind } }

    func start() {
        guard cancellables.isEmpty else { return }
        Defaults.publisher(.showLimits).receive(on: RunLoop.main)
            .sink { change in MainActor.assumeIsolated { LimitsMonitor.shared.follow(change.newValue) } }
            .store(in: &cancellables)
    }

    private func follow(_ isOn: Bool) {
        loop?.cancel()
        guard isOn else { return limits = [] }
        loop = Task {
            // The first seconds after a start belong to the rest of the Mac.
            try? await Task.sleep(for: .seconds(6))
            while !Task.isCancelled {
                let isWorking = AgentMonitor.shared.sessions?.contains { $0.state == .working && $0.kind != .localModel } == true
                await refresh(ifOlderThan: isWorking ? 240 : 1800)
                tellWhatIsBack()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// Asking takes two seconds and starts a program, so it doesn't happen more often than it has to.
    func refresh(ifOlderThan age: Double = 60) async {
        let hasEnded = limits.contains { $0.windows.contains { ($0.reset ?? .distantFuture) <= .now && $0.reset! > lastRead } }
        guard Defaults[.showLimits], !isReading, -lastRead.timeIntervalSinceNow > (hasEnded ? 20 : age) else { return }
        isReading = true
        let new = await XPCHelperClient.shared.agentLimits()
        (isReading, lastRead) = (false, .now)
        // One that didn't answer this time keeps what it said last.
        let all = HelperAgent.allCases.compactMap { agent in new.first { $0.agent == agent } ?? limits.first { $0.agent == agent } }
        if all != limits { withAnimation(Motion.value) { limits = all } }
        new.forEach(warn)
    }

    // MARK: - News

    private func warn(about limits: HelperLimits) {
        guard Defaults[.limitWarnings] else { return }
        for window in limits.windows {
            guard let level = Self.warnings.first(where: { window.used >= Double($0) }), let reset = window.reset else { continue }
            let key = window.key(for: limits.agent)
            guard Defaults[.warnedLimits][key] ?? 0 < level else { continue }
            Defaults[.warnedLimits][key] = level
            NotchNews.shared.show(.init(symbol: "gauge.with.needle.fill", tint: level > 90 ? .red : .orange,
                                        title: "\(limits.agent.kind.name): \(window.title(isLong: true))",
                                        text: "\(Int(window.used))% used, resets \(reset.whenFromNow)", page: .agents))
        }
    }

    /// Whoever had run out can go on.
    private func tellWhatIsBack() {
        for limits in limits {
            for window in limits.windows {
                let key = window.key(for: limits.agent)
                guard let reset = window.reset, reset <= .now, let level = Defaults[.warnedLimits][key] else { continue }
                Defaults[.warnedLimits][key] = nil
                guard level > 90, Defaults[.limitWarnings] else { continue }
                NotchNews.shared.show(.init(symbol: "checkmark.circle.fill", tint: limits.agent.kind.color, title: "\(limits.agent.kind.name) is ready again",
                                            text: "Your \(window.title(isLong: true)) has started over", page: .agents))
            }
        }
    }
}

// MARK: - In words

extension HelperAgent: CaseIterable {
    static let allCases: [HelperAgent] = [.claude, .codex]
}

extension HelperLimits {
    /// The shortest window counts first, then what covers everything.
    var main: [Window] {
        let general = windows.filter { $0.scope == nil }.sorted { ($0.minutes ?? .max) < ($1.minutes ?? .max) }
        // One for a single model only matters when it's closer to its end than the rest.
        let tightest = windows.filter { $0.scope != nil }.max { $0.used < $1.used }
        return general + (tightest.map { $0.used >= 50 && $0.used > general.last?.used ?? 0 ? [$0] : [] } ?? [])
    }

    var first: Window? { main.first }
    var second: Window? { main.count > 1 ? main[1] : nil }
}

extension HelperLimits.Window {
    /// Nothing is used up any more once it has started over.
    var used: Double { (reset ?? .distantFuture) <= .now ? 0 : min(100, max(0, percent)) }

    func title(isLong: Bool = false) -> String {
        if let scope { return isLong ? "weekly limit for \(scope)" : scope }
        switch minutes {
        case 300: return isLong ? "5-hour limit" : "5 hours"
        case 10_080: return isLong ? "weekly limit" : "Week"
        case let minutes? where (40_320...44_640).contains(minutes): return isLong ? "monthly limit" : "Month"
        case let minutes? where minutes >= 1440: return isLong ? "\(minutes / 1440)-day limit" : "\(minutes / 1440) days"
        case let minutes?: return isLong ? "\(minutes / 60)-hour limit" : "\(minutes / 60) hours"
        case nil: return isLong ? "limit" : "Limit"
        }
    }

    /// The same window keeps its key, even when its end is a few seconds off.
    fileprivate func key(for agent: HelperAgent) -> String {
        "\(agent.rawValue) \(minutes ?? 0) \(scope ?? "") \(Int((reset?.timeIntervalSince1970 ?? 0) / 600))"
    }

    var color: Color { used >= 95 ? .red : used >= 80 ? .orange : .white }
}

extension Date {
    /// "in 2 h 10 min", "Monday at 9:00", "12 Jan at 9:00"
    var whenFromNow: String {
        let seconds = timeIntervalSinceNow
        if seconds < 60 { return "now" }
        if seconds < 20 * 3600 { return "in \(shortTimeLeft)" }
        let time = formatted(date: .omitted, time: .shortened)
        return seconds < 6.5 * 86_400 ? "\(formatted(.dateTime.weekday(.wide))) at \(time)" : "\(formatted(.dateTime.day().month(.abbreviated))) at \(time)"
    }

    /// "2 h 10 min", "45 min", "Mon", "12 Jan"
    var shortTimeLeft: String {
        let minutes = max(1, Int((timeIntervalSinceNow / 60).rounded()))
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 20 * 60 { return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min" }
        return timeIntervalSinceNow < 6.5 * 86_400 ? formatted(.dateTime.weekday(.abbreviated)) : formatted(.dateTime.day().month(.abbreviated))
    }
}
