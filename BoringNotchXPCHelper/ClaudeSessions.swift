//
//  ClaudeSessions.swift
//  BoringNotchXPCHelper
//
//  The Claude Code sessions that are open on this Mac: in Terminal, in the Claude app, in the background and in scripts.
//

import AppKit

enum ClaudeSessions {
    private typealias State = HelperClaudeSession.State

    private struct Record {
        let id: String
        var name: String
        let folder: String
        let place: HelperClaudeSession.Place
        /// Where this session's records are.
        let settings: String
        let isLocalModel: Bool
        var state: State
        let since: Date
        /// Why it waits.
        var note: String?
        let pid: pid_t
        let job: String?
        let appSession: String?
    }

    static func list(withActivity: Bool) -> [HelperClaudeSession] {
        let order: [State: Int] = [.waiting: 0, .working: 1]
        return records()
            .sorted { (order[$0.state] ?? 2, $1.since) < (order[$1.state] ?? 2, $0.since) }
            .map { record in
                // What one waits for is always worth knowing.
                let transcript = withActivity || record.state == .waiting ? transcript(of: record) : nil
                return HelperClaudeSession(
                    id: record.id, origin: record.appSession ?? record.job ?? record.id, name: record.name, folder: record.folder,
                    place: record.place, isLocalModel: record.isLocalModel, state: record.state, since: record.since,
                    activity: activity(of: record, in: transcript), helpers: transcript.map(helpers) ?? []
                )
            }
    }

    // MARK: - Finding them

    /// Claude Code keeps one of these for each session that runs.
    private struct Running: Decodable {
        let pid: pid_t
        let sessionId: String
        let cwd: String
        let startedAt: Double
        let statusUpdatedAt: Double?
        let kind: String?
        let entrypoint: String?
        let hostSessionId: String?
        let jobId: String?
        /// The background session this one went on as.
        let parkedJobId: String?
        let name: String?
        /// "derived" when it's only the folder's name with two more characters.
        let nameSource: String?
        let status: String?
        let waitingFor: String?
        /// Started ahead of time, for later.
        let spare: Bool?
    }

    private struct AppSession: Decodable {
        let title: String?
        let isArchived: Bool?
    }

    private static func records() -> [Record] {
        let inApp = appSessions()
        var records: [Record] = []
        for (path, isLocalModel) in ClaudeSettings.paths {
            let all = running(in: path), jobs = Set(all.compactMap(\.jobId)), parked = Set(all.compactMap(\.parkedJobId))
            for running in all {
                // It goes on in the background, where it has a record of its own.
                if let job = running.parkedJobId, jobs.contains(job) { continue }
                let app = running.hostSessionId.flatMap { inApp[$0] }
                if app?.isArchived == true { continue }
                let place: HelperClaudeSession.Place = running.kind == "bg" ? .background
                    : running.entrypoint?.hasPrefix("sdk") == true ? .script
                    // Without a session in the app, one of those started it.
                    : running.entrypoint == "claude-desktop" ? (running.hostSessionId == nil ? .script : .app) : .terminal
                var record = Record(
                    id: running.sessionId,
                    name: name(app?.title ?? running.name, running.cwd),
                    folder: running.cwd, place: place, settings: path, isLocalModel: isLocalModel,
                    state: .idle, since: date(running.statusUpdatedAt ?? running.startedAt),
                    pid: running.pid, job: running.jobId, appSession: running.hostSessionId
                )
                (record.state, record.note) = state(of: running)
                // It ended its turn with a question.
                if record.state == .idle, let question = running.jobId.flatMap({ question(of: $0, in: path) }) {
                    (record.state, record.note) = (.waiting, question)
                }
                // Those in the background keep running after their window was closed. Once they're done they aren't open any more.
                if place == .background, record.state == .idle, -record.since.timeIntervalSinceNow > 600 {
                    guard let job = running.jobId, parked.contains(job) || isAttached(job) else { continue }
                }
                if app?.title == nil, running.nameSource == "derived" {
                    record.name = transcript(of: record).flatMap { ClaudeTranscript.shared.activity(in: $0).asked } ?? "New session"
                }
                records.append(record)
            }
        }
        return records
    }

    private static func state(of running: Running) -> (State, String?) {
        switch (running.status, running.waitingFor) {
        case ("busy", _): (.working, nil)
        // Claude is done for now, but a command it started isn't.
        case ("shell", _): (.working, "Waiting for a command")
        // One the user opened, such as a menu.
        case ("waiting", "dialog open"): (.idle, "A menu is open")
        case ("waiting", "permission prompt"): (.waiting, "Needs your permission")
        case ("waiting", "sandbox request"): (.waiting, "Wants to reach the network")
        case ("waiting", _): (.waiting, "Needs an answer from you")
        default: (.idle, nil)
        }
    }

    private static func running(in path: String) -> [Running] {
        files(in: "\(path)/sessions").filter { $0.pathExtension == "json" }.compactMap { file in
            guard let data = try? Data(contentsOf: file), let running = try? JSONDecoder().decode(Running.self, from: data),
                  running.spare != true, let process = process(running.pid),
                  // Otherwise the number belongs to another program by now.
                  process.start < date(running.startedAt).addingTimeInterval(10) else { return nil }
            return running
        }
    }

    /// Whether a session has something open for the user. False when it isn't running any more.
    static func isWaiting(_ id: String) -> Bool {
        ClaudeSettings.paths.contains { running(in: $0.path).contains { $0.sessionId == id && $0.status == "waiting" } }
    }

    /// What a session in the background asked at the end of its turn.
    private static func question(of job: String, in path: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: "\(path)/jobs/\(job)/state.json")),
              let entry = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], entry["state"] as? String == "blocked" else { return nil }
        let needs = entry["needs"] as? String ?? ""
        return needs.isEmpty ? "Needs an answer from you" : needs
    }

    private static let lock = NSLock()
    private static var knownAppSessions: [URL: (date: Date, session: AppSession)] = [:]

    /// By the name the Claude app gives them. The files are large, so only those that changed are read again.
    private static func appSessions() -> [String: AppSession] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        let all = files(in: root.path).flatMap { files(in: $0.path) }.flatMap { files(in: $0.path) }
        var sessions: [String: AppSession] = [:]
        lock.withLock {
            for file in all where file.pathExtension == "json" && file.lastPathComponent.hasPrefix("local_") {
                guard let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
                if knownAppSessions[file]?.date != changed {
                    guard let data = try? Data(contentsOf: file), let session = try? JSONDecoder().decode(AppSession.self, from: data) else { continue }
                    knownAppSessions[file] = (changed, session)
                }
                sessions[file.deletingPathExtension().lastPathComponent] = knownAppSessions[file]?.session
            }
            knownAppSessions = knownAppSessions.filter { all.contains($0.key) }
        }
        return sessions
    }

    private static func files(in folder: String) -> [URL] {
        let url = URL(fileURLWithPath: folder)
        return (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }

    private static func name(_ name: String?, _ folder: String) -> String {
        guard let name, !name.isEmpty else { return (folder as NSString).lastPathComponent }
        return name
    }

    private static func date(_ milliseconds: Double) -> Date { Date(timeIntervalSince1970: milliseconds / 1000) }

    // MARK: - What they are doing

    private static func transcript(of record: Record) -> URL? {
        let projects = URL(fileURLWithPath: record.settings).appendingPathComponent("projects")
        let folder = String(record.folder.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        let usual = projects.appendingPathComponent("\(folder)/\(record.id).jsonl")
        if FileManager.default.fileExists(atPath: usual.path) { return usual }
        // It moved to another folder on the way.
        return files(in: projects.path).lazy.map { $0.appendingPathComponent("\(record.id).jsonl") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func activity(of record: Record, in transcript: URL?) -> String {
        guard let transcript else { return record.note ?? (record.state == .idle ? "Nothing asked yet" : "") }
        let activity = ClaudeTranscript.shared.activity(in: transcript)
        switch record.state {
        case .working:
            if record.place == .script, let asked = activity.asked { return asked }
            return record.note ?? activity.running ?? "Thinking…"
        case .waiting:
            guard let running = activity.running else { return record.note ?? "" }
            switch record.note {
            case nil, "Needs an answer from you": return running
            case "Needs your permission"?, "Wants to reach the network"?: return "\(record.note!): \(running)"
            case let note?: return note
            }
        case .idle:
            return record.note ?? activity.said ?? activity.asked ?? ""
        }
    }

    private static func helpers(of transcript: URL) -> [HelperClaudeSession.Helper] {
        let folder = transcript.deletingPathExtension().appendingPathComponent("subagents")
        let found: [(date: Date, helper: HelperClaudeSession.Helper)] = files(in: folder.path).compactMap { file in
            guard file.lastPathComponent.hasSuffix(".meta.json") else { return nil }
            let id = String(file.lastPathComponent.dropLast(".meta.json".count))
            let record = folder.appendingPathComponent("\(id).jsonl")
            // One that was stopped along with its session never says that it's finished.
            guard let changed = (try? FileManager.default.attributesOfItem(atPath: record.path))?[.modificationDate] as? Date,
                  -changed.timeIntervalSinceNow < 600, let data = try? Data(contentsOf: file),
                  let entry = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], entry["finished"] as? Bool != true else { return nil }
            let title = entry["description"] as? String ?? entry["agentType"] as? String ?? "Helper"
            let running = ClaudeTranscript.shared.activity(in: record).running
            return (changed, .init(id: id, title: title, activity: running ?? "Thinking…"))
        }
        return found.sorted { $0.date > $1.date }.map(\.helper)
    }

    // MARK: - Going to one

    /// Returns what went wrong, or nil.
    static func open(_ id: String) -> String? {
        let records = records()
        guard let record = records.first(where: { $0.id == id }) else { return "This session has ended." }
        return open(record, among: records)
    }

    private static func open(_ record: Record, among records: [Record]) -> String? {
        switch record.place {
        case .app:
            // The link the app itself gives out for a session.
            guard let session = record.appSession, let url = URL(string: "claude://claude.ai/epitaxy/\(session)"),
                  NSWorkspace.shared.open(url) else { return "The Claude app didn't open." }
            return nil
        case .terminal:
            return showWindow(of: record.pid, otherwise: "The window of this session can't be found.")
        case .background:
            guard let job = record.job, job.range(of: "^[0-9a-f]{8}$", options: .regularExpression) != nil else { return "This session can't be opened." }
            if let terminal = terminal(showing: job, in: record.settings) { return showTab(terminal) }
            let settings = record.isLocalModel ? "CLAUDE_CONFIG_DIR='\(record.settings)' " : ""
            return run(attach, with: "\(settings)claude attach \(job)").error
        case .script:
            // Most likely another session started it.
            let above = ancestors(of: record.pid)
            if let parent = records.first(where: { above.contains($0.pid) }) { return open(parent, among: records) }
            return showWindow(of: record.pid, otherwise: "This one runs without a window.")
        }
    }

    /// The Terminal tab a background session is open in: the one it came from, or one that attached to it.
    private static func terminal(showing job: String, in settings: String) -> String? {
        if let parked = running(in: settings).first(where: { $0.parkedJobId == job }), let terminal = process(parked.pid)?.terminal { return terminal }
        return attachedTerminals()[job]
    }

    private static func attachedTerminals() -> [String: String] {
        var terminals: [String: String] = [:]
        for line in run("/bin/ps", ["-axo", "tty=,command="]).output.split(separator: "\n") where !line.hasPrefix("??") {
            guard let match = line.firstMatch(of: #/attach ([0-9a-f]{8})\b/#), let terminal = line.split(separator: " ").first else { continue }
            terminals[String(match.1)] = String(terminal)
        }
        return terminals
    }

    private static var attached: (jobs: Set<String>, date: Date) = ([], .distantPast)

    /// Good enough for the list if it's a few seconds old.
    private static func isAttached(_ job: String) -> Bool {
        lock.withLock {
            if -attached.date.timeIntervalSinceNow > 10 { attached = (Set(attachedTerminals().keys), .now) }
            return attached.jobs.contains(job)
        }
    }

    private static func showWindow(of pid: pid_t, otherwise missing: String) -> String? {
        for parent in ancestors(of: pid) {
            guard let app = NSRunningApplication(processIdentifier: parent), app.activationPolicy == .regular else { continue }
            if app.bundleIdentifier == "com.apple.Terminal", let terminal = process(pid)?.terminal { return showTab(terminal) }
            return app.activate() ? nil : missing
        }
        return missing
    }

    private static func process(_ pid: pid_t) -> (parent: pid_t, terminal: String?, start: Date)? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let device = info.kp_eproc.e_tdev, start = info.kp_proc.p_starttime
        return (info.kp_eproc.e_ppid, device == -1 ? nil : devname(device, S_IFCHR).map { String(cString: $0) },
                Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000))
    }

    private static func ancestors(of pid: pid_t) -> [pid_t] {
        var found: [pid_t] = [], pid = pid
        while found.count < 16, let parent = process(pid)?.parent, parent > 1 {
            found.append(parent)
            pid = parent
        }
        return found
    }

    // MARK: - Terminal

    private static let tab = """
        on run argv
            tell application "Terminal"
                repeat with theWindow in windows
                    try
                        repeat with theTab in tabs of theWindow
                            if tty of theTab is item 1 of argv then
                                set selected of theTab to true
                                if miniaturized of theWindow then set miniaturized of theWindow to false
                                set index of theWindow to 1
                                activate
                                return "found"
                            end if
                        end repeat
                    end try
                end repeat
                activate
            end tell
            return "missing"
        end run
        """

    private static let attach = """
        on run argv
            tell application "Terminal"
                do script item 1 of argv
                activate
            end tell
        end run
        """

    private static func showTab(_ terminal: String) -> String? {
        let result = run(tab, with: "/dev/\(terminal)")
        return result.error ?? (result.output.contains("missing") ? "That Terminal tab is closed." : nil)
    }

    /// The text goes along as an argument, so nothing in it can become part of the script.
    private static func run(_ script: String, with argument: String) -> (output: String, error: String?) {
        let result = run("/usr/bin/osascript", ["-e", script, argument])
        guard result.status != 0 else { return (result.output, nil) }
        let isRefused = result.errors.contains("-1743")
        return ("", isRefused ? "Allow the notch to control Terminal in System Settings > Privacy & Security > Automation." : "Terminal didn't answer.")
    }

    private static func run(_ path: String, _ arguments: [String]) -> (output: String, errors: String, status: Int32) {
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        (process.standardOutput, process.standardError) = (output, errors)
        guard (try? process.run()) != nil else { return ("", "", -1) }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let problems = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (text, problems, process.terminationStatus)
    }
}
