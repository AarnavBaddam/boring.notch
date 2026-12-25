//
//  AgentsTabView.swift
//  boringNotch
//
//  The agents tab: every Claude Code and Codex session on this Mac, what it's doing, and a click to get there.
//

import Defaults
import SwiftUI

struct AgentsTabView: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var agents = AgentMonitor.shared
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @Default(.showAgentsTab) private var showAgentsTab

    var body: some View {
        ZStack {
            if let alert = agents.reviewed {
                AgentCard(alert: alert, room: 128, onBack: { agents.review(nil) })
                    .id(alert.id)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { agents.reviewHeight = $0 }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.quickLeave(SideSlide(distance: 60)))
            } else {
                HStack(alignment: .top, spacing: 16) {
                    AgentSummary(sessions: agents.shownSessions ?? []) { agents.review(agents.alerts.first) }
                        .frame(width: 128)
                        .cascade(0)
                    list
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                }
                .transition(.quickLeave(SideSlide(distance: -60)))
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Scrolling the list must not close the notch.
        .onHover { vm.isHoveringCalendar = $0 }
        .onAppear { agents.watch(true) }
        .onDisappear {
            agents.watch(false)
            agents.review(nil)
            vm.isHoveringCalendar = false
        }
        .onChange(of: showAgentsTab, initial: true) { _, isShown in
            if !isShown { coordinator.show(.home) }
        }
    }

    /// Those with a question come first.
    private var sessions: [HelperClaudeSession]? {
        let questions = agents.questions
        return agents.shownSessions.map { all in all.filter { questions[$0.id] != nil } + all.filter { questions[$0.id] == nil } }
    }

    @ViewBuilder private var list: some View {
        if let sessions, !sessions.isEmpty {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 5) {
                    ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                        AgentRow(session: session, alert: agents.questions[session.id]) {
                            await agents.open(session.id)
                        } onOpened: {
                            withAnimation(Motion.close) { vm.close() }
                        }
                        .contextMenu { Button("Hide from the notch") { agents.hide(session) } }
                        .swipeAway("Hide", symbol: "eye.slash.fill") { agents.hide(session) }
                        .cascade(index + 1)
                        .softScrollEdges()
                        .transition(.scale(scale: 0.95).combined(with: .opacity))
                    }
                    if agents.hiddenCount > 0 { showHidden.padding(.top, 3) }
                }
                .padding(.bottom, 8)
            }
            .defaultScrollAnchor(.top)
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 12)
                }
            }
        } else if agents.sessions == nil {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 4) {
                AgentStar(size: 22)
                Text("No agents right now").font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.85)).padding(.top, 2)
                if agents.hiddenCount > 0 {
                    showHidden.padding(.top, 3)
                } else {
                    Text("Claude Code and Codex sessions show up here as soon as you start one.").font(.caption).foregroundStyle(.gray)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .cascade(1)
        }
    }

    private var showHidden: some View {
        CapsuleButton(title: "Show \(agents.hiddenCount) hidden", symbol: "eye", action: agents.showHidden)
            .contentTransition(.numericText())
            .transition(.scale(scale: 0.8).combined(with: .opacity))
    }
}

// MARK: - At a glance

private struct AgentSummary: View {
    let sessions: [HelperClaudeSession]
    let onReview: () -> Void
    @ObservedObject private var agents = AgentMonitor.shared
    @Default(.claudeAlerts) private var claudeAlerts
    @Default(.showLimits) private var showLimits

    private var asksToConnect: Bool { claudeAlerts && !agents.isConnected }
    private var working: Int { sessions.count { $0.state == .working && agents.questions[$0.id] == nil } }
    private var waiting: Int { sessions.count { $0.state == .waiting } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Agents")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.claude)
            Text("\(working)")
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText(value: Double(working)))
                .frame(height: 42)
            Text(working == 1 ? "agent working" : "agents working")
                .font(.caption)
                .foregroundStyle(.gray)
            Spacer(minLength: 4)
            ZStack(alignment: .bottomLeading) { footer }
            if showLimits && !asksToConnect && agents.problem == nil {
                LimitBars().padding(.top, 8).transition(.blurReplace)
            }
        }
        .lineLimit(1)
        .animation(Motion.value, value: working)
        .animation(Motion.tab, value: waiting)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder private var footer: some View {
        if let problem = agents.problem {
            Text(problem)
                .font(.caption2)
                .foregroundStyle(.orange)
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.blurReplace)
        } else if let outcome = agents.outcome {
            Label(outcome.text, systemImage: outcome.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .transition(.blurReplace)
        } else if !agents.questions.isEmpty {
            CapsuleButton(title: agents.alerts.count == 1 ? "1 needs you" : "\(agents.alerts.count) need you", symbol: "hand.raised.fill", isMain: true, action: onReview)
                .transition(.blurReplace)
        } else if asksToConnect {
            VStack(alignment: .leading, spacing: 5) {
                Text("Answer Claude from the notch")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                CapsuleButton(title: "Connect…", isMain: true) { SettingsWindowController.shared.showWindow(page: "Agents") }
            }
            .transition(.blurReplace)
        } else if waiting > 0 {
            Label(waiting == 1 ? "1 needs you" : "\(waiting) need you", systemImage: "hand.raised.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
                .transition(.blurReplace)
        }
    }
}

// MARK: - One session

/// Bounces when it comes up, then keeps still.
private struct RaisedHand: View {
    @State private var arrivals = 0

    var body: some View {
        Image(systemName: "hand.raised.fill")
            .foregroundStyle(.orange)
            .symbolEffect(.bounce, options: .repeat(2), value: arrivals)
            .onAppear { if !Motion.isReduced { arrivals += 1 } }
    }
}

private struct AgentRow: View {
    let session: HelperClaudeSession
    /// Something of it that can be answered here.
    let alert: AgentMonitor.Alert?
    let open: () async -> Bool
    let onOpened: () -> Void
    @State private var isHovering = false
    @State private var isOpening = false

    private static let mostHelpers = 3

    private var state: HelperClaudeSession.State { alert == nil ? session.state : .waiting }

    private var tint: Color {
        switch state {
        case .waiting: .orange
        case .working: session.kind.color
        case .idle: .white
        }
    }

    var body: some View {
        Button(action: go) { content }
            .buttonStyle(.pressable(0.985))
            .overlay(alignment: .topTrailing) {
                if let alert {
                    CapsuleButton(title: "Review", isMain: true) { AgentMonitor.shared.review(alert) }
                        .padding(9)
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                }
            }
            .onHover { isHovering = $0 }
            .animation(Motion.hover, value: isHovering)
            .animation(Motion.tab, value: session.helpers.map(\.id))
            .help("Go to “\(session.name)”")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                sign.frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(session.name)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.white)
                            .layoutPriority(1)
                        Text(place).font(.caption2).foregroundStyle(.white.opacity(0.5))
                    }
                    Text(activity)
                        .font(.caption)
                        .foregroundStyle(state == .waiting ? .orange : .white.opacity(0.65))
                        .contentTransition(.opacity)
                        .animation(Motion.value, value: activity)
                }
                .lineLimit(1)
                .truncationMode(.tail)
                Spacer(minLength: 0)
                trailing
            }
            if !session.helpers.isEmpty { helpers.transition(.blurReplace) }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity((state == .idle ? 0.06 : 0.13) + (isHovering ? 0.08 : 0)))
                .animation(Motion.value, value: state)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var sign: some View {
        ZStack {
            switch state {
            case .working:
                AgentStar(isWorking: true, kind: session.kind).transition(.blurReplace)
            case .waiting:
                RaisedHand().transition(.blurReplace)
            case .idle:
                Image(systemName: "checkmark").foregroundStyle(.white.opacity(0.45)).transition(.blurReplace)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .animation(Motion.value, value: state)
    }

    private var place: String {
        let folder = session.folder.shortPath == "~" ? nil : (session.folder as NSString).lastPathComponent
        // The name of a scratch folder says nothing.
        let known = folder.flatMap { $0 == session.name || $0.hasPrefix("scratch-") ? nil : $0 }
        return [session.placeTitle, known].compactMap { $0 }.joined(separator: " · ")
    }

    private var activity: String {
        if let alert { return alert.wish.prefix(1).uppercased() + alert.wish.dropFirst() }
        guard session.activity.isEmpty else { return session.activity }
        switch session.state {
        case .working: return "Working"
        case .waiting: return "Needs you"
        case .idle: return "Waiting for you to continue"
        }
    }

    @ViewBuilder private var trailing: some View {
        ZStack(alignment: .trailing) {
            if isOpening {
                ProgressView().controlSize(.mini).transition(.opacity)
            } else if alert != nil {
                EmptyView()
            } else if isHovering {
                Image(systemName: "arrow.up.forward").font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: state == .working || state == .waiting ? 1 : 20)) { context in
                    Text(age(at: context.date))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.gray)
                        .contentTransition(.numericText())
                }
                .transition(.opacity)
            }
        }
        .fixedSize()
        .frame(minWidth: alert == nil ? 34 : 0, alignment: .trailing)
        if alert != nil {
            // Room for the button on top, which has to be one of its own.
            CapsuleButton(title: "Review", isMain: true) {}.hidden().accessibilityHidden(true)
        }
    }

    /// How long it has been at it, or how long ago it stopped.
    private func age(at now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(session.since)))
        let text = seconds < 60 ? "\(seconds)s" : seconds < 3600 ? "\(seconds / 60)m" : seconds < 86_400 ? "\(seconds / 3600)h" : "\(seconds / 86_400)d"
        guard session.state == .working || session.state == .waiting else { return seconds < 60 ? "now" : "\(text) ago" }
        return seconds >= 60 && seconds < 600 ? "\(seconds / 60)m \(seconds % 60)s" : text
    }

    private var helpers: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(session.helpers.prefix(Self.mostHelpers)) { helper in
                HStack(spacing: 6) {
                    AgentStar(isWorking: true, kind: session.kind, size: 10)
                    Text(helper.title).foregroundStyle(.white.opacity(0.8)).layoutPriority(1)
                    Text(helper.activity).foregroundStyle(.white.opacity(0.5)).contentTransition(.opacity)
                }
                .font(.caption2)
                .lineLimit(1)
            }
            if session.helpers.count > Self.mostHelpers {
                Text("and \(session.helpers.count - Self.mostHelpers) more").font(.caption2).foregroundStyle(.white.opacity(0.5)).padding(.leading, 16)
            }
        }
        .padding(.leading, 31)
    }

    private func go() {
        guard !isOpening else { return }
        Task {
            // The spinner is for a slow answer only, such as macOS asking first.
            let spinner = Task {
                try await Task.sleep(for: .milliseconds(400))
                withAnimation(Motion.quick) { isOpening = true }
            }
            let isOpen = await open()
            spinner.cancel()
            withAnimation(Motion.quick) { isOpening = false }
            if isOpen { onOpened() }
        }
    }
}
