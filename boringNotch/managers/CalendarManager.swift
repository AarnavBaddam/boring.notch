//
//  CalendarManager.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 08/09/24.
//

import Defaults
import EventKit
import SwiftUI

// MARK: - CalendarManager

@MainActor
class CalendarManager: ObservableObject {
    static let shared = CalendarManager()

    @Published var currentWeekStartDate: Date
    @Published var events: [EventModel] = []
    @Published var allCalendars: [CalendarModel] = []
    @Published var eventCalendars: [CalendarModel] = []
    @Published var reminderLists: [CalendarModel] = []
    @Published var calendarAuthorizationStatus: EKAuthorizationStatus = .notDetermined
    @Published var reminderAuthorizationStatus: EKAuthorizationStatus = .notDetermined
    private var selectedCalendars: [CalendarModel] = []
    private let calendarService = CalendarService()
    private let google = GoogleCalendarManager.shared
    private var updateCount = 0

    private var eventStoreChangedObserver: NSObjectProtocol?

    private init() {
        self.currentWeekStartDate = CalendarManager.startOfDay(Date())
        setupEventStoreChangedObserver()
        Task {
            await reloadCalendarAndReminderLists()
        }
    }

    deinit {
        if let observer = eventStoreChangedObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func setupEventStoreChangedObserver() {
        eventStoreChangedObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task {
                await self?.reloadCalendarAndReminderLists()
            }
        }
    }

    @MainActor
    func reloadCalendarAndReminderLists() async {
        let all = await calendarService.calendars() + google.calendars
        self.eventCalendars = all.filter { !$0.isReminder }
        self.reminderLists = all.filter { $0.isReminder }
        self.allCalendars = all // for legacy compatibility, can be removed if not needed
        updateSelectedCalendars()
        await updateEvents()
    }

    func checkCalendarAuthorization() async {
        let status = EKEventStore.authorizationStatus(for: .event)
        DispatchQueue.main.async {
            print("📅 Current calendar authorization status: \(status)")
            self.calendarAuthorizationStatus = status
        }

        switch status {
        case .notDetermined:
            guard let granted = try? await calendarService.requestAccess(to: .event) else {
                self.calendarAuthorizationStatus = .notDetermined
                return
            }
            self.calendarAuthorizationStatus = granted ? .fullAccess : .denied
            if granted {
                await reloadCalendarAndReminderLists()
            }
        case .restricted, .denied:
            NSLog("Calendar access denied or restricted")
        case .fullAccess:
            NSLog("Full access")
            await reloadCalendarAndReminderLists()
        case .writeOnly:
            NSLog("Write only")
        @unknown default:
            print("Unknown authorization status")
        }
    }
    
    func checkReminderAuthorization() async {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        DispatchQueue.main.async {
            print("📅 Current reminder authorization status: \(status)")
            self.reminderAuthorizationStatus = status
        }

        switch status {
        case .notDetermined:
            guard let granted = try? await calendarService.requestAccess(to: .reminder) else {
                self.reminderAuthorizationStatus = .notDetermined
                return
            }
            self.reminderAuthorizationStatus = granted ? .fullAccess : .denied
            if granted {
                await reloadCalendarAndReminderLists()
            }
        case .restricted, .denied:
            NSLog("Reminder access denied or restricted")
        case .fullAccess:
            NSLog("Full access")
            await reloadCalendarAndReminderLists()
        case .writeOnly:
            NSLog("Write only")
        @unknown default:
            print("Unknown authorization status")
        }
    }
        

    func updateSelectedCalendars() {
        let shown = Set(shownEventCalendars.map { $0.id })
        selectedCalendars = allCalendars.filter {
            getCalendarSelected($0) && ($0.isReminder || shown.contains($0.id))
        }
    }

    // MARK: - Account

    /// Accounts that hold event calendars, as named in System Settings > Internet Accounts.
    var calendarAccounts: [String] {
        Set(eventCalendars.map { $0.account }).sorted()
    }

    /// The chosen account, or nil when showing every account or when the chosen one was removed.
    var activeCalendarAccount: String? {
        // Google stays chosen while signed in, even before its calendars have loaded.
        Defaults[.calendarAccount].flatMap {
            calendarAccounts.contains($0) || ($0 == GoogleCalendarManager.account && google.email != nil) ? $0 : nil
        }
    }

    func title(forAccount account: String) -> String {
        account == GoogleCalendarManager.account ? "\(google.email ?? "Google") (Google sign-in)" : account
    }

    var shownEventCalendars: [CalendarModel] {
        guard let account = activeCalendarAccount else { return eventCalendars }
        return eventCalendars.filter { $0.account == account }
    }

    func setCalendarAccount(_ account: String?) async {
        objectWillChange.send()
        Defaults[.calendarAccount] = account
        // An account added after calendars were hand-picked has none ticked: tick them, or nothing would show.
        if account != nil, case .selected(let identifiers) = Defaults[.calendarSelectionState],
           !shownEventCalendars.contains(where: { identifiers.contains($0.id) }) {
            Defaults[.calendarSelectionState] = .selected(identifiers.union(shownEventCalendars.map { $0.id }))
        }
        updateSelectedCalendars()
        await updateEvents()
    }

    func getCalendarSelected(_ calendar: CalendarModel) -> Bool {
        switch Defaults[.calendarSelectionState] {
        case .all:
            return true
        case .selected(let identifiers):
            return identifiers.contains(calendar.id)
        }
    }

    func setCalendarSelected(_ calendar: CalendarModel, isSelected: Bool) async {
        var selectionState = Defaults[.calendarSelectionState]

        switch selectionState {
        case .all:
            if !isSelected {
                let identifiers = Set(allCalendars.map { $0.id }).subtracting([calendar.id])
                selectionState = .selected(identifiers)
            }

        case .selected(var identifiers):
            if isSelected {
                identifiers.insert(calendar.id)
            } else {
                identifiers.remove(calendar.id)
            }

            selectionState =
                identifiers.isEmpty
                ? .all : identifiers.count == allCalendars.count ? .all : .selected(identifiers)  // if empty, select all
        }

        Defaults[.calendarSelectionState] = selectionState
        updateSelectedCalendars()
        await updateEvents()
    }

    static func startOfDay(_ date: Date) -> Date {
        return Calendar.current.startOfDay(for: date)
    }

    func updateCurrentDate(_ date: Date) async {
        currentWeekStartDate = Calendar.current.startOfDay(for: date)
        await updateEvents()
    }

    private func updateEvents() async {
        updateCount += 1
        let update = updateCount
        let start = currentWeekStartDate
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        let calendarIDs = selectedCalendars.map { $0.id }

        let local = await calendarService.events(from: start, to: end, calendars: calendarIDs)
        // Another day or calendar was picked meanwhile; that update shows its own events.
        guard update == updateCount else { return }
        show(local + google.events(from: start, to: end, calendars: calendarIDs))

        // Show what is already loaded first, then what Google has now.
        let known = google.calendars
        guard await google.refresh() else { return }
        if google.calendars != known {
            await reloadCalendarAndReminderLists()
        } else if update == updateCount {
            show(local + google.events(from: start, to: end, calendars: calendarIDs))
        }
    }

    /// Picks up what changed, in macOS and at Google.
    func refresh() async { await updateEvents() }

    /// Everything between two moments, for views that show more than the current day.
    func events(from start: Date, to end: Date) async -> [EventModel] {
        let ids = selectedCalendars.map { $0.id }
        let local = await calendarService.events(from: start, to: end, calendars: ids)
        return (local + google.events(from: start, to: end, calendars: ids)).sorted { $0.start < $1.start }
    }

    private func show(_ newEvents: [EventModel]) {
        let sorted = newEvents.sorted { $0.start < $1.start }
        if sorted != events { events = sorted }
    }

    // MARK: - Google

    func connectGoogle() async {
        guard await google.signIn() else { return }
        Defaults[.showCalendar] = true
        await reloadCalendarAndReminderLists()
        await setCalendarAccount(GoogleCalendarManager.account)
    }

    func retryGoogle() async {
        await google.refresh(force: true)
        await reloadCalendarAndReminderLists()
        // Calendars may have arrived only now, after hand-picking others.
        if Defaults[.calendarAccount] == GoogleCalendarManager.account {
            await setCalendarAccount(GoogleCalendarManager.account)
        }
    }

    func disconnectGoogle() async {
        if Defaults[.calendarAccount] == GoogleCalendarManager.account { Defaults[.calendarAccount] = nil }
        await google.signOut()
        await reloadCalendarAndReminderLists()
    }

    // MARK: - macOS accounts

    /// Accounts from System Settings, with how many calendars each one has.
    var macAccounts: [(name: String, calendars: Int)] {
        Dictionary(grouping: eventCalendars.filter { $0.account != GoogleCalendarManager.account }, by: \.account)
            .map { ($0.key, $0.value.count) }
            .sorted { $0.name < $1.name }
    }

    /// Reads the current permissions and accounts without asking for anything.
    func refreshMacAccounts() async {
        calendarAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
        reminderAuthorizationStatus = EKEventStore.authorizationStatus(for: .reminder)
        if calendarAuthorizationStatus == .fullAccess { calendarService.refreshSources() }
        await reloadCalendarAndReminderLists()
    }
    
    func setReminderCompleted(reminderID: String, completed: Bool) async {
        await calendarService.setReminderCompleted(reminderID: reminderID, completed: completed)
        await updateEvents()
    }
}
