//
//  AgentMonitor.swift
//  boringNotch
//
//  Claude Code's and Codex's sessions on this Mac, and what they need from the user.
//

import Combine
import Defaults
import SwiftUI

@MainActor
final class AgentMonitor: ObservableObject {
    static let shared = AgentMonitor()

    /// Something only the user can settle.
    struct Alert: Identifiable, Equatable {
        let id: String
        let sessionID: String
        let name: String
        let folder: String
        let kind: AgentKind
        /// What the session says it waits for.
        let note: String
        /// Nil when it can only be settled in the session itself.
        let request: HelperClaudeRequest?
    }

    struct Outcome: Equatable {
        let symbol: String
        let text: String
    }

    /// Nil until they have been read once.
    @Published private(set) var sessions: [HelperClaudeSession]?
    @Published private(set) var alerts: [Alert] = []
    /// True for a few seconds after something new came up.
    @Published private(set) var isPeeking = false
    /// What became of the last answer, for a moment.
    @Published private(set) var outcome: Outcome?
    /// Why the last click didn't work.
    @Published private(set) var problem: String?
    @Published private(set) var folders: [HelperClaudeFolder] = []
    /// Keeps the card open while the user writes in it.
    @Published var isTyping = false
    /// The one opened in the Claude Code tab, and how much height it takes there.
    @Published private var reviewing: String?
    @Published var reviewHeight: CGFloat = 0

    /// Put off with "Later": only the Claude Code tab still shows them.
    @Published private var postponed: Set<String> = []
    @Published private var chosen: String?
    @Published private var hidden = Defaults[.hiddenAgents] { didSet { Defaults[.hiddenAgents] = hidden } }

    private var requests: [HelperClaudeRequest] = []
    private var answered: Set<String> = []
    /// When a session's last question was settled. Its state follows a little later.
    private var settled: [String: Date] = [:]
    private var watchers = 0
    private var requestLoop: Task<Void, Never>?
    private var sessionLoop: Task<Void, Never>?
    private var peekEnd: Task<Void, Never>?
    private var outcomeEnd: Task<Void, Never>?
    private var problemEnd: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    private init() {}

    /// Without the hidden ones, which go on in Claude as before.
    var shownSessions: [HelperClaudeSession]? { sessions?.filter { !hidden.contains($0.origin) } }
    var hiddenCount: Int { sessions?.count { hidden.contains($0.origin) } ?? 0 }
    /// The ones the closed notch shows, longest waiting first.
    var waiting: [Alert] { Defaults[.claudeAlerts] ? alerts.filter { !postponed.contains($0.id) } : [] }
    var current: Alert? { waiting.first { $0.id == chosen } ?? waiting.first }
    /// Questions that can be answered here, by session.
    var questions: [String: Alert] {
        Dictionary(alerts.filter { $0.request != nil }.map { ($0.sessionID, $0) }) { first, _ in first }
    }
    var reviewed: Alert? { reviewing.flatMap { id in alerts.first { $0.id == id } } }
    var isInstalled: Bool { !folders.isEmpty }
    var isConnected: Bool { folders.allSatisfy { $0.isConnected || $0.kind == .codex } }
    /// The one that started last comes first.
    var working: [HelperClaudeSession] { (shownSessions ?? []).filter { $0.state == .working && questions[$0.id] == nil } }

    // MARK: - Following Claude

    func start() {
        guard cancellables.isEmpty else { return }
        Publishers.Merge3(Defaults.publisher(.claudeAlerts), Defaults.publisher(.showAgentsTab), Defaults.publisher(.showWorkingAgents))
            .receive(on: RunLoop.main)
            .sink { _ in MainActor.assumeIsolated { AgentMonitor.shared.update() } }
            .store(in: &cancellables)
        update()
        Task { await refreshFolders() }
    }

    /// While the tab is on show, its rows say what each session is doing.
    func watch(_ isOn: Bool) {
        watchers = max(0, watchers + (isOn ? 1 : -1))
        sessionLoop?.cancel()
        sessionLoop = nil
        update()
        if isOn { Task { await refreshFolders() } }
    }

    private func update() {
        if Defaults[.claudeAlerts] {
            if requestLoop == nil { requestLoop = Task { await followRequests() } }
        } else if requestLoop != nil {
            requestLoop?.cancel()
            requestLoop = nil
            requests = []
            // Claude's own prompts go on alone.
            Task { await XPCHelperClient.shared.stopClaudeRequests() }
        }
        if Defaults[.claudeAlerts] || Defaults[.showWorkingAgents] || watchers > 0 {
            if sessionLoop == nil { sessionLoop = Task { await followSessions() } }
        } else {
            sessionLoop?.cancel()
            sessionLoop = nil
        }
        refreshAlerts()
    }

    private func followRequests() async {
        var version = 0
        while !Task.isCancelled {
            let news = await XPCHelperClient.shared.claudeRequests(after: version)
            guard !Task.isCancelled else { return }
            guard let news else {
                try? await Task.sleep(for: .seconds(2))
                continue
            }
            guard news.version != version else { continue }
            version = news.version
            let new = news.requests.filter { !answered.contains($0.id) }
            for old in requests where !new.contains(where: { $0.id == old.id }) { settled[old.sessionID] = .now }
            answered.formIntersection(news.requests.map(\.id))
            requests = new
            refreshAlerts()
        }
    }

    private func followSessions() async {
        while !Task.isCancelled {
            let isWatched = watchers > 0
            let list = await XPCHelperClient.shared.claudeSessions(withActivity: isWatched)
            guard !Task.isCancelled else { return }
            if let list, list != sessions { withAnimation(Motion.tab) { sessions = list } }
            refreshAlerts()
            // What was settled in Claude should be gone soon.
            try? await Task.sleep(for: .seconds(isWatched || !alerts.isEmpty ? 1 : 3))
        }
    }

    private func refreshAlerts() {
        // Until then nobody knows whose questions are hidden.
        guard let sessions, let shownSessions else { return }
        var new: [Alert] = requests.compactMap { request in
            let session = sessions.first { $0.id == request.sessionID }
            guard session.map({ !hidden.contains($0.origin) }) ?? true else { return nil }
            return Alert(id: request.id, sessionID: request.sessionID, name: session?.name ?? (request.folder as NSString).lastPathComponent,
                         folder: request.folder, kind: request.kind, note: "", request: request)
        }
        // What the hook doesn't pass on, or everything while it isn't there. It needs a moment, so give it one.
        for session in shownSessions where session.state == .waiting && !requests.contains(where: { $0.sessionID == session.id }) {
            let age = -session.since.timeIntervalSinceNow, id = "\(session.id) \(session.since.timeIntervalSince1970)"
            guard age > 3, session.since > settled[session.id] ?? .distantPast else { continue }
            // What had been waiting for long before the notch started isn't news. It's in the tab.
            guard age < 1800 || alerts.contains(where: { $0.id == id }) else { continue }
            new.append(Alert(id: id, sessionID: session.id, name: session.name,
                             folder: session.folder, kind: session.kind, note: session.activity, request: nil))
        }
        guard new != alerts else { return }
        let isNews = new.contains { alert in !alerts.contains { $0.id == alert.id } }
        withAnimation(new.isEmpty ? Motion.close : Motion.open) {
            alerts = new
            postponed.formIntersection(new.map(\.id))
        }
        if isNews { peek() }
    }

    // MARK: - Answers

    func allow(_ request: HelperClaudeRequest, always suggestion: Int? = nil) {
        let isPlan = request.plan != nil
        send(HelperClaudeAnswer(isAllowed: true, suggestion: suggestion), to: request,
             Outcome(symbol: "checkmark.circle.fill", text: isPlan ? "Plan approved" : suggestion == nil ? "Allowed" : "Always allowed"))
    }

    func deny(_ request: HelperClaudeRequest, saying message: String? = nil) {
        let isPlan = request.plan != nil
        send(HelperClaudeAnswer(isAllowed: false, message: message), to: request,
             Outcome(symbol: isPlan ? "arrow.uturn.backward.circle.fill" : "xmark.circle.fill", text: isPlan ? "Claude keeps planning" : "Denied"))
    }

    func answer(_ request: HelperClaudeRequest, with answers: [String: String]) {
        send(HelperClaudeAnswer(isAllowed: true, answers: answers), to: request, Outcome(symbol: "checkmark.circle.fill", text: "Answered"))
    }

    private func send(_ answer: HelperClaudeAnswer, to request: HelperClaudeRequest, _ outcome: Outcome) {
        guard requests.contains(where: { $0.id == request.id }) else { return }
        // It goes at once. Should Claude have stopped waiting in the meantime, the next line says so.
        answered.insert(request.id)
        settled[request.sessionID] = .now
        requests.removeAll { $0.id == request.id }
        isTyping = false
        show(outcome)
        refreshAlerts()
        Task {
            guard await !XPCHelperClient.shared.answerClaudeRequest(request.id, with: answer) else { return }
            show(Outcome(symbol: "clock.arrow.circlepath", text: "Already answered in \(request.kind.name)"))
        }
    }

    private func show(_ new: Outcome) {
        withAnimation(Motion.open) { outcome = new }
        outcomeEnd?.cancel()
        outcomeEnd = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.close) { outcome = nil }
        }
    }

    // MARK: - In the notch

    /// Shows what's new for a few seconds. After that a small sign beside the camera is enough.
    private func peek() {
        guard current != nil else { return }
        withAnimation(Motion.open) { isPeeking = true }
        peekEnd?.cancel()
        peekEnd = Task {
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.close) { isPeeking = false }
        }
    }

    func postpone(_ alert: Alert) {
        isTyping = false
        // Codex waits for the notch before it asks in its own window.
        if alert.kind == .codex, let request = alert.request {
            return send(HelperClaudeAnswer(isAllowed: false, isLeftToAgent: true), to: request, Outcome(symbol: "arrow.up.forward.circle.fill", text: "Codex asks you itself"))
        }
        withAnimation(Motion.close) { _ = postponed.insert(alert.id) }
    }

    func showNext() {
        let waiting = waiting
        guard waiting.count > 1, let index = waiting.firstIndex(where: { $0.id == current?.id }) else { return }
        isTyping = false
        withAnimation(Motion.tab) { chosen = waiting[(index + 1) % waiting.count].id }
    }

    func review(_ alert: Alert?) {
        guard alert?.id != reviewing else { return }
        isTyping = false
        withAnimation(Motion.tab) { reviewing = alert?.id }
    }

    // MARK: - Out of sight

    func hide(_ session: HelperClaudeSession) {
        withAnimation(Motion.tab) { hidden = (hidden + [session.origin]).suffix(200) }
        refreshAlerts()
    }

    /// Brings back those that are open now. The others stay hidden, should they ever go on.
    func showHidden() {
        let open = Set((sessions ?? []).map(\.origin))
        withAnimation(Motion.tab) { hidden.removeAll(where: open.contains) }
        refreshAlerts()
    }

    /// Brings a session's own window to the front. False when that didn't work; `problem` says why.
    @discardableResult
    func open(_ sessionID: String) async -> Bool {
        report(await XPCHelperClient.shared.openClaudeSession(sessionID))
        return problem == nil
    }

    // MARK: - Claude's settings

    func refreshFolders() async {
        let new = await XPCHelperClient.shared.claudeFolders()
        if new != folders { withAnimation(Motion.tab) { folders = new } }
    }

    func connect(_ folder: HelperClaudeFolder, isOn: Bool) async {
        report(await XPCHelperClient.shared.connectClaude(folder.path, isOn: isOn))
        await refreshFolders()
    }

    private func report(_ text: String?) {
        problemEnd?.cancel()
        withAnimation(Motion.quick) { problem = text }
        guard text != nil else { return }
        problemEnd = Task {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.quick) { problem = nil }
        }
    }
}

// MARK: - In words

extension String {
    /// A path the way people write it. The app's own home folder is its sandbox, so this needs the user's.
    var shortPath: String {
        guard let home = getpwuid(getuid())?.pointee.pw_dir.map({ String(cString: $0) }), self == home || hasPrefix(home + "/") else { return self }
        return "~" + dropFirst(home.count)
    }
}

extension HelperClaudeRequest {
    /// Follows the session's name: "wants to run a command".
    var wish: String {
        let name = file.map { ($0 as NSString).lastPathComponent } ?? "a file"
        switch tool {
        case "AskUserQuestion": return questions.count > 1 ? "has \(questions.count) questions" : "has a question"
        case "ExitPlanMode": return "has a plan"
        case "Bash": return "wants to run a command"
        case "Monitor": return "wants to watch a command"
        case "Edit", "MultiEdit", "NotebookEdit": return "wants to change \(name)"
        case "Write": return note == "New file" ? "wants to create \(name)" : "wants to replace \(name)"
        case "apply_patch": return file == nil ? "wants to change files" : note == "New file" ? "wants to create \(name)" : "wants to change \(name)"
        case "Read": return "wants to read \(name)"
        case "WebFetch": return "wants to open a web page"
        case "WebSearch": return "wants to search the web"
        case "Skill": return "wants to use a skill"
        default:
            let tool = tool.hasPrefix("mcp__") ? tool.components(separatedBy: "__").last ?? tool : tool
            return "wants to use “\(tool.replacingOccurrences(of: "_", with: " "))”"
        }
    }
}

extension AgentMonitor.Alert {
    var wish: String { request?.wish ?? "needs you" }
}

extension HelperClaudeSession.Place {
    var title: String {
        switch self {
        case .terminal: "Terminal"
        case .app: "Claude app"
        case .background: "Background"
        case .script: "Script"
        }
    }
}
