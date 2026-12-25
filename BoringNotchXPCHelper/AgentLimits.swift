//
//  AgentLimits.swift
//  BoringNotchXPCHelper
//
//  How much of the plan's limits is used up. Claude Code and Codex are asked themselves, with the sign-in they have:
//  the notch never sees it. Neither question costs anything.
//

import Foundation

enum AgentLimits {
    private static let queue = DispatchQueue(label: "AgentLimits", attributes: .concurrent)

    /// Those that answer, in a few seconds.
    static func read(_ reply: @escaping ([HelperLimits]) -> Void) {
        let group = DispatchGroup(), lock = NSLock()
        var found: [HelperLimits] = []
        for ask in [claude, codex] {
            queue.async(group: group) {
                if let limits = ask() { lock.withLock { found.append(limits) } }
            }
        }
        group.notify(queue: queue) { reply(found.sorted { $0.agent.rawValue < $1.agent.rawValue }) }
    }

    // MARK: - Claude Code

    /// https://code.claude.com/docs/en/agent-sdk/typescript#sdkusagereport
    private struct ClaudeLine: Decodable {
        struct Report: Decodable {
            struct Limits: Decodable {
                struct Row: Decodable {
                    struct Scope: Decodable {
                        struct Name: Decodable { let display_name: String }
                        let model: Name?
                        let surface: Name?
                    }
                    let kind: String
                    let group: String?
                    let percent: Double
                    let resets_at: String?
                    let scope: Scope?
                }
                let limits: [Row]?
            }
            let rate_limits: Limits?
        }
        let usage_report: Report?
    }

    private static func claude() -> HelperLimits? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard let program = first(["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude"]
            + newest("\(home)/Library/Application Support/Claude/claude-code", "claude.app/Contents/MacOS/claude")) else { return nil }
        // Without the user's own settings, so none of their hooks run for it.
        let arguments = ["-p", "/usage", "--output-format", "stream-json", "--verbose", "--no-session-persistence", "--setting-sources", ""]
        guard let output = run(program, arguments) else { return nil }
        let rows = output.split(separator: "\n").lazy
            .compactMap { try? JSONDecoder().decode(ClaudeLine.self, from: Data($0.utf8)).usage_report?.rate_limits?.limits }
            .first
        guard let rows, !rows.isEmpty else { return nil }
        return HelperLimits(agent: .claude, date: Date(), windows: rows.map { row in
            HelperLimits.Window(minutes: row.kind == "session" ? 300 : row.group == "weekly" ? 10_080 : nil,
                                scope: row.scope?.model?.display_name ?? row.scope?.surface?.display_name,
                                percent: row.percent, reset: row.resets_at.flatMap(date))
        })
    }

    private static func date(_ text: String) -> Date? {
        let format = ISO8601DateFormatter()
        if let date = format.date(from: text) { return date }
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.date(from: text)
    }

    // MARK: - Codex

    /// https://developers.openai.com/codex/app-server
    private struct CodexReply: Decodable {
        struct Result: Decodable {
            struct Limits: Decodable {
                struct Window: Decodable {
                    let usedPercent: Double
                    let windowDurationMins: Int?
                    let resetsAt: Double?
                }
                let primary: Window?
                let secondary: Window?
            }
            let rateLimits: Limits?
        }
        let id: Int?
        let result: Result?
    }

    private static func codex() -> HelperLimits? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard CodexSettings.path != nil,
              let program = first(["\(home)/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex", "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                                   "/Applications/Codex.app/Contents/Resources/codex"]) else { return nil }
        let start = [
            #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"boring_notch","title":"Boring Notch","version":"1.0"}}}"#,
            #"{"method":"initialized"}"#, #"{"id":2,"method":"account/rateLimits/read"}"#,
        ].map { $0 + "\n" }.joined()
        var limits: CodexReply.Result.Limits?
        _ = run(program, ["app-server"], input: start) { line in
            guard let reply = try? JSONDecoder().decode(CodexReply.self, from: line), reply.id == 2 else { return false }
            limits = reply.result?.rateLimits
            return true
        }
        let windows = [limits?.primary, limits?.secondary].compactMap { $0 }.map { window in
            HelperLimits.Window(minutes: window.windowDurationMins, scope: nil, percent: window.usedPercent, reset: window.resetsAt.map(Date.init(timeIntervalSince1970:)))
        }
        return windows.isEmpty ? nil : HelperLimits(agent: .codex, date: Date(), windows: windows)
    }

    // MARK: - Programs

    private static func first(_ paths: [String]) -> String? { paths.first(where: FileManager.default.isExecutableFile) }

    /// The Claude app brings its own copy, in a folder for each version.
    private static func newest(_ folder: String, _ program: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { "\(folder)/\($0)/\(program)" }
    }

    /// - Parameter isDone: Gets each line. The program ends as soon as it returns true.
    private static func run(_ path: String, _ arguments: [String], input: String? = nil, until isDone: ((Data) -> Bool)? = nil) -> String? {
        let process = Process(), output = Pipe(), given = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        // Its own folder: the list of sessions leaves out whatever runs there.
        try? FileManager.default.createDirectory(at: LocalSocket.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        process.currentDirectoryURL = LocalSocket.folder
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "\((path as NSString).deletingLastPathComponent):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        process.environment = environment
        (process.standardOutput, process.standardError, process.standardInput) = (output, FileHandle.nullDevice, input == nil ? FileHandle.nullDevice : given)
        guard (try? process.run()) != nil else { return nil }
        let limit = DispatchWorkItem { process.terminate() }
        queue.asyncAfter(deadline: .now() + 25, execute: limit)
        defer { limit.cancel() }
        if let input { try? given.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }

        var all = Data(), rest = Data()
        while case let new = output.fileHandleForReading.availableData, !new.isEmpty {
            guard let isDone else {
                all.append(new)
                continue
            }
            rest.append(new)
            while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                let line = Data(rest[..<end])
                rest = Data(rest[rest.index(after: end)...])
                guard isDone(line) else { continue }
                process.terminate()
                return ""
            }
        }
        process.waitUntilExit()
        return String(decoding: all, as: UTF8.self)
    }
}
