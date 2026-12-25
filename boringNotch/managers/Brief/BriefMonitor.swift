//
//  BriefMonitor.swift
//  boringNotch
//
//  The morning and the evening brief: puts it together shortly before its time and says so once someone is there to see it.
//

import AppKit
import Combine
import Defaults
import SwiftUI

extension Defaults.Keys {
    static let showBriefTab = Key<Bool>("showBriefTab", default: true)
    static let morningBrief = Key<Bool>("morningBrief", default: true)
    static let eveningBrief = Key<Bool>("eveningBrief", default: false)
    /// In minutes after midnight.
    static let morningBriefTime = Key<Int>("morningBriefTime", default: 7 * 60 + 30)
    static let eveningBriefTime = Key<Int>("eveningBriefTime", default: 18 * 60 + 30)
    static let briefTopics = Key<[NewsTopic]>("briefTopics", default: [.top, .technology])
    static let briefFeeds = Key<[NewsFeed]>("briefFeeds", default: [])
    /// When each was last announced.
    static let announcedBriefs = Key<[String: Date]>("announcedBriefs", default: [:])
}

struct Brief: Codable, Equatable {
    enum Edition: String, Codable, CaseIterable {
        case morning, afternoon, evening

        var title: String {
            switch self {
            case .morning: "Morning brief"
            case .afternoon: "Today so far"
            case .evening: "Evening brief"
            }
        }

        var symbol: String {
            switch self {
            case .morning: "sun.horizon.fill"
            case .afternoon: "sun.max.fill"
            case .evening: "moon.stars.fill"
            }
        }

        var tint: Color {
            switch self {
            case .morning: Color(red: 1, green: 0.74, blue: 0.4)
            case .afternoon: Color(red: 0.55, green: 0.8, blue: 1)
            case .evening: Color(red: 0.72, green: 0.68, blue: 1)
            }
        }

        init(at date: Date) {
            let hour = Calendar.current.component(.hour, from: date)
            self = (4..<12).contains(hour) ? .morning : (12..<17).contains(hour) ? .afternoon : .evening
        }
    }

    var edition: Edition
    var date: Date
    /// By the model on this Mac. Nil without one, or when it strayed from the stories.
    var summary: String?
    var stories: [NewsStory] = []
    var mails: [MailNote] = []
    var newsletters = 0

    var toAnswer: Int { mails.count { $0.needsReply } }
}

@MainActor
final class BriefMonitor: ObservableObject {
    static let shared = BriefMonitor()

    @Published private(set) var brief: Brief?
    @Published private(set) var isPreparing = false
    /// There's one nobody has looked at.
    @Published private(set) var isUnread = false
    /// Why there are no headlines, or no mail.
    @Published private(set) var newsProblem: String?
    @Published private(set) var mailProblem: String?

    private var loop: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    /// Ready, but not announced yet.
    private var prepared: Brief.Edition?

    private nonisolated static let mostStories = 9
    /// Time enough for slow feeds and twenty mails.
    private static let headStart = 180.0
    /// Nobody wants the morning's brief in the afternoon.
    private static let lasts = 5 * 3600.0

    private init() { brief = Self.load() }

    var hasMail: Bool { Defaults[.briefReadsAppleMail] || Defaults[.gmailAddress] != nil }

    func start() {
        guard loop == nil else { return }
        loop = Task {
            try? await Task.sleep(for: .seconds(12))
            while !Task.isCancelled {
                await lookAtTheClock()
                try? await Task.sleep(for: .seconds(20))
            }
        }
        // What's on show should fit what was just chosen.
        Defaults.publisher(keys: .briefTopics, .briefFeeds, .briefReadsAppleMail, .gmailAddress, options: [])
            .debounce(for: .seconds(1.5), scheduler: RunLoop.main)
            .sink { MainActor.assumeIsolated { BriefMonitor.shared.refresh() } }
            .store(in: &cancellables)
    }

    // MARK: - On time

    private func lookAtTheClock() async {
        for (edition, isOn, minutes) in [(Brief.Edition.morning, Defaults[.morningBrief], Defaults[.morningBriefTime]),
                                         (.evening, Defaults[.eveningBrief], Defaults[.eveningBriefTime])] where isOn {
            guard let moment = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) else { continue }
            let late = -moment.timeIntervalSinceNow
            guard late > -Self.headStart, late < Self.lasts, Defaults[.announcedBriefs][edition.rawValue] ?? .distantPast < moment else { continue }
            if prepared != edition || brief.map({ -$0.date.timeIntervalSinceNow > 1800 }) != false {
                await prepare(edition)
                guard brief?.stories.isEmpty == false else { return }
                prepared = edition
            }
            guard moment <= .now, Self.isSomeoneThere else { return }
            Defaults[.announcedBriefs][edition.rawValue] = .now
            prepared = nil
            announce(edition)
        }
    }

    /// The screen is on, unlocked and in use.
    private static var isSomeoneThere: Bool {
        guard CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return false }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard session?["CGSSessionScreenIsLocked"] as? Bool != true else { return false }
        return [CGEventType.mouseMoved, .keyDown, .leftMouseDown, .scrollWheel].contains { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < 90 }
    }

    private func announce(_ edition: Brief.Edition) {
        guard let brief else { return }
        isUnread = true
        var parts = [brief.stories.count == 1 ? "1 headline" : "\(brief.stories.count) headlines"]
        if brief.toAnswer > 0 {
            parts.append(brief.toAnswer == 1 ? "1 mail to answer" : "\(brief.toAnswer) mails to answer")
        } else if !brief.mails.isEmpty {
            parts.append(brief.mails.count == 1 ? "1 new mail" : "\(brief.mails.count) new mails")
        }
        NotchNews.shared.show(.init(symbol: edition.symbol, tint: edition.tint, title: edition.title, text: parts.joined(separator: ", "), page: .brief), for: 11)
    }

    // MARK: - On demand

    /// The tab is on show.
    func look() {
        isUnread = false
        guard brief.map({ -$0.date.timeIntervalSinceNow > 2 * 3600 }) ?? true else { return }
        refresh()
    }

    func refresh() {
        Task { await prepare(Brief.Edition(at: .now)) }
    }

    /// What's found shows up as it comes in.
    private func prepare(_ edition: Brief.Edition) async {
        guard !isPreparing else { return }
        withAnimation(Motion.tab) { isPreparing = true }
        defer { withAnimation(Motion.tab) { isPreparing = false } }
        async let mail = mails()
        let stories = await Self.stories()
        // Without a connection the last one is better than none.
        newsProblem = stories.isEmpty && !Defaults[.briefTopics].isEmpty ? "The news can't be reached right now." : nil
        if !stories.isEmpty || brief == nil {
            // The old summary and mails stay until there are new ones.
            let isSame = stories.prefix(3).map(\.id) == brief?.stories.prefix(3).map(\.id)
            withAnimation(Motion.tab) {
                brief = Brief(edition: edition, date: .now, summary: isSame ? brief?.summary : nil, stories: stories, mails: brief?.mails ?? [], newsletters: brief?.newsletters ?? 0)
            }
            if !isSame || brief?.summary == nil {
                let summary = await BriefWriter.summary(of: stories)
                withAnimation(Motion.tab) { brief?.summary = summary }
            }
        }
        if let new = await mail {
            withAnimation(Motion.tab) {
                brief?.mails = new.notes
                brief?.newsletters = new.newsletters
            }
        }
        save()
    }

    private static func stories() async -> [NewsStory] {
        let own = Defaults[.briefFeeds]
        let wanted = Defaults[.briefTopics].flatMap { topic in topic.feeds.map { (topic: NewsTopic?.some(topic), feed: $0) } } + own.map { (topic: nil, feed: $0) }
        let feeds = await withTaskGroup(of: (Int, [NewsItem]).self) { group in
            for (index, entry) in wanted.enumerated() { group.addTask { (index, await FeedReader.items(from: entry.feed)) } }
            return await group.reduce(into: [Int: [NewsItem]]()) { $0[$1.0] = $1.1 }
        }
        let read = wanted.indices.map { (topic: wanted[$0].topic, items: feeds[$0] ?? []) }
        return await Task.detached { NewsSorter.stories(from: read, since: Date(timeIntervalSinceNow: -20 * 3600), atMost: Self.mostStories) }.value
    }

    /// Nil when there's no mail to read, or it couldn't be read.
    private func mails() async -> (notes: [MailNote], newsletters: Int)? {
        guard hasMail else { return ([], 0) }
        let start = Date(timeIntervalSinceNow: -24 * 3600)
        var all: [IncomingMail] = [], problems: [String] = []
        if Defaults[.briefReadsAppleMail] {
            do { all += try await MailReader.appleMail(since: start) } catch { problems.append(error.localizedDescription) }
        }
        if Defaults[.gmailAddress] != nil {
            do { all += try await GmailAccount.shared.unread(since: start) } catch { problems.append(GmailAccount.shared.problem ?? error.localizedDescription) }
        }
        mailProblem = problems.first
        guard problems.isEmpty || !all.isEmpty else { return nil }
        // The same account may be in both.
        var seen: Set<String> = []
        let real = all.filter { !$0.isBulk }.sorted { $0.date > $1.date }.filter { seen.insert("\($0.sender)\n\($0.subject)").inserted }
        let known = Dictionary((brief?.mails ?? []).filter { $0.line != nil }.map { ($0.id, $0) }) { first, _ in first }
        var notes: [MailNote] = []
        for mail in real.prefix(MailReader.most) {
            var note = known[mail.id] ?? MailNote(id: mail.id, sender: mail.sender, subject: mail.subject, date: mail.date, link: mail.link)
            if note.line == nil, let new = await BriefWriter.line(from: mail.sender, subject: mail.subject, text: mail.text) { (note.line, note.needsReply) = (new.text, new.needsReply) }
            notes.append(note)
        }
        return (notes.sorted { ($0.needsReply ? 0 : 1, $1.date) < ($1.needsReply ? 0 : 1, $0.date) }, all.count { $0.isBulk })
    }

    // MARK: - Keeping it

    private static var file: URL {
        URL.applicationSupportDirectory.appendingPathComponent(bundleIdentifier, isDirectory: true).appendingPathComponent("brief.json")
    }

    private static func load() -> Brief? { try? JSONDecoder().decode(Brief.self, from: Data(contentsOf: file)) }

    private func save() {
        guard let brief, let data = try? JSONEncoder().encode(brief) else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard (try? data.write(to: Self.file, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }
}
