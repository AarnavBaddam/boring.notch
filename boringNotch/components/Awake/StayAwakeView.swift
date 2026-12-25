//
//  StayAwakeView.swift
//  boringNotch
//
//  Keeping the Mac awake: a tab, a row of buttons for the home screen, and settings.
//

import Defaults
import SwiftUI

/// Height the home screen gains for the button row, including the gap above it.
let homeAwakeButtonsHeight: CGFloat = 36

// MARK: - Tab

struct AwakeView: View {
    @ObservedObject private var awake = StayAwake.shared
    @ObservedObject private var agents = AgentMonitor.shared
    @Default(.awakeLetsScreenSleep) private var letsScreenSleep
    @Default(.awakeWithLidClosed) private var worksWithLidClosed

    private let lengths: [(label: String, minutes: Int)] = [
        ("15 min", 15), ("30 min", 30), ("1 hour", 60), ("2 hours", 120), ("4 hours", 240),
    ]

    var body: some View {
        VStack(spacing: 9) {
            heading.cascade(0)
            HStack(spacing: 7) {
                ForEach(lengths, id: \.minutes) { length in
                    AwakePill(title: length.label) { awake.start(minutes: length.minutes) }
                }
                AwakePill(title: "No limit", icon: "infinity", isOn: awake.session == .untilStopped) { awake.start() }
            }
            .cascade(1)
            HStack(spacing: 7) {
                AppMenu()
                if agents.isInstalled {
                    AwakePill(title: "While agents work", icon: "sparkle", isOn: awake.session == .whileClaudeWorks,
                              help: "Until every session on this Mac is done") { awake.startWhileClaudeWorks() }
                }
                AwakePill(title: "Screen can turn off", icon: "moon.fill", isOn: letsScreenSleep,
                          help: "Your Mac stays awake but the screen can sleep") { letsScreenSleep.toggle() }
                AwakePill(title: "Lid closed", icon: "laptopcomputer", isOn: worksWithLidClosed,
                          help: "Your Mac goes on with its lid closed. Give it air: not in a bag.") { worksWithLidClosed.toggle() }
            }
            .cascade(2)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var heading: some View {
        HStack(spacing: 7) {
            Image(systemName: awake.isAwake ? "cup.and.saucer.fill" : "moon.zzz.fill")
                .foregroundStyle(awake.isAwake ? Color.effectiveAccent : .gray)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: awake.isAwake)
            Text(title)
                .contentTransition(.opacity)
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer()
            AwakeTimeLeft(session: awake.session)
                .foregroundStyle(.gray)
            if awake.isAwake {
                Button("Stop") { awake.stop() }
                    .buttonStyle(.pressable)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .frame(height: 22)
                    .background(Capsule().fill(.white))
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .font(.headline)
        .frame(height: 22)
        .animation(Motion.tab, value: awake.session)
    }

    private var title: String {
        if awake.isAwake { return awake.lidProblem ? "Awake, but not with the lid closed" : "Keeping your Mac awake" }
        return awake.ending.map { "\($0). Your Mac can sleep" } ?? "Your Mac can sleep"
    }
}

/// Awake for as long as one of the open apps stays open.
private struct AppMenu: View {
    @ObservedObject private var awake = StayAwake.shared
    @State private var isHovering = false

    private var chosen: String? {
        if case .whileOpen(_, let name) = awake.session { return name }
        return nil
    }

    private var apps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
    }

    var body: some View {
        Menu {
            ForEach(apps, id: \.processIdentifier) { app in
                Button(app.localizedName ?? "") { awake.start(whileOpen: app) }
            }
        } label: {
            AwakePillLabel(title: chosen.map { "While \($0) is open" } ?? "While an app is open", icon: "app.dashed", isOn: chosen != nil, isHovering: isHovering)
        }
        .menuStyle(.button)
        .buttonStyle(.pressable)
        .menuIndicator(.hidden)
        .onHover { isHovering = $0 }
        .help("Until you quit the app you choose")
    }
}

// MARK: - Home

struct HomeAwakeButtons: View {
    @ObservedObject private var awake = StayAwake.shared

    static var isShown: Bool { Defaults[.showHomeAwakeButtons] }

    var body: some View {
        HStack(spacing: 8) {
            AwakePill(
                title: awake.isAwake ? "Awake" : "Stay awake", icon: awake.isAwake ? "cup.and.saucer.fill" : "cup.and.saucer", isOn: awake.isAwake,
                session: awake.session,
                help: awake.isAwake ? "Let your Mac sleep again" : "Keep your Mac awake until you stop it"
            ) { awake.toggle() }
            AwakePill(title: "30 min", icon: "timer", help: "Keep your Mac awake for 30 minutes") { awake.start(minutes: 30) }
            AwakePill(title: "1 hour", icon: "timer", help: "Keep your Mac awake for 1 hour") { awake.start(minutes: 60) }
        }
    }
}

// MARK: - Parts

private struct AwakePill: View {
    let title: String
    var icon: String?
    var isOn = false
    var session = StayAwake.Session.off
    var help = ""
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            AwakePillLabel(title: title, icon: icon, isOn: isOn, isHovering: isHovering, session: session)
        }
        .buttonStyle(.pressable)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct AwakePillLabel: View {
    let title: String
    var icon: String?
    let isOn: Bool
    let isHovering: Bool
    var session = StayAwake.Session.off

    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).contentTransition(.symbolEffect(.replace)) }
            Text(title).truncationMode(.middle)
            AwakeTimeLeft(session: session, isShort: true)
        }
        .font(.caption.weight(.medium))
        .lineLimit(1)
        .foregroundStyle(isOn ? .white : .gray)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: 26)
        .background(
            Capsule().fill(isOn ? Color.effectiveAccent.opacity(isHovering ? 0.85 : 0.7) : .white.opacity(isHovering ? 0.16 : 0.08))
        )
        .contentShape(Capsule())
        .animation(Motion.hover, value: isHovering)
        .animation(Motion.tab, value: isOn)
    }
}

private struct AwakeTimeLeft: View {
    let session: StayAwake.Session
    var isShort = false

    var body: some View {
        switch session {
        case .off: EmptyView()
        case .untilStopped: if !isShort { Text("Until you stop it") }
        case .whileOpen(_, let name): if !isShort { Text("Until you quit \(name)").lineLimit(1) }
        case .whileClaudeWorks: if !isShort { Text("Until your agents are done") }
        case .until(let end):
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = Duration.seconds(max(0, end.timeIntervalSince(context.date).rounded()))
                Text(left.formatted(.time(pattern: left >= .seconds(3600) ? .hourMinuteSecond : .minuteSecond)))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                    .animation(Motion.quick, value: left)
            }
        }
    }
}

// MARK: - Settings

struct AwakeSettings: View {
    @ObservedObject private var awake = StayAwake.shared
    @Default(.awakeBatteryLimit) private var batteryLimit

    var body: some View {
        Form {
            Section {
                ConnectionRow(state: awake.isAwake ? .on : .off, title: awake.isAwake ? "Keeping your Mac awake" : "Your Mac can sleep",
                              detail: awake.isAwake ? "It ends by itself, with a click, or when the notch quits." : "Start it from the notch, for a while or until you stop it.") {
                    Button(awake.isAwake ? "Stop" : "Start") { awake.toggle() }
                }
            }
            Section {
                Defaults.Toggle(key: .awakeLetsScreenSleep) { Text("Let the screen turn off") }
                Defaults.Toggle(key: .awakeWithLidClosed) { Text("Stay awake with the lid closed") }
                Picker("On battery, stop at", selection: $batteryLimit) {
                    ForEach([5, 10, 20, 30, 50], id: \.self) { Text("\($0)%").tag($0) }
                    Text("Never").tag(0)
                }
            } header: {
                Text("While it's awake")
            } footer: {
                Text("With the lid closed a working Mac gets warm. Leave it on a table, not in a bag.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section(header: Text("In the notch")) {
                Defaults.Toggle(key: .showAwakeTab) { Text("Show the tab") }
                Defaults.Toggle(key: .showHomeAwakeButtons) { Text("Show buttons on Home") }
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Stay Awake")
    }
}
