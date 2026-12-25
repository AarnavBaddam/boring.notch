//
//  CodexSessions.swift
//  BoringNotchXPCHelper
//
//  The Codex sessions on this Mac, from what its hooks tell: in the terminal and in the ChatGPT app.
//

import AppKit

final class CodexSessions {
    static let shared = CodexSessions()

    private struct Session {
        let id: String
        var name: String?
        var folder: String
        var state = HelperClaudeSession.State.idle
        var since = Date()
        var activity = ""
        /// Codex itself. Once it's gone, so is the session.
        let pid: pid_t
        let isInApp: Bool
    }

    private let lock = NSLock()
    private var sessions: [String: Session] = [:]
    /// Those in the app stay open for good. After a while without news they aren't of interest.
    private static let longestQuiet = 6 * 3600.0

    // MARK: - News

    /// - Parameter pid: Of the program that brought it, which Codex started.
    func hear(_ news: [String: Any], from pid: pid_t) {
        guard let id = news["session_id"] as? String, let event = news["hook_event_name"] as? String else { return }
        lock.withLock {
            guard var session = sessions[id] ?? Self.found(id, from: pid) else { return }
            if let folder = news["cwd"] as? String { session.folder = folder }
            let old = session.state
            switch event {
            case "UserPromptSubmit":
                let prompt = (news["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if session.name == nil, let line = prompt.split(separator: "\n").first { session.name = String(line.prefix(80)) }
                (session.state, session.activity) = (.working, "Thinking…")
            case "PreToolUse":
                // It runs beside the question that follows it, and may come in second.
                if session.state == .waiting, -session.since.timeIntervalSinceNow < 1 { break }
                (session.state, session.activity) = (.working, Self.words(for: news))
            case "PermissionRequest":
                (session.state, session.activity) = (.waiting, "Needs your permission: \(Self.words(for: news))")
            case "PostToolUse":
                // Allowed in Codex itself, so nobody told the notch.
                if session.state == .waiting { (session.state, session.activity) = (.working, "Thinking…") }
            case "Stop":
                let said = (news["last_assistant_message"] as? String ?? "").split(separator: "\n").first { !$0.allSatisfy(\.isWhitespace) }
                (session.state, session.activity) = (.idle, said.map { String($0.prefix(200)) } ?? "")
            default: break
            }
            if session.state != old || event == "UserPromptSubmit" { session.since = Date() }
            sessions[id] = session
        }
    }

    /// Its question was answered, or taken back.
    func settle(_ id: String) {
        lock.withLock {
            guard sessions[id]?.state == .waiting else { return }
            sessions[id]?.state = .working
            sessions[id]?.activity = "Thinking…"
            sessions[id]?.since = Date()
        }
    }

    private static func found(_ id: String, from pid: pid_t) -> Session? {
        let above = ClaudeSessions.ancestors(of: pid)
        for (index, parent) in above.enumerated() {
            guard let path = path(of: parent) else { continue }
            let name = (path as NSString).lastPathComponent.lowercased()
            guard name.hasPrefix("codex") || name == "chatgpt" else { continue }
            let isInApp = above[index...].contains { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier == "com.openai.codex" }
            return Session(id: id, folder: "", pid: parent, isInApp: isInApp)
        }
        // Started in some other way. The program that brought the news is gone in a moment, the shell above it may stay.
        return above.dropFirst().first.map { Session(id: id, folder: "", pid: $0, isInApp: false) }
    }

    /// "npm test", "Changing 2 files", "Using create issue".
    private static func words(for news: [String: Any]) -> String {
        let tool = news["tool_name"] as? String ?? "", input = news["tool_input"] as? [String: Any] ?? [:]
        if tool == "apply_patch" {
            let count = CodexPatch(input["command"] as? String ?? "").files.count
            return count == 1 ? "Changing a file" : "Changing \(count) files"
        }
        if let command = input["command"] as? String { return "Running \(command.split(separator: "\n").first.map { String($0.prefix(120)) } ?? "a command")" }
        return "Using \((tool.components(separatedBy: "__").last ?? tool).replacingOccurrences(of: "_", with: " "))"
    }

    // MARK: - For the list

    func list() -> [HelperClaudeSession] {
        lock.withLock {
            sessions = sessions.filter { kill($0.value.pid, 0) == 0 && (!$0.value.isInApp || -$0.value.since.timeIntervalSinceNow < Self.longestQuiet) }
            return sessions.values.map { session in
                HelperClaudeSession(
                    id: session.id, origin: session.id, name: session.name ?? (session.folder as NSString).lastPathComponent, folder: session.folder,
                    place: session.isInApp ? .app : .terminal, isLocalModel: false, state: session.state, since: session.since,
                    activity: session.activity, helpers: [], agent: .codex)
            }
        }
    }

    /// Nil when it isn't one of Codex's.
    func place(of id: String) -> (pid: pid_t, isInApp: Bool)? {
        lock.withLock { sessions[id].map { ($0.pid, $0.isInApp) } }
    }

    static func open(inApp id: String) -> String? {
        guard let url = URL(string: "codex://threads/\(id)"), NSWorkspace.shared.open(url) else { return "The ChatGPT app didn't open." }
        return nil
    }
}

// MARK: - Patches

/// How Codex writes a change to files: "*** Update File: a.txt", then lines that start with "+", "-" or a space.
struct CodexPatch {
    struct File {
        enum Kind { case added, changed, deleted }
        let path: String
        let kind: Kind
        var lines: [(text: String, isAdded: Bool?)] = []

        var title: String {
            let name = (path as NSString).lastPathComponent
            return switch kind {
            case .added: "\(name) (new)"
            case .deleted: "\(name) (deleted)"
            case .changed: name
            }
        }
    }

    private(set) var files: [File] = []

    /// All of it in reading order, with the names in between when there are several.
    var lines: [(text: String, isAdded: Bool?)] {
        files.flatMap { file in (files.count > 1 ? [(file.title, nil)] : []) + file.lines }
    }

    /// Nil when the lines say it all.
    var note: String? {
        guard let only = files.first, files.count == 1 else { return files.isEmpty ? nil : files.map(\.title).joined(separator: ", ") }
        return switch only.kind {
        case .added: "New file"
        case .deleted: "Deletes the file"
        case .changed: nil
        }
    }

    init(_ text: String) {
        for line in text.components(separatedBy: "\n") {
            if let path = Self.rest(of: line, after: "*** Update File: ") {
                files.append(File(path: path, kind: .changed))
            } else if let path = Self.rest(of: line, after: "*** Add File: ") {
                files.append(File(path: path, kind: .added))
            } else if let path = Self.rest(of: line, after: "*** Delete File: ") {
                files.append(File(path: path, kind: .deleted))
            } else if !files.isEmpty, !line.hasPrefix("***"), !line.hasPrefix("@@"), let sign = line.first {
                files[files.count - 1].lines.append((String(line.dropFirst()), sign == "+" ? true : sign == "-" ? false : nil))
            }
        }
    }

    private static func rest(of line: String, after start: String) -> String? {
        line.hasPrefix(start) ? line.dropFirst(start.count).trimmingCharacters(in: .whitespaces) : nil
    }
}

// MARK: - Processes

private extension CodexSessions {
    static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }
}
