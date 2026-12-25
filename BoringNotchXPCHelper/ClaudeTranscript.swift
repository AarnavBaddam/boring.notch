//
//  ClaudeTranscript.swift
//  BoringNotchXPCHelper
//
//  What a session is doing, from the end of the record Claude Code keeps of it: one JSON object per line.
//

import Foundation

final class ClaudeTranscript {
    struct Activity {
        /// The call that hasn't finished yet, in words.
        var running: String?
        /// How Claude's last message starts.
        var said: String?
        /// How the user's last message starts.
        var asked: String?
    }

    static let shared = ClaudeTranscript()

    private struct Known {
        let size: UInt64
        let date: Date
        let activity: Activity
    }

    private let lock = NSLock()
    private var known: [String: Known] = [:]

    func activity(in file: URL) -> Activity {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = (attributes[.size] as? NSNumber)?.uint64Value, let date = attributes[.modificationDate] as? Date else { return Activity() }
        if let entry = lock.withLock({ known[file.path] }), entry.size == size, entry.date == date { return entry.activity }
        // One picture can take up a megabyte or more, so look further back when there's nothing else.
        let activity = Self.read(file, last: 256 << 10) ?? Self.read(file, last: 4 << 20) ?? Activity()
        lock.withLock { known[file.path] = Known(size: size, date: date, activity: activity) }
        return activity
    }

    private static func read(_ file: URL, last count: UInt64) -> Activity? {
        guard let lines = lines(of: file, last: count) else { return nil }

        let isHelper = file.lastPathComponent.hasPrefix("agent-")
        var activity = Activity(), finished = Set<String>(), isOver = false, hasMessages = false
        let begin = { (id: Any?, name: Any?, input: Any?) in
            guard !isOver, activity.running == nil, let id = id as? String, !finished.contains(id), let name = name as? String else { return }
            activity.running = describe(name, input as? [String: Any] ?? [:])
        }
        for line in lines.reversed() {
            guard let row = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let type = row["type"] as? String else { continue }
            if type == "last-prompt", activity.asked == nil { activity.asked = (row["lastPrompt"] as? String)?.firstLine }
            if type == "call-started" { begin(row["toolUseId"], row["name"], row["input"]) }
            guard type == "user" || type == "assistant", isHelper || row["isSidechain"] as? Bool != true else { continue }
            hasMessages = true
            let content = (row["message"] as? [String: Any])?["content"]
            for block in (content as? [[String: Any]] ?? [["type": "text", "text": content as? String ?? ""]]).reversed() {
                switch block["type"] as? String {
                case "tool_result": if let id = block["tool_use_id"] as? String { finished.insert(id) }
                case "tool_use": begin(block["id"], block["name"], block["input"])
                case "text":
                    // Whatever was called before this is over.
                    isOver = true
                    if type == "assistant", activity.said == nil { activity.said = (block["text"] as? String)?.firstLine }
                default: break
                }
            }
            if isOver, activity.said != nil, activity.asked != nil { break }
        }
        return hasMessages ? activity : nil
    }

    /// The end of a record, line by line.
    private static func lines(of file: URL, last count: UInt64) -> [Data]? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let start = size > count ? size - count : 0
        guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.readToEnd() else { return nil }
        // The first line is most likely cut off.
        return Array(data.split(separator: UInt8(ascii: "\n")).dropFirst(start > 0 ? 1 : 0))
    }

    /// Whether a call the user was asked about has gone on since: it has started or has its result. A refusal is one, too.
    static func hasGoneOn(_ tool: String, _ input: [String: Any], since date: Date, in file: URL) -> Bool {
        let date = date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        var calls = Set<String>(), begun: [String: String] = [:]
        for line in lines(of: file, last: 1 << 20) ?? [] {
            guard let row = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let time = row["timestamp"] as? String else { continue }
            let note = { (id: Any?) in
                if let id = id as? String, begun[id] == nil { begun[id] = time }
            }
            if row["type"] as? String == "call-started" { note(row["toolUseId"]) }
            for block in (row["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? [] {
                switch block["type"] as? String {
                case "tool_result": note(block["tool_use_id"])
                case "tool_use" where block["name"] as? String == tool && (block["input"] as? NSDictionary)?.isEqual(to: input) == true:
                    if let id = block["id"] as? String { calls.insert(id) }
                default: break
                }
            }
        }
        // The same call may have been made before.
        return calls.contains { begun[$0] ?? "" >= date }
    }

    /// A call in words: "Editing main.swift".
    static func describe(_ tool: String, _ input: [String: Any]) -> String {
        let text = { (key: String) in (input[key] as? String)?.firstLine }
        let file = (text("file_path") ?? text("notebook_path") ?? text("path")).map { ($0 as NSString).lastPathComponent }
        let known: String? = switch tool {
        case "Bash": text("description") ?? text("command").map { "Running \($0)" }
        case "Monitor": text("description").map { "Watching: \($0)" }
        case "BashOutput", "TaskOutput": "Waiting for a command"
        case "Read": file.map { "Reading \($0)" }
        case "Edit", "MultiEdit", "Write", "NotebookEdit": file.map { "Editing \($0)" }
        case "Grep": text("pattern").map { "Searching for “\($0)”" }
        case "Glob": "Looking for files"
        case "WebSearch": text("query").map { "Searching the web for “\($0)”" }
        case "WebFetch": text("url").map { "Reading \(URL(string: $0)?.host() ?? $0)" }
        case "Task", "Agent": text("description").map { "Starting a helper: \($0)" }
        case "Skill": text("skill").map { "Using the skill \($0)" }
        case "AskUserQuestion": (input["questions"] as? [[String: Any]])?.first.flatMap { ($0["question"] as? String)?.firstLine }
        case "ExitPlanMode": "Has a plan for you"
        case "TodoWrite", "TaskCreate", "TaskUpdate": "Planning its work"
        default: nil
        }
        if let known { return known }
        let name = tool.hasPrefix("mcp__") ? tool.components(separatedBy: "__").last ?? tool : tool
        return "Using \(name.replacingOccurrences(of: "_", with: " "))"
    }
}

private extension String {
    /// The first line with anything in it, without Markdown's signs. Nil when there's none.
    var firstLine: String? {
        let marks = CharacterSet(charactersIn: "*`#_>")
        for line in prefix(4000).split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: marks) }.filter { !$0.isEmpty }
            if !words.isEmpty { return String(words.joined(separator: " ").prefix(200)) }
        }
        return nil
    }
}
