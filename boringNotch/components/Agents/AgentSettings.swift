//
//  AgentSettings.swift
//  boringNotch
//
//  Settings > Agents.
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
                Defaults.Toggle(key: .claudeAlerts) { Text("Show in the notch when an agent needs me") }
                Defaults.Toggle(key: .showWorkingAgents) { Text("Show working agents beside the camera") }
                Defaults.Toggle(key: .showAgentsTab) { Text("Show the Agents tab") }
            } footer: {
                Text("When Claude or Codex asks for permission or has a question, a line comes down from the notch. Point at it to see everything and answer. Claude's own prompt stays usable; whichever you answer first counts. Codex asks in its own window once you close the question here.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            LimitsSection()
            Section {
                if agents.folders.isEmpty {
                    ConnectionRow(state: .off, title: "Claude Code", detail: "It isn't set up on this Mac.") { EmptyView() }
                }
                ForEach(agents.folders) { folder in
                    ConnectionRow(state: busy == folder.path ? .busy : folder.isConnected ? .on : .off,
                                  title: folder.kind.title, detail: detail(folder)) {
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
                Text("Connecting adds hooks to the agent's own settings file. They hand each question to the notch and change nothing else. Nothing is ever allowed without your click. The first time, a copy of the file is kept next to it with the ending “before-notch”. Without the connection the notch still tells you when Claude needs you, but you answer in the session itself. Codex only shows up here once it's connected.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .disabled(!claudeAlerts)
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Agents")
        .task { await agents.refreshFolders() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await agents.refreshFolders() }
        }
    }

    private func detail(_ folder: HelperClaudeFolder) -> String {
        guard folder.isConnected else { return "Not connected (\(folder.path.shortPath))." }
        return folder.kind == .codex
            ? "Connected. Codex runs new hooks only once you trust them: type /hooks in the terminal, or open Settings > Hooks in the ChatGPT app."
            : "Connected. Questions from \(folder.path.shortPath) can be answered in the notch."
    }
}
