//
//  AgentSessions.swift
//  BoringNotchXPCHelper
//
//  Claude Code's and Codex's sessions and settings in one place.
//

import Foundation

enum AgentSessions {
    static func list(withActivity: Bool) -> [HelperClaudeSession] {
        let order: [HelperClaudeSession.State: Int] = [.waiting: 0, .working: 1]
        return (ClaudeSessions.list(withActivity: withActivity) + CodexSessions.shared.list())
            // From this folder the notch asks Claude Code for its limits.
            .filter { $0.folder != LocalSocket.folder.path }
            .sorted { (order[$0.state] ?? 2, $1.since) < (order[$1.state] ?? 2, $0.since) }
    }

    /// Returns what went wrong, or nil.
    static func open(_ id: String) -> String? {
        guard let session = CodexSessions.shared.place(of: id) else { return ClaudeSessions.open(id) }
        return session.isInApp ? CodexSessions.open(inApp: id)
            : ClaudeSessions.showWindow(of: session.pid, otherwise: "The window of this session can't be found.")
    }

    static var folders: [HelperClaudeFolder] { ClaudeSettings.folders + [CodexSettings.folder].compactMap { $0 } }

    static func connect(_ folder: String, isOn: Bool) -> String? {
        folder == CodexSettings.path ? CodexSettings.connect(isOn: isOn) : ClaudeSettings.connect(folder, isOn: isOn)
    }
}
