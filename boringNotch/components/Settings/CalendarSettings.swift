//
//  CalendarSettings.swift
//  boringNotch
//

import Defaults
import SwiftUI

struct CalendarSettings: View {
    @ObservedObject private var calendarManager = CalendarManager.shared
    @ObservedObject private var google = GoogleCalendarManager.shared
    @Default(.showCalendar) var showCalendar: Bool
    @Default(.calendarSelectionState) private var selectionState

    var body: some View {
        Form {
            Defaults.Toggle(key: .showCalendar) {
                Text("Show calendar on Home")
            }
            Defaults.Toggle(key: .showCalendarTab) {
                Text("Show Calendar tab")
            }
            GoogleAccountSection()
            MacAccountsSection()
            if calendarManager.calendarAccounts.count > 1 || calendarManager.activeCalendarAccount != nil {
                Section {
                    Picker("Show events from", selection: Binding(
                        get: { calendarManager.activeCalendarAccount },
                        set: { account in Task { await calendarManager.setCalendarAccount(account) } }
                    )) {
                        Text("All accounts").tag(String?.none)
                        ForEach(accountChoices, id: \.self) { account in
                            Text(calendarManager.title(forAccount: account)).tag(String?.some(account))
                        }
                    }
                }
            }
            if !calendarManager.shownEventCalendars.isEmpty {
                Section(header: Text("Calendars")) { toggles(for: calendarManager.shownEventCalendars) }
            }
            if !calendarManager.reminderLists.isEmpty {
                Section(header: Text("Reminders")) { toggles(for: calendarManager.reminderLists) }
            }
            Section(header: Text("Options")) {
                Defaults.Toggle(key: .hideCompletedReminders) {
                    Text("Hide completed reminders")
                }
                Defaults.Toggle(key: .hideAllDayEvents) {
                    Text("Hide all-day events")
                }
                Defaults.Toggle(key: .autoScrollToNextEvent) {
                    Text("Auto-scroll to next event")
                }
                Defaults.Toggle(key: .showFullEventTitles) {
                    Text("Always show full event titles")
                }
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Calendar")
        .task {
            await calendarManager.refreshMacAccounts()
            if google.email != nil { await calendarManager.retryGoogle() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Coming back from System Settings: show what changed there.
            Task { await calendarManager.refreshMacAccounts() }
        }
    }

    private var accountChoices: [String] {
        Set(calendarManager.calendarAccounts + [calendarManager.activeCalendarAccount].compactMap { $0 }).sorted()
    }

    private func toggles(for calendars: [CalendarModel]) -> some View {
        ForEach(calendars, id: \.id) { calendar in
            Toggle(
                isOn: Binding(
                    get: { calendarManager.getCalendarSelected(calendar) },
                    set: { isSelected in
                        Task { await calendarManager.setCalendarSelected(calendar, isSelected: isSelected) }
                    }
                )
            ) {
                Text(calendar.title)
            }
            .toggleStyle(.checkbox)
            .tint(lighterColor(from: calendar.color))
            .disabled(!showCalendar)
        }
    }
}

/// One line that says plainly whether something is connected.
struct ConnectionRow<Actions: View>: View {
    enum State {
        case on, off, busy, warning
    }

    let state: State
    let title: String
    let detail: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            Group {
                switch state {
                case .on: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .off: Image(systemName: "circle.dashed").foregroundStyle(.secondary)
                case .busy: ProgressView().controlSize(.small)
                case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .font(.title3)
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            actions
        }
        .accessibilityElement(children: .combine)
    }
}

private struct GoogleAccountSection: View {
    @ObservedObject private var calendarManager = CalendarManager.shared
    @ObservedObject private var google = GoogleCalendarManager.shared
    @Default(.googleClientID) private var clientID
    @State private var isShowingSetup = false

    private var isSetUp: Bool { GoogleClient(clientID) != nil }
    private var count: String {
        google.calendars.count == 1 ? "1 calendar" : "\(google.calendars.count) calendars"
    }

    var body: some View {
        Section {
            row
            if google.email == nil {
                DisclosureGroup(isSetUp ? "Google setup" : "One-time Google setup", isExpanded: $isShowingSetup) { setup }
            }
        } header: {
            Text("Google Calendar")
        } footer: {
            if google.email == nil {
                Text("You can sign in with any Google account, including a school or work one. If Google says the app is blocked, that school or workplace has to allow it first.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .onAppear { isShowingSetup = !isSetUp }
    }

    @ViewBuilder private var row: some View {
        switch google.status {
        case .signedOut:
            ConnectionRow(
                state: google.signInError == nil ? .off : .warning,
                title: "Not connected",
                detail: google.signInError ?? (isSetUp ? "Sign in with your browser. The notch can only read your calendar." : "Finish the one-time setup below, then sign in.")
            ) {
                Button("Sign in with Google") { Task { await calendarManager.connectGoogle() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isSetUp)
            }
        case .signingIn:
            ConnectionRow(state: .busy, title: "Waiting for Google", detail: "Finish signing in in your browser.") {
                Button("Cancel") { google.cancelSignIn() }
            }
        case .checking:
            ConnectionRow(state: .busy, title: google.email ?? "Google", detail: "Checking the connection…") { signOut }
        case .connected:
            ConnectionRow(
                state: .on,
                title: "Connected as \(google.email ?? "Google")",
                detail: count + (google.lastUpdated.map { ", updated at \($0.formatted(date: .omitted, time: .shortened))" } ?? "")
            ) { signOut }
        case .problem(let error):
            ConnectionRow(
                state: .warning,
                title: error == .offline ? "Signed in, but offline" : "Google needs attention",
                detail: error.localizedDescription
            ) {
                switch error {
                case .signInExpired, .denied:
                    Button("Sign in again") { Task { await calendarManager.connectGoogle() } }
                        .disabled(!isSetUp)
                case .calendarAPIDisabled:
                    Link("Turn on", destination: GoogleSetupLink.calendarAPI)
                    Button("Try again") { Task { await calendarManager.retryGoogle() } }
                default:
                    Button("Try again") { Task { await calendarManager.retryGoogle() } }
                }
                signOut
            }
        }
    }

    private var signOut: some View {
        Button("Sign out") { Task { await calendarManager.disconnectGoogle() } }
    }

    @ViewBuilder private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            step(1, "Register the notch with a **personal** Google account. Choose **External** as the audience.") {
                Link("Open Google", destination: GoogleSetupLink.overview)
            }
            step(2, "Under Audience, click **Publish app**. Otherwise Google signs you out every 7 days.") {
                Link("Open Audience", destination: GoogleSetupLink.audience)
            }
            step(3, "Turn on the Google Calendar API for the same project.") {
                Link("Open API page", destination: GoogleSetupLink.calendarAPI)
            }
            step(4, "Create a client. Choose **iOS**, with the bundle ID `\(bundleIdentifier)`") {
                Button("Copy ID") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(bundleIdentifier, forType: .string)
                }
                Link("Open Clients", destination: GoogleSetupLink.clients)
            }
            step(5, "Paste the client ID Google gives you:") { EmptyView() }
            TextField("Client ID", text: $clientID, prompt: Text("1234-abc.apps.googleusercontent.com"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
            if !clientID.isEmpty {
                Label(
                    isSetUp ? "That's a valid client ID. You can sign in now." : "That doesn't look like a client ID. It ends in .apps.googleusercontent.com",
                    systemImage: isSetUp ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(isSetUp ? .green : .orange)
            }
        }
        .padding(.vertical, 4)
    }

    private func step(_ number: Int, _ text: LocalizedStringKey, @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("\(number).").foregroundStyle(.secondary).monospacedDigit()
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action()
        }
        .font(.callout)
    }
}

private enum GoogleSetupLink {
    static let overview = URL(string: "https://console.cloud.google.com/auth/overview")!
    static let audience = URL(string: "https://console.cloud.google.com/auth/audience")!
    static let clients = URL(string: "https://console.cloud.google.com/auth/clients")!
    static let calendarAPI = URL(string: "https://console.cloud.google.com/apis/library/calendar-json.googleapis.com")!
}

/// Accounts that come from System Settings > Internet Accounts.
private struct MacAccountsSection: View {
    @ObservedObject private var calendarManager = CalendarManager.shared

    var body: some View {
        Section {
            switch calendarManager.calendarAuthorizationStatus {
            case .fullAccess:
                if calendarManager.macAccounts.isEmpty {
                    ConnectionRow(state: .off, title: "No accounts found", detail: "No account in System Settings has Calendars turned on.") { EmptyView() }
                }
                ForEach(calendarManager.macAccounts, id: \.name) { account in
                    ConnectionRow(
                        state: .on, title: account.name,
                        detail: "Connected, " + (account.calendars == 1 ? "1 calendar" : "\(account.calendars) calendars")
                    ) { EmptyView() }
                }
            case .notDetermined:
                ConnectionRow(state: .off, title: "Not connected", detail: "The notch hasn't been allowed to see this Mac's calendars.") {
                    Button("Allow access") {
                        Task {
                            await calendarManager.checkCalendarAuthorization()
                            await calendarManager.checkReminderAuthorization()
                        }
                    }
                }
            default:
                ConnectionRow(state: .warning, title: "Access is turned off", detail: "Turn on full calendar access for the notch in System Settings.") {
                    Button("Open Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                    }
                }
            }
            Button("Open Internet Accounts…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!)
            }
        } header: {
            Text("Accounts on this Mac")
        } footer: {
            Text("Accounts from System Settings. If one is missing here, turn on Calendars for it there.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
}
