//
//  LimitsView.swift
//  boringNotch
//
//  The five-hour and the weekly limit: rings in the header and beside the camera, bars in the agents tab.
//

import Defaults
import SwiftUI

/// The outer ring is the shortest window, the inner one the week.
struct LimitRings: View {
    let limits: HelperLimits
    var size: CGFloat = 20

    var body: some View {
        // Ends pass while nobody asks, so look at the clock now and then.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            ZStack {
                if let first = limits.first { ring(first, inset: 0) }
                if let second = limits.second { ring(second, inset: size * 0.2, opacity: 0.75) }
            }
            .frame(width: size, height: size)
        }
    }

    private func ring(_ window: HelperLimits.Window, inset: CGFloat, opacity: Double = 1) -> some View {
        let color = window.used >= 80 ? window.color : limits.agent.kind.color, width = size * 0.125
        return ZStack {
            Circle().inset(by: inset + width / 2).stroke(color.opacity(0.25), lineWidth: width)
            Circle().inset(by: inset + width / 2)
                .trim(from: 0, to: max(0.001, window.used / 100))
                .stroke(color.opacity(opacity), style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(Motion.value, value: window.used)
    }
}

/// In the open notch's header, on every page.
struct LimitsButton: View {
    @ObservedObject private var monitor = LimitsMonitor.shared
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @Default(.showLimits) private var showLimits
    @Default(.showMirror) private var showMirror
    @State private var isHovering = false

    var body: some View {
        if showLimits, !monitor.limits.isEmpty {
            Button { coordinator.show(.agents) } label: {
                HStack(spacing: 7) {
                    ForEach(monitor.limits) { limits in
                        HStack(spacing: 4) {
                            LimitRings(limits: limits, size: 17)
                            // Two of them, or the camera's button, leave no room for numbers.
                            if let first = limits.first, monitor.limits.count == 1, !showMirror {
                                Text("\(Int(first.used))%")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(first.color)
                                    .contentTransition(.numericText(value: first.used))
                            }
                        }
                    }
                }
                .padding(.horizontal, 7)
                .frame(height: 30)
                .background(Capsule().fill(.white.opacity(isHovering ? 0.12 : 0)))
                .contentShape(Capsule())
            }
            .buttonStyle(.pressable(0.9))
            .onHover { isHovering = $0 }
            .animation(Motion.hover, value: isHovering)
            .help(monitor.limits.map(\.summary).joined(separator: "\n"))
            .accessibilityLabel(monitor.limits.map(\.summary).joined(separator: ", "))
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }
}

extension HelperLimits {
    /// "Claude: 5-hour limit 62% used, resets in 2 h 10 min"
    var summary: String {
        main.map { window in
            "\(agent.kind.name): \(window.title(isLong: true)) \(Int(window.used))% used" + (window.reset.map { ", resets \($0.whenFromNow)" } ?? "")
        }.joined(separator: "\n")
    }
}

/// In the agents tab, under the number.
struct LimitBars: View {
    @ObservedObject private var monitor = LimitsMonitor.shared

    var body: some View {
        ZStack { bars }
            .task { await monitor.refresh() }
    }

    @ViewBuilder private var bars: some View {
        if let shown = monitor.shown {
            VStack(alignment: .leading, spacing: 6) {
                if monitor.limits.count > 1 {
                    HStack(spacing: 5) {
                        ForEach(monitor.limits) { limits in
                            let isChosen = limits.agent == shown.agent
                            Button { withAnimation(Motion.tab) { monitor.chosen = limits.agent } } label: {
                                AgentStar(kind: limits.agent.kind, size: 11)
                                    .opacity(isChosen ? 1 : 0.45)
                                    .frame(width: 26, height: 17)
                                    .background(Capsule().fill(.white.opacity(isChosen ? 0.14 : 0.05)))
                            }
                            .buttonStyle(.pressable)
                            .help(limits.agent.kind.title)
                            .accessibilityLabel(limits.agent.kind.title)
                            .accessibilityAddTraits(isChosen ? .isSelected : [])
                        }
                    }
                }
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    VStack(spacing: 6) {
                        ForEach(Array(shown.main.enumerated()), id: \.offset) { _, window in LimitBar(window: window, tint: shown.agent.kind.color) }
                    }
                }
                .id(shown.agent)
                .transition(.blurReplace)
            }
            .help(shown.summary)
        }
    }
}

struct LimitBar: View {
    let window: HelperLimits.Window
    let tint: Color

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 0) {
                Text(window.title()).foregroundStyle(.white.opacity(0.85))
                if let reset = window.reset, reset > .now { Text(" · \(reset.shortTimeLeft)").foregroundStyle(.white.opacity(0.5)) }
                Spacer(minLength: 4)
                Text("\(Int(window.used))%")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(window.color)
                    .contentTransition(.numericText(value: window.used))
            }
            .font(.system(size: 10))
            .lineLimit(1)
            GeometryReader { space in
                Capsule().fill(.white.opacity(0.13))
                Capsule()
                    .fill(window.used >= 80 ? window.color : tint)
                    .frame(width: max(window.used > 0 ? 4 : 0, space.size.width * window.used / 100))
            }
            .frame(height: 4)
        }
        .animation(Motion.value, value: window.used)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Beside the camera

/// While an agent works and nothing else needs the place: its moving sign, and how much of the limit is gone.
struct WorkingActivity: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var agents = AgentMonitor.shared
    @ObservedObject private var monitor = LimitsMonitor.shared

    var body: some View {
        let side = max(0, vm.effectiveClosedNotchHeight - 12), kind = agents.working.first?.kind ?? .claude
        HStack {
            AgentStar(isWorking: true, kind: kind).frame(width: side, height: side)
            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width - cornerRadiusInsets.closed.top)
            ZStack {
                if let limits = monitor.of(kind) {
                    LimitRings(limits: limits, size: min(18, side)).transition(.blurReplace)
                } else if agents.working.count > 1 {
                    Text("\(agents.working.count)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(kind.color)
                        .contentTransition(.numericText(value: Double(agents.working.count)))
                        .transition(.blurReplace)
                }
            }
            .frame(width: side, height: side)
        }
        .frame(height: vm.effectiveClosedNotchHeight)
        .accessibilityElement()
        .accessibilityLabel(agents.working.count == 1 ? "An agent is working" : "\(agents.working.count) agents are working")
    }
}

// MARK: - Settings

struct LimitsSection: View {
    @ObservedObject private var monitor = LimitsMonitor.shared
    @Default(.showLimits) private var showLimits

    var body: some View {
        Section {
            Defaults.Toggle(key: .showLimits) { Text("Show my 5-hour and weekly limits") }
            if showLimits {
                Defaults.Toggle(key: .limitWarnings) { Text("Tell me at 80% and 95%, and when I can go on") }
                ForEach(monitor.limits) { limits in
                    HStack(spacing: 14) {
                        AgentStar(kind: limits.agent.kind, size: 18)
                        ForEach(Array(limits.main.enumerated()), id: \.offset) { _, window in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Text(window.title())
                                    Text("\(Int(window.used))%").fontWeight(.semibold).foregroundStyle(window.used >= 80 ? window.color : .primary)
                                }
                                ProgressView(value: window.used, total: 100).tint(window.used >= 80 ? window.color : limits.agent.kind.color)
                                if let reset = window.reset { Text("Resets \(reset.whenFromNow)").font(.caption).foregroundStyle(.secondary) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.vertical, 2)
                }
                if monitor.limits.isEmpty {
                    Text(monitor.isReading ? "Asking…" : "Neither Claude Code nor Codex has told its limits yet. That needs a sign-in with a plan, not an API key.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Limits")
        } footer: {
            Text("Claude Code and Codex are asked themselves. The notch doesn't see your sign-in, and asking doesn't use anything up.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .task { await monitor.refresh(ifOlderThan: 30) }
    }
}
