//
//  ClaudeRequests.swift
//  BoringNotchXPCHelper
//
//  What Claude Code asks for, and the user's answers.
//
//  A hook in Claude's settings runs the moment Claude asks. It hands the question to the notch and waits, while
//  Claude's own prompt stays usable: whichever is answered first counts.
//

import Foundation

final class ClaudeRequests {
    static let shared = ClaudeRequests()

    private struct Pending {
        let client: LocalSocket.Client
        let input: [String: Any]
        /// Claude's own entries behind the texts in `request.suggestions`.
        let suggestions: [[String: Any]]
        let request: HelperClaudeRequest
        /// Claude's record of the conversation, and how long it was when it was last looked through.
        let transcript: URL?
        var size = 0
        /// Whether Claude was seen waiting for the user since this came in, and for how many looks in a row it hasn't been.
        var wasOpen = false
        var misses = 0
    }

    // All of this belongs to the socket's queue.
    private let socket = LocalSocket("claude", waitsAfterInput: true)
    private var pending: [Pending] = []
    /// Starts with the time, so that a restarted helper never seems to have nothing new.
    private var version = Int(Date().timeIntervalSince1970 * 1000)
    private var waiting: [Int: (HelperClaudeRequests) -> Void] = [:]
    private var lastWaiting = 0
    private var isLooking = false

    private init() {
        socket.onData = { [weak self] in self?.read($0) }
        socket.onClose = { [weak self] client in self?.drop(client) }
    }

    func changes(after seen: Int, reply: @escaping (HelperClaudeRequests) -> Void) {
        socket.queue.async { [self] in
            socket.open()
            guard seen == version else { return reply(current) }
            lastWaiting += 1
            let id = lastWaiting
            waiting[id] = reply
            socket.queue.asyncAfter(deadline: .now() + 20) { self.waiting.removeValue(forKey: id)?(self.current) }
        }
    }

    /// The only place an answer comes from: a click in the notch.
    func answer(_ id: String, _ answer: HelperClaudeAnswer, reply: @escaping (Bool) -> Void) {
        socket.queue.async { [self] in
            guard let entry = pending.first(where: { $0.request.id == id }),
                  let data = try? JSONSerialization.data(withJSONObject: Self.output(answer, for: entry)) else { return reply(false) }
            let isSent = answer.isLeftToAgent || entry.client.send(data)
            entry.client.close()
            if !answer.isLeftToAgent { CodexSessions.shared.settle(entry.request.sessionID) }
            reply(isSent)
        }
    }

    /// Claude's own prompts go on alone.
    func stop() {
        socket.queue.async { self.socket.close() }
    }

    private var current: HelperClaudeRequests { .init(version: version, requests: pending.map(\.request)) }

    private func changed() {
        version += 1
        let replies = waiting.values
        waiting = [:]
        replies.forEach { $0(current) }
    }

    private func drop(_ client: LocalSocket.Client) {
        guard let index = pending.firstIndex(where: { $0.client === client }) else { return }
        pending.remove(at: index)
        changed()
    }

    private func read(_ client: LocalSocket.Client) {
        // It comes in pieces. The last one ends the object.
        guard client.received.last(where: { !" \n\r\t".utf8.contains($0) }) == UInt8(ascii: "}"),
              let message = (try? JSONSerialization.jsonObject(with: client.received)) as? [String: Any] else { return }
        client.received = Data()
        let codex = message["codex"] as? [String: Any], input = codex ?? message
        if let codex {
            CodexSessions.shared.hear(codex, from: client.pid)
            // Everything else only says what's going on.
            guard codex["hook_event_name"] as? String == "PermissionRequest" else { return client.close() }
        }
        let suggestions = (input["permission_suggestions"] as? [[String: Any]] ?? []).compactMap { entry in
            Self.words(for: entry).map { (entry: entry, words: $0) }
        }
        guard let request = HelperClaudeRequest(input, suggestions: suggestions.map(\.words), agent: codex == nil ? .claude : .codex) else { return client.close() }
        pending.append(Pending(client: client, input: input, suggestions: suggestions.map(\.entry), request: request,
                               transcript: codex == nil ? Self.transcript(of: input) : nil))
        changed()
        look()
    }

    // MARK: - Settled in Claude

    /// Claude ends the hook when the user stops it, but not when they answer in Claude itself. So look for that as long
    /// as something is open here.
    private func look() {
        guard !isLooking else { return }
        isLooking = true
        socket.queue.asyncAfter(deadline: .now() + 0.25) { [self] in
            isLooking = false
            // Closing one takes it out of the list.
            for index in pending.indices.reversed() where isSettled(&pending[index]) { pending[index].client.close() }
            if !pending.isEmpty { look() }
        }
    }

    private func isSettled(_ entry: inout Pending) -> Bool {
        if ClaudeSessions.isWaiting(entry.request.sessionID) {
            (entry.wasOpen, entry.misses) = (true, 0)
        } else {
            entry.misses += 1
        }
        // Between two questions it stops waiting for a moment.
        if entry.wasOpen && entry.misses > 1 { return true }

        // With several open at once it waits until the last one is answered, but its record shows which ones went on.
        guard let transcript = entry.transcript,
              let size = (try? FileManager.default.attributesOfItem(atPath: transcript.path))?[.size] as? Int, size != entry.size else { return false }
        entry.size = size
        return ClaudeTranscript.hasGoneOn(entry.request.tool, entry.input["tool_input"] as? [String: Any] ?? [:],
                                          since: entry.request.date, in: transcript)
    }

    /// An agent that another one has put to work has a record of its own.
    private static func transcript(of input: [String: Any]) -> URL? {
        guard let path = input["transcript_path"] as? String else { return nil }
        let file = URL(fileURLWithPath: path)
        guard let agent = input["agent_id"] as? String else { return file }
        return file.deletingPathExtension().appendingPathComponent("subagents/agent-\(agent).jsonl")
    }

    // MARK: - Answers

    private static func output(_ answer: HelperClaudeAnswer, for entry: Pending) -> [String: Any] {
        let input = entry.input["tool_input"] as? [String: Any] ?? [:]
        var decision: [String: Any] = ["behavior": answer.isAllowed ? "allow" : "deny"]
        guard answer.isAllowed else {
            let refusal = entry.request.plan == nil ? "The user denied this." : "The user wants to keep planning."
            decision["message"] = answer.message.map { "\(refusal) They said: \($0)" } ?? refusal
            return wrapped(decision)
        }
        // Claude takes an answer to these two only together with what it asked.
        if entry.request.tool == "AskUserQuestion" {
            decision["updatedInput"] = input.merging(["answers": answer.answers ?? [:]]) { $1 }
        } else if entry.request.tool == "ExitPlanMode" {
            decision["updatedInput"] = input
        }
        if let index = answer.suggestion, entry.suggestions.indices.contains(index) {
            decision["updatedPermissions"] = [entry.suggestions[index]]
        }
        return wrapped(decision)
    }

    private static func wrapped(_ decision: [String: Any]) -> [String: Any] {
        ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]
    }

    // MARK: - "Always allow"

    /// Says exactly what one of Claude's suggestions would do, or nil for a kind the notch doesn't offer.
    private static func words(for entry: [String: Any]) -> String? {
        let scope = switch entry["destination"] as? String {
        case "session": "for this session"
        case "localSettings", "projectSettings": "in this project"
        case "userSettings": "everywhere"
        default: ""
        }
        guard !scope.isEmpty else { return nil }
        switch entry["type"] as? String {
        case "addRules" where entry["behavior"] as? String == "allow":
            let rules = (entry["rules"] as? [[String: Any]] ?? []).compactMap(words(forRule:))
            guard !rules.isEmpty else { return nil }
            return "Always allow \(rules.joined(separator: ", ")) \(scope)"
        case "addDirectories":
            let folders = (entry["directories"] as? [String] ?? []).map { ($0 as NSString).abbreviatingWithTildeInPath }
            guard !folders.isEmpty else { return nil }
            return "Allow the folder \(folders.joined(separator: ", ").showingHidden) \(scope)"
        case "setMode" where entry["mode"] as? String == "acceptEdits":
            return "Allow all edits \(scope)"
        default:
            return nil
        }
    }

    private static func words(forRule rule: [String: Any]) -> String? {
        guard let tool = rule["toolName"] as? String else { return nil }
        guard let content = (rule["ruleContent"] as? String)?.showingHidden, !content.isEmpty else {
            return tool == "Bash" ? "every command" : tool.hasPrefix("mcp__") ? "“\(tool.readableTool)”" : "every use of \(tool.readableTool)"
        }
        switch tool {
        case "Bash":
            for end in [":*", " *"] where content.hasSuffix(end) {
                return "commands that start with “\(content.dropLast(end.count))”"
            }
            return "“\(content)”"
        case "WebFetch" where content.hasPrefix("domain:"): return "pages from \(content.dropFirst(7))"
        case "Read": return "reading \(content)"
        case "Edit", "Write": return "changes to \(content)"
        default: return "\(tool.readableTool) with “\(content)”"
        }
    }
}

// MARK: - Reading a request

private extension HelperClaudeRequest {
    /// What's longer has to be looked at in the session itself.
    static let mostLines = 1000
    static let mostCharacters = 20_000

    init?(_ input: [String: Any], suggestions: [String], agent: HelperAgent) {
        guard let tool = input["tool_name"] as? String, let session = input["session_id"] as? String else { return nil }
        let details = input["tool_input"] as? [String: Any] ?? [:]
        let patch = tool == "apply_patch" ? CodexPatch(details["command"] as? String ?? "") : nil
        let file = details["file_path"] as? String ?? details["notebook_path"] as? String ?? (patch?.files.count == 1 ? patch?.files[0].path : nil)
        let isQuestion = tool == "AskUserQuestion", isPlan = tool == "ExitPlanMode"
        let change = Self.lines(tool, details), shown = Self.beginning(of: change)
        let lines = shown.count < change.count ? shown + [Line(text: "… and more", isAdded: nil)] : change
        let detail = isQuestion || isPlan || !lines.isEmpty ? "" : Self.detail(tool, details, file: file).showingHidden
        let plan = isPlan ? Self.plan(details).showingHidden : nil

        self.init(
            id: UUID().uuidString,
            sessionID: session,
            folder: input["cwd"] as? String ?? "",
            isLocalModel: ClaudeSettings.isLocalModel(input["transcript_path"] as? String ?? ""),
            date: Date(),
            tool: tool,
            detail: String(detail.prefix(Self.mostCharacters)),
            isComplete: max(detail.count, plan?.count ?? 0) <= Self.mostCharacters && shown.count == change.count,
            note: Self.note(tool, details, file: file)?.showingHidden,
            file: file?.showingHidden,
            lines: lines,
            questions: isQuestion ? Self.questions(details) : [],
            plan: plan.map { String($0.prefix(Self.mostCharacters)) },
            suggestions: suggestions,
            agent: agent
        )
        if isQuestion && questions.isEmpty { return nil }
    }

    static func detail(_ tool: String, _ input: [String: Any], file: String?) -> String {
        switch tool {
        case "Bash", "Monitor": if let command = input["command"] as? String { return command }
        case "WebFetch": if let url = input["url"] as? String { return url }
        case "WebSearch": if let query = input["query"] as? String { return query }
        case "Read", "Edit", "MultiEdit", "Write", "NotebookEdit": if let file { return file }
        case "Skill": if let skill = input["skill"] as? String { return "/\(skill) \(input["args"] as? String ?? "")" }
        default: break
        }
        // "title: Arm drifts after homing", one after the other. Longer texts are set in, so they can't pass for another entry.
        return input.keys.sorted().map { key in
            let value = input[key] as? String ?? json(input[key])
            let lines = value.components(separatedBy: .newlines)
            return lines.count == 1 ? "\(key): \(value)" : "\(key):\n" + lines.map { "  \($0)" }.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    private static func json(_ value: Any?) -> String {
        guard let value, let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes])
        else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func note(_ tool: String, _ input: [String: Any], file: String?) -> String? {
        switch tool {
        case "Bash", "Monitor":
            var parts = [(input["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""]
            if input["dangerouslyDisableSandbox"] as? Bool == true { parts.append("Outside the sandbox") }
            if input["run_in_background"] as? Bool == true { parts.append("In the background") }
            parts.removeAll(where: \.isEmpty)
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        case "Write":
            return FileManager.default.fileExists(atPath: file ?? "") ? "Replaces the whole file" : "New file"
        case "Edit" where input["replace_all"] as? Bool == true:
            return "Everywhere in the file"
        case "apply_patch":
            return CodexPatch(input["command"] as? String ?? "").note
        case "WebFetch":
            return input["prompt"] as? String
        case _ where tool.hasPrefix("mcp__"):
            let parts = tool.components(separatedBy: "__")
            // Some connectors go by a number that means nothing to anyone.
            guard parts.count > 2, UUID(uuidString: parts[1]) == nil else { return nil }
            return "Connector: \(parts[1].replacingOccurrences(of: "_", with: " "))"
        default:
            return nil
        }
    }

    static func questions(_ input: [String: Any]) -> [Question] {
        (input["questions"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let question = entry["question"] as? String else { return nil }
            let options = (entry["options"] as? [[String: Any]] ?? []).compactMap { option in
                (option["label"] as? String).map { Option(label: $0, description: option["description"] as? String ?? "") }
            }
            return Question(question: question, header: entry["header"] as? String ?? "", options: options,
                            allowsSeveral: entry["multiSelect"] as? Bool ?? false)
        }
    }

    static func plan(_ input: [String: Any]) -> String {
        if let plan = input["plan"] as? String, !plan.isEmpty { return plan }
        guard let path = input["planFilePath"] as? String else { return "" }
        return (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }

    static func lines(_ tool: String, _ input: [String: Any]) -> [Line] {
        switch tool {
        case "Edit": return change(input)
        case "MultiEdit": return (input["edits"] as? [[String: Any]] ?? []).flatMap(change)
        case "Write", "NotebookEdit":
            let text = input["content"] as? String ?? input["new_source"] as? String ?? ""
            return text.textLines.map { Line(text: $0, isAdded: true) }
        case "apply_patch":
            return CodexPatch(input["command"] as? String ?? "").lines.map { Line(text: $0.text.showingHidden, isAdded: $0.isAdded) }
        default: return []
        }
    }

    /// As much of a change as fits.
    static func beginning(of all: [Line]) -> [Line] {
        var room = mostCharacters * 3
        return Array(all.prefix(mostLines).prefix { line in
            room -= line.text.utf16.count
            return room >= 0
        })
    }

    /// Both texts in reading order, what goes before what comes.
    static func change(_ input: [String: Any]) -> [Line] {
        let old = (input["old_string"] as? String ?? "").textLines, new = (input["new_string"] as? String ?? "").textLines
        var removed = Set(old.indices), added = Set(new.indices)
        // Comparing takes long when nearly everything is different.
        if old.count + new.count <= mostLines * 2 {
            (removed, added) = ([], [])
            for step in new.difference(from: old) {
                switch step {
                case .remove(let offset, _, _): removed.insert(offset)
                case .insert(let offset, _, _): added.insert(offset)
                }
            }
        }
        var lines: [Line] = [], i = 0, j = 0
        while i < old.count || j < new.count {
            if i < old.count, removed.contains(i) {
                lines.append(Line(text: old[i], isAdded: false))
                i += 1
            } else if j < new.count, added.contains(j) {
                lines.append(Line(text: new[j], isAdded: true))
                j += 1
            } else {
                if i < old.count { lines.append(Line(text: old[i], isAdded: nil)) }
                (i, j) = (i + 1, j + 1)
            }
        }
        return lines
    }
}

private extension String {
    var textLines: [String] {
        guard !isEmpty else { return [] }
        var lines = replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines.map(\.showingHidden)
    }

    /// Some characters can't be seen, or change the order of the text around them, which could hide what a command
    /// really does. This puts a visible mark in their place.
    var showingHidden: String {
        var result = String.UnicodeScalarView()
        for scalar in unicodeScalars {
            // Emoji use these to pick their look.
            let isLook = (0xFE00...0xFE0F).contains(scalar.value)
            let isHidden = switch scalar.properties.generalCategory {
            case .control: scalar != "\n" && scalar != "\t"
            case .lineSeparator, .paragraphSeparator, .format, .privateUse, .unassigned: true
            default: scalar.properties.isDefaultIgnorableCodePoint
            }
            result.append(isHidden && !isLook ? "\u{FFFD}" : scalar)
        }
        return String(result)
    }

    /// "mcp__github__create_issue" as "create issue".
    var readableTool: String {
        guard hasPrefix("mcp__") else { return self }
        return (components(separatedBy: "__").last ?? self).replacingOccurrences(of: "_", with: " ")
    }
}
