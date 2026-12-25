//
//  AgentSettings.swift
//  boringNotch
//
//  Settings > Claude Code.
//

import Defaults
import SwiftUI

struct AgentSettings: View {
    @ObservedObject private var agents = AgentMonitor.shared
    @Default(.claudeAlerts) private var claudeAlerts
    @State private var busy: String?

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .claudeAlerts) { Text("Show in the notch when Claude needs me") }
                Defaults.Toggle(key: .showAgentsTab) { Text("Show the Claude Code tab") }
            } footer: {
                Text("When Claude asks for permission or has a question, a line comes down from the notch. Point at it to see everything and answer. Claude's own prompt stays usable; whichever you answer first counts.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Section {
                if agents.folders.isEmpty {
                    ConnectionRow(state: .off, title: "Claude Code", detail: "It isn't set up on this Mac.") { EmptyView() }
                }
                ForEach(agents.folders) { folder in
                    ConnectionRow(state: busy == folder.path ? .busy : folder.isConnected ? .on : .off,
                                  title: folder.isLocalModel ? "Local model" : "Claude Code", detail: detail(folder)) {
                        Button(folder.isConnected ? "Disconnect" : "Connect") {
                            Task {
                                busy = folder.path
                                await agents.connect(folder, isOn: !folder.isConnected)
                                busy = nil
                            }
                        }
                        .disabled(busy != nil)
                    }
                }
                if let problem = agents.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                }
            } header: {
                Text("Answering from the notch")
            } footer: {
                Text("Connecting adds one hook to Claude's own settings file. It hands each question to the notch and changes nothing else. Nothing is ever allowed without your click. The first time, a copy of the file is kept next to it as “settings.json.before-notch”. Without the connection the notch still tells you when Claude needs you, but you answer in the session itself.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .disabled(!claudeAlerts)
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Claude Code")
        .task { await agents.refreshFolders() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await agents.refreshFolders() }
        }
    }

    private func detail(_ folder: HelperClaudeFolder) -> String {
        folder.isConnected ? "Connected. Questions from \(folder.path.shortPath) can be answered in the notch." : "Not connected (\(folder.path.shortPath))."
    }
}
