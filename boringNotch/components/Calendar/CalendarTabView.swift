//
//  CalendarTabView.swift
//  boringNotch
//
//  The Calendar tab: a week to pick from, and everything on the chosen day.
//

import Defaults
import EventKit
import SwiftUI

struct CalendarTabView: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var manager = CalendarManager.shared
    @ObservedObject private var google = GoogleCalendarManager.shared
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @Default(.showCalendarTab) private var showCalendarTab
    @Default(.hideAllDayEvents) private var hideAllDayEvents
    @Default(.hideCompletedReminders) private var hideCompletedReminders

    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var week = 0
    @State private var events: [EventModel] = []
    @State private var hasLoaded = false
    /// 1 when the chosen day is later than the last one, -1 when it is earlier.
    @State private var direction: CGFloat = 1

    /// As far as Google's events are loaded.
    private static let weeks = -1...3

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            DayHeading(day: day, isToday: day == today, upNext: upNext) { choose(today, week: 0) }
                .frame(width: 128)
                .cascade(0)
            VStack(spacing: 6) {
                WeekStrip(
                    days: days(inWeek: week), selected: day, colors: colors, direction: direction,
                    canGoBack: week > Self.weeks.lowerBound, canGoForward: week < Self.weeks.upperBound,
                    onMove: { move(by: $0) }, onChoose: { choose($0, week: week) })
                    .cascade(1)
                ZStack { agenda.id(day).transition(.quickLeave(DayChange(direction: direction))) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .cascade(2)
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Scrolling the list must not close the notch.
        .onHover { vm.isHoveringCalendar = $0 }
        .onDisappear { vm.isHoveringCalendar = false }
        .onChange(of: showCalendarTab, initial: true) { _, isShown in
            if !isShown { coordinator.show(.home) }
        }
        .task(id: week) {
            await load()
            while !Task.isCancelled {
                await manager.refresh()
                await load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .onChange(of: manager.allCalendars) { Task { await load() } }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in Task { await load() } }
    }

    // MARK: Agenda

    @ViewBuilder private var agenda: some View {
        let shown = events(on: day)
        if !shown.isEmpty {
            Agenda(events: shown, isToday: day == today) { event, isDone in
                await manager.setReminderCompleted(reminderID: event.id, completed: isDone)
                await load()
            }
        } else if case .problem(let problem) = google.status {
            notice("exclamationmark.triangle", problem.localizedDescription, button: "Sign in again") {
                Task { await manager.connectGoogle() }
            }
        } else if !hasLoaded {
            ProgressView().controlSize(.small)
        } else if manager.allCalendars.isEmpty {
            notice("calendar.badge.plus", "No calendar is connected yet.", button: "Connect one") {
                SettingsWindowController.shared.showWindow(page: "Calendar")
            }
        } else {
            notice("sparkles", day == today ? "Nothing on today" : "Nothing planned")
        }
    }

    private func notice(_ symbol: String, _ text: String, button: String? = nil, action: @escaping () -> Void = {}) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.gray)
            Text(text).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
            if let button {
                Button(button, action: action)
                    .buttonStyle(.pressable)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .frame(height: 24)
                    .background(Capsule().fill(.white))
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Choosing

    private func days(inWeek week: Int) -> [Date] {
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: week * 7 + $0, to: start) }
    }

    private func move(by step: Int) {
        guard Self.weeks.contains(week + step), let new = Calendar.current.date(byAdding: .day, value: step * 7, to: day) else { return }
        choose(new, week: week + step)
    }

    private func choose(_ new: Date, week newWeek: Int) {
        guard new != day || newWeek != week else { return }
        // Set first: what leaves has to know the direction as well.
        direction = new >= day ? 1 : -1
        withAnimation(Motion.tab) { (day, week) = (new, newWeek) }
    }

    // MARK: Events

    private func load() async {
        let days = days(inWeek: week)
        guard let first = days.first, let last = days.last, let end = Calendar.current.date(byAdding: .day, value: 1, to: last) else { return }
        // Today stays loaded for "up next" while another week is on show.
        let loaded = await manager.events(from: min(first, today), to: max(end, today.addingTimeInterval(86_400)))
        guard !Task.isCancelled else { return }
        withAnimation(Motion.tab) {
            if loaded != events { events = loaded }
            hasLoaded = true
        }
    }

    private func events(on day: Date) -> [EventModel] {
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: day) else { return [] }
        return events.filter { event in
            guard event.start < end, event.end > day || event.start >= day else { return false }
            if event.isAllDay && hideAllDayEvents { return false }
            if case .reminder(let isDone) = event.type { return !isDone || !hideCompletedReminders }
            return true
        }
        .sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
    }

    /// The colours of up to three calendars with something on each day.
    private var colors: [Date: [Color]] {
        Dictionary(uniqueKeysWithValues: days(inWeek: week).map { day in
            var seen = Set<String>()
            let first = events(on: day).filter { seen.insert($0.calendar.id).inserted }.prefix(3)
            return (day, first.map { Color($0.calendar.color) })
        })
    }

    private func upNext(at now: Date) -> EventModel? {
        events(on: today).first { !$0.isAllDay && $0.end > now && $0.type.isEvent }
    }
}

/// A day's events slide the way the days run.
private struct DayChange: Transition {
    let direction: CGFloat

    func body(content: Content, phase: TransitionPhase) -> some View {
        let distance: CGFloat = Motion.isReduced ? 0 : 36 * direction
        content
            .offset(x: phase == .willAppear ? distance : phase == .didDisappear ? -distance : 0)
            .blur(radius: phase.isIdentity ? 0 : 5)
            .opacity(phase.isIdentity ? 1 : 0)
    }
}

// MARK: - Day

private struct DayHeading: View {
    let day: Date
    let isToday: Bool
    let upNext: (Date) -> EventModel?
    let onToday: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(day.formatted(.dateTime.weekday(.wide)))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isToday ? Color.effectiveAccent : .gray)
                .contentTransition(.opacity)
            Text(day.formatted(.dateTime.day()))
                .font(.system(size: 46, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText(value: day.timeIntervalSinceReferenceDate))
                .frame(height: 48)
            Text(day.formatted(.dateTime.month(.wide).year()))
                .font(.caption)
                .foregroundStyle(.gray)
                .contentTransition(.opacity)
            Spacer(minLength: 4)
            ZStack(alignment: .leading) {
                if isToday {
                    TimelineView(.periodic(from: .now, by: 20)) { context in
                        next(at: context.date)
                    }
                    .transition(.blurReplace)
                } else {
                    Button(action: onToday) {
                        Label("Today", systemImage: "arrow.uturn.backward")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(Capsule().fill(.white.opacity(0.14)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                    .transition(.blurReplace)
                }
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder private func next(at now: Date) -> some View {
        if let event = upNext(now) {
            VStack(alignment: .leading, spacing: 1) {
                Text(event.start <= now ? "Now, \(length(event.end.timeIntervalSince(now))) left" : "In \(length(event.start.timeIntervalSince(now)))")
                    .foregroundStyle(Color(event.calendar.color))
                    .contentTransition(.numericText(countsDown: true))
                Text(event.title).foregroundStyle(.white.opacity(0.85)).truncationMode(.tail)
            }
            .font(.caption.weight(.medium))
        }
    }

    private func length(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        return minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min"
    }
}

// MARK: - Week

private struct WeekStrip: View {
    let days: [Date]
    let selected: Date
    let colors: [Date: [Color]]
    let direction: CGFloat
    let canGoBack: Bool
    let canGoForward: Bool
    let onMove: (Int) -> Void
    let onChoose: (Date) -> Void
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            arrow("chevron.left", "Previous week", isOn: canGoBack) { onMove(-1) }
            ZStack {
                HStack(spacing: 0) {
                    ForEach(days, id: \.self) { day in
                        DayCell(day: day, isSelected: day == selected, colors: colors[day] ?? [], selection: selection) { onChoose(day) }
                    }
                }
                .id(days.first)
                .transition(.quickLeave(DayChange(direction: direction)))
            }
            arrow("chevron.right", "Next week", isOn: canGoForward) { onMove(1) }
        }
        .frame(height: 46)
    }

    private func arrow(_ symbol: String, _ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        HoverButton(icon: symbol, iconColor: .gray, action: action)
            .disabled(!isOn)
            .opacity(isOn ? 1 : 0.25)
            .help(label)
            .accessibilityLabel(label)
    }
}

private struct DayCell: View {
    let day: Date
    let isSelected: Bool
    let colors: [Color]
    let selection: Namespace.ID
    let onChoose: () -> Void
    @State private var isHovering = false

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        Button(action: onChoose) {
            VStack(spacing: 1) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(isSelected ? .white.opacity(0.85) : .gray)
                Text(day.formatted(.dateTime.day()))
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .foregroundStyle(isSelected || !isToday ? .white : Color.effectiveAccent)
                HStack(spacing: 2) {
                    ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                        Circle().fill(isSelected ? .white : color).frame(width: 4, height: 4).transition(.scale)
                    }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.effectiveAccent.opacity(0.85))
                        .matchedGeometryEffect(id: "day", in: selection)
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(isHovering ? 0.1 : 0))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .onHover { isHovering = $0 }
        .animation(Motion.hover, value: isHovering)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Events

private struct Agenda: View {
    let events: [EventModel]
    let isToday: Bool
    let onComplete: (EventModel, Bool) async -> Void
    @Default(.autoScrollToNextEvent) private var autoScrollToNextEvent

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                        AgendaRow(event: event) { await onComplete(event, $0) }
                            .cascade(index)
                            .softScrollEdges()
                            .transition(.scale(scale: 0.95).combined(with: .opacity))
                    }
                }
                .padding(.bottom, 8)
            }
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 12)
                }
            }
            .onAppear {
                guard isToday, autoScrollToNextEvent,
                      let next = events.first(where: { !$0.isAllDay && $0.end > .now }), next.id != events.first?.id else { return }
                scroller.scrollTo(next.id, anchor: .top)
            }
        }
    }
}

private struct AgendaRow: View {
    let event: EventModel
    let onComplete: (Bool) async -> Void
    @Environment(\.openURL) private var openURL
    @Default(.showFullEventTitles) private var showFullEventTitles
    @State private var isHovering = false

    private var color: Color { Color(event.calendar.color) }
    private var isDone: Bool { event.type == .reminder(completed: true) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            row(at: context.date)
        }
    }

    private func row(at now: Date) -> some View {
        let isOver = isDone || (!event.isAllDay && event.end < now && event.type.isEvent)
        return HStack(spacing: 9) {
            if event.type.isReminder {
                ReminderToggle(isOn: Binding(get: { isDone }, set: { new in Task { await onComplete(new) } }), color: color)
            } else {
                progress(at: now)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(event.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .strikethrough(isDone)
                    .lineLimit(showFullEventTitles ? nil : 1)
                if let place = event.location, !place.isEmpty {
                    Text(place).font(.caption2).foregroundStyle(.gray).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Text(time)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.gray)
                .fixedSize()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(minHeight: 30)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(isHovering ? 0.26 : 0.14)))
        .contentShape(Rectangle())
        .opacity(isOver ? 0.5 : 1)
        .onTapGesture { if let url = event.calendarAppURL() { openURL(url) } }
        .onHover { isHovering = $0 }
        .animation(Motion.hover, value: isHovering)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .help(event.title)
    }

    /// The calendar's colour, filling up from the top while the event is on.
    private func progress(at now: Date) -> some View {
        let length = event.end.timeIntervalSince(event.start)
        let isOn = !event.isAllDay && length > 0 && event.start <= now && event.end > now
        let part = isOn ? now.timeIntervalSince(event.start) / length : 1
        return Capsule().fill(color.opacity(isOn ? 0.35 : 1))
            .overlay { GeometryReader { geo in Capsule().fill(color).frame(height: geo.size.height * part) } }
            .frame(width: 3)
            .frame(maxHeight: 22)
    }

    private var time: String {
        if event.isAllDay { return "All day" }
        let start = event.start.formatted(date: .omitted, time: .shortened)
        guard event.type.isEvent, event.end > event.start else { return start }
        return "\(start) – \(event.end.formatted(date: .omitted, time: .shortened))"
    }
}
