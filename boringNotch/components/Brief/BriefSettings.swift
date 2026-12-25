//
//  BriefSettings.swift
//  boringNotch
//
//  Settings > Brief: when it comes, what it's about, and whose mail it reads.
//

import Defaults
import SwiftUI

struct BriefSettings: View {
    @ObservedObject private var monitor = BriefMonitor.shared
    @ObservedObject private var gmail = GmailAccount.shared
    @Default(.briefReadsAppleMail) private var readsAppleMail
    @Default(.gmailAddress) private var gmailAddress
    @Default(.googleClientID) private var googleClientID

    var body: some View {
        Form {
            Section {
                BriefTimeRow(title: "Morning brief", isOn: .morningBrief, time: .morningBriefTime)
                BriefTimeRow(title: "Evening brief", isOn: .eveningBrief, time: .eveningBriefTime)
                Defaults.Toggle(key: .showBriefTab) { Text("Show the Brief tab") }
            } footer: {
                Text("At that time, or as soon as you're back at your Mac, a line comes down from the notch. Open the notch to read it. The tab has the latest headlines all day.")
                    .font(.caption).foregroundColor(.secondary)
            }
            TopicsSection()
            Section {
                if MailReader.hasAppleMail {
                    ConnectionRow(state: readsAppleMail ? monitor.mailProblem == nil ? .on : .warning : .off, title: "Apple Mail",
                                  detail: readsAppleMail ? monitor.mailProblem ?? "Unread mail from every account in Mail." : "Every account you've set up in Mail.") {
                        Button(readsAppleMail ? "Disconnect" : "Connect") { readsAppleMail.toggle() }
                    }
                }
                ConnectionRow(state: gmail.isSigningIn ? .busy : gmail.problem != nil ? .warning : gmailAddress == nil ? .off : .on, title: "Gmail", detail: gmailDetail) {
                    if gmail.isSigningIn {
                        Button("Cancel", action: gmail.cancelSignIn)
                    } else if GoogleClient(googleClientID) == nil {
                        Button("Set up…") { SettingsWindowController.shared.showWindow(page: "Calendar") }
                    } else {
                        if gmail.problem != nil { Link("Turn on the API", destination: GmailAccount.setupPage) }
                        Button(gmailAddress == nil ? "Sign in" : "Sign out") { Task { gmailAddress == nil ? await gmail.signIn() : await gmail.signOut() } }
                    }
                }
            } header: {
                Text("Mail")
            } footer: {
                Text("The brief says what each unread message is about and which ones wait for an answer. Mail is read and summed up on this Mac. It isn't sent anywhere, marked as read or changed. Newsletters are only counted.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section {
                ConnectionRow(state: LocalModel.status == .ready ? .on : .off, title: "Apple Intelligence",
                              detail: LocalModel.status.hint ?? "Sums up news and mail with the model that's part of macOS.") { EmptyView() }
            } header: {
                Text("Summaries")
            } footer: {
                Text("Without it you still get the headlines, in the publishers' own words, and the subjects of your mail.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Brief")
    }

    private var gmailDetail: String {
        if gmail.isSigningIn { return "Waiting for your browser…" }
        if let problem = gmail.problem { return problem }
        if let gmailAddress { return "Connected as \(gmailAddress). It can only read." }
        return GoogleClient(googleClientID) == nil ? "Uses the same Google set-up as the calendar. Do that first." : "Asks Google for permission to read, nothing else."
    }
}

private struct BriefTimeRow: View {
    let title: String
    @Default private var isOn: Bool
    @Default private var minutes: Int

    init(title: String, isOn: Defaults.Key<Bool>, time: Defaults.Key<Int>) {
        self.title = title
        _isOn = Default(isOn)
        _minutes = Default(time)
    }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        } set: { new in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: new)
            minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            DatePicker(title, selection: time, displayedComponents: .hourAndMinute).labelsHidden().disabled(!isOn)
            Toggle(title, isOn: $isOn).labelsHidden()
        }
    }
}

private struct TopicsSection: View {
    @Default(.briefTopics) private var topics
    @Default(.briefFeeds) private var feeds
    @State private var address = ""
    @State private var problem: String?
    @State private var isLooking = false

    var body: some View {
        Section {
            FlowRows(spacing: 7) {
                ForEach(NewsTopic.allCases) { topic in
                    let isOn = topics.contains(topic)
                    Button {
                        topics = isOn ? topics.filter { $0 != topic } : NewsTopic.allCases.filter { topics.contains($0) || $0 == topic }
                    } label: {
                        Label(topic.title, systemImage: topic.symbol)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(isOn ? .white : .primary)
                            .background(Capsule().fill(isOn ? AnyShapeStyle(Color.effectiveAccent) : AnyShapeStyle(.quaternary)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(topic.feeds.map(\.publisher).joined(separator: ", "))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
            ForEach(feeds) { feed in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(feed.publisher)
                        Text(feed.url.host() ?? feed.url.absoluteString).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove") { feeds.removeAll { $0 == feed } }
                }
            }
            HStack {
                TextField("Add a site", text: $address, prompt: Text("example.com or the address of its feed")).onSubmit(add)
                if isLooking { ProgressView().controlSize(.small) } else { Button("Add", action: add).disabled(address.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout) }
        } header: {
            Text("Headlines")
        } footer: {
            Text("They come straight from the publishers' own feeds: \(publishers). What many of them report comes first.")
                .font(.caption).foregroundColor(.secondary)
        }
    }

    private var publishers: String {
        let names = topics.flatMap(\.feeds).map(\.publisher).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return names.isEmpty ? "none chosen yet" : names.formatted(.list(type: .and))
    }

    private func add() {
        guard !isLooking else { return }
        (isLooking, problem) = (true, nil)
        Task {
            defer { isLooking = false }
            do {
                let feed = try await FeedReader.find(address)
                if !feeds.contains(where: { $0.url == feed.url }) { feeds.append(feed) }
                address = ""
            } catch {
                problem = error is URLError ? "This address can't be reached." : error.localizedDescription
            }
        }
    }
}
