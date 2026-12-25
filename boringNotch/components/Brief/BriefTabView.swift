//
//  BriefTabView.swift
//  boringNotch
//
//  The brief: the headlines and what's in the mail, each summed up, with a click to the whole thing.
//

import Defaults
import SwiftUI

struct BriefTabView: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var monitor = BriefMonitor.shared
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @Default(.showBriefTab) private var showBriefTab
    @State private var page = BriefPage.headlines

    var body: some View {
        let edition = monitor.brief?.edition ?? Brief.Edition(at: .now)
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Sky(title: edition.title).cascade(0)
                VStack(spacing: 2) {
                    BriefPageButton(page: .headlines, count: monitor.brief?.stories.count ?? 0, tint: edition.tint, chosen: $page)
                    BriefPageButton(page: .mail, count: monitor.brief?.mails.count ?? 0, tint: edition.tint, chosen: $page)
                }
                .cascade(1)
                Spacer(minLength: 0)
                BriefFooter().cascade(2)
            }
            .frame(width: 128)
            ZStack {
                switch page {
                case .headlines: Headlines(tint: edition.tint).transition(.quickLeave(SideSlide(distance: -50)))
                case .mail: MailList(tint: edition.tint).transition(.quickLeave(SideSlide(distance: 50)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Scrolling the list must not close the notch.
        .onHover { vm.isHoveringCalendar = $0 }
        .onAppear { monitor.look() }
        .onDisappear { vm.isHoveringCalendar = false }
        .onChange(of: showBriefTab, initial: true) { _, isShown in
            if !isShown { coordinator.show(.home) }
        }
    }
}

private enum BriefPage: String {
    case headlines = "Headlines", mail = "Mail"
    var symbol: String { self == .headlines ? "newspaper.fill" : "envelope.fill" }
}

// MARK: - Left

/// The sky outside at this moment: the sun stands about as high as it does now, and at night the stars are out.
private struct Sky: View {
    let title: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: context.date)
            let hour = Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60, look = SkyLook(at: hour)
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: look.colors, startPoint: .top, endPoint: .bottom)
                if look.stars > 0 { stars.opacity(look.stars) }
                GeometryReader { space in
                    let place = look.isDay ? (hour - 6) / 13 : ((hour + 24 - 19).truncatingRemainder(dividingBy: 24)) / 11
                    // Beside the words, never behind them: low when it rises on the right, high at noon, low again when it sets.
                    let x = space.size.width * (0.8 + 0.08 * place), y = space.size.height * (0.58 - 0.34 * sin(.pi * min(1, max(0, place))))
                    if look.isDay {
                        Circle().fill(look.sun).frame(width: 15, height: 15)
                            .shadow(color: look.sun.opacity(0.9), radius: 9).shadow(color: look.sun.opacity(0.5), radius: 20)
                            .position(x: x, y: y)
                    } else {
                        Moon().fill(Color(red: 0.96, green: 0.95, blue: 0.88)).frame(width: 13, height: 13)
                            .shadow(color: .white.opacity(0.55), radius: 7)
                            .position(x: x, y: y)
                    }
                }
                Hills().fill(look.ground.gradient).frame(height: 24)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))).font(.system(size: 10, weight: .medium)).opacity(0.8)
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                .padding(.horizontal, 9)
                .padding(.bottom, 6)
            }
        }
        .frame(height: 70)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var stars: some View {
        Canvas { context, size in
            for (x, y, radius) in [(0.08, 0.2, 0.7), (0.2, 0.42, 0.5), (0.31, 0.13, 0.9), (0.44, 0.34, 0.5), (0.55, 0.1, 0.6), (0.66, 0.44, 0.7), (0.74, 0.2, 0.9), (0.86, 0.36, 0.5), (0.94, 0.12, 0.7), (0.5, 0.55, 0.4)] {
                context.fill(Path(ellipseIn: CGRect(x: x * size.width - radius, y: y * size.height - radius, width: radius * 2, height: radius * 2)), with: .color(.white.opacity(0.85)))
            }
        }
    }
}

private struct SkyLook {
    let colors: [Color]
    let sun: Color
    let ground: Color
    let stars: Double
    let isDay: Bool

    init(at hour: Double) {
        isDay = hour >= 6 && hour < 19
        switch hour {
        case 5..<8.5:
            colors = [Color(red: 0.2, green: 0.3, blue: 0.56), Color(red: 0.93, green: 0.56, blue: 0.43), Color(red: 1, green: 0.8, blue: 0.52)]
            (sun, ground, stars) = (Color(red: 1, green: 0.87, blue: 0.6), Color(red: 0.24, green: 0.2, blue: 0.34), hour < 6 ? 0.5 : 0)
        case 8.5..<16.5:
            colors = [Color(red: 0.16, green: 0.45, blue: 0.83), Color(red: 0.53, green: 0.76, blue: 0.95)]
            (sun, ground, stars) = (Color(red: 1, green: 0.95, blue: 0.78), Color(red: 0.13, green: 0.33, blue: 0.42), 0)
        case 16.5..<20:
            colors = [Color(red: 0.19, green: 0.17, blue: 0.42), Color(red: 0.7, green: 0.32, blue: 0.47), Color(red: 0.98, green: 0.6, blue: 0.38)]
            (sun, ground, stars) = (Color(red: 1, green: 0.72, blue: 0.45), Color(red: 0.16, green: 0.11, blue: 0.25), hour < 19 ? 0 : 0.5)
        default:
            colors = [Color(red: 0.03, green: 0.05, blue: 0.16), Color(red: 0.13, green: 0.17, blue: 0.4)]
            (sun, ground, stars) = (.white, Color(red: 0.05, green: 0.07, blue: 0.17), 1)
        }
    }
}

private struct Hills: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0, y: rect.height * 0.5))
            path.addCurve(to: CGPoint(x: rect.width * 0.55, y: rect.height * 0.42), control1: CGPoint(x: rect.width * 0.18, y: -rect.height * 0.05), control2: CGPoint(x: rect.width * 0.36, y: rect.height * 0.62))
            path.addCurve(to: CGPoint(x: rect.width, y: rect.height * 0.2), control1: CGPoint(x: rect.width * 0.72, y: rect.height * 0.24), control2: CGPoint(x: rect.width * 0.84, y: rect.height * 0.02))
            path.addLine(to: CGPoint(x: rect.width, y: rect.height))
            path.addLine(to: CGPoint(x: 0, y: rect.height))
            path.closeSubpath()
        }
    }
}

private struct Moon: Shape {
    func path(in rect: CGRect) -> Path {
        Path(ellipseIn: rect).subtracting(Path(ellipseIn: rect.offsetBy(dx: rect.width * 0.36, dy: -rect.height * 0.16)))
    }
}

private struct BriefPageButton: View {
    let page: BriefPage
    let count: Int
    let tint: Color
    @Binding var chosen: BriefPage
    @State private var isHovering = false

    var body: some View {
        let isChosen = page == chosen
        Button { withAnimation(Motion.tab) { chosen = page } } label: {
            HStack(spacing: 7) {
                Image(systemName: page.symbol).font(.system(size: 11)).foregroundStyle(isChosen ? tint : .gray).frame(width: 16)
                Text(page.rawValue).font(.system(size: 12, weight: isChosen ? .semibold : .medium)).foregroundStyle(isChosen ? .white : .white.opacity(0.7))
                Spacer(minLength: 0)
                if count > 0 {
                    Text("\(count)").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white.opacity(0.55))
                        .contentTransition(.numericText(value: Double(count)))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 25)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(isChosen ? 0.13 : isHovering ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .onHover { isHovering = $0 }
        .animation(Motion.hover, value: isHovering)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private struct BriefFooter: View {
    @ObservedObject private var monitor = BriefMonitor.shared
    @State private var isHovering = false

    var body: some View {
        Button { monitor.refresh() } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise")
                    .rotationEffect(.degrees(monitor.isPreparing && !Motion.isReduced ? 360 : 0))
                    .animation(monitor.isPreparing ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: monitor.isPreparing)
                Text(monitor.isPreparing ? "Reading…" : monitor.brief.map { "Updated \($0.date.formatted(date: .omitted, time: .shortened))" } ?? "Update").contentTransition(.opacity)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(isHovering ? 0.85 : 0.45))
            .padding(.leading, 8)
            .frame(height: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .disabled(monitor.isPreparing)
        .onHover { isHovering = $0 }
        .animation(Motion.hover, value: isHovering)
        .help("Look again now")
    }
}

// MARK: - Headlines

private struct Headlines: View {
    let tint: Color
    @ObservedObject private var monitor = BriefMonitor.shared

    var body: some View {
        if let brief = monitor.brief, !brief.stories.isEmpty {
            BriefList {
                if let summary = brief.summary {
                    BriefSummary(text: summary, tint: tint).cascade(0).transition(.blurReplace)
                }
                DayLine(edition: brief.edition, tint: tint)
                ForEach(Array(brief.stories.enumerated()), id: \.element.id) { index, story in
                    StoryRow(story: story).cascade(index + 1).softScrollEdges().transition(.opacity)
                }
            }
        } else if monitor.isPreparing {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            BriefNotice(symbol: "newspaper", text: monitor.newsProblem ?? "Choose what you want to read about.", button: monitor.newsProblem == nil ? "Topics…" : "Try again") {
                if monitor.newsProblem == nil { SettingsWindowController.shared.showWindow(page: "Brief") } else { monitor.refresh() }
            }
        }
    }
}

private struct BriefSummary: View {
    let text: String
    let tint: Color

    var body: some View {
        // The sign says where it comes from, and stays with the first line.
        (Text(Image(systemName: "sparkles")).font(.system(size: 11)).foregroundStyle(tint) + Text("  ") + Text(text))
            .font(.system(size: 13, weight: .medium))
            .lineSpacing(2)
            .foregroundStyle(.white.opacity(0.95))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.top, 2)
            .padding(.bottom, 6)
            .help("Summed up on this Mac by Apple Intelligence. It can be wrong.")
            .accessibilityLabel(text)
            .accessibilityHint("Summed up on this Mac. It can be wrong.")
    }
}

/// What's still to come today, or in the evening how tomorrow starts.
private struct DayLine: View {
    let edition: Brief.Edition
    let tint: Color
    @State private var words: String?

    var body: some View {
        ZStack {
            if let words {
                Button { BoringViewCoordinator.shared.show(.calendar) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "calendar").foregroundStyle(tint)
                        Text(words).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 9)
                    .frame(height: 27)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.13)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable(0.985))
                .transition(.blurReplace)
            }
        }
        .task(id: edition) {
            let new = await look()
            withAnimation(Motion.tab) { words = new }
        }
    }

    private func look() async -> String? {
        guard Defaults[.showCalendarTab] else { return nil }
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now), isLate = edition == .evening
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), let after = calendar.date(byAdding: .day, value: 2, to: today) else { return nil }
        let start = isLate ? tomorrow : Date.now
        let events = await CalendarManager.shared.events(from: start, to: isLate ? after : tomorrow)
            .filter { !$0.isAllDay && $0.type.isEvent && $0.start >= start }.sorted { $0.start < $1.start }
        guard let first = events.first else { return nil }
        let time = first.start.formatted(date: .omitted, time: .shortened), others = events.count - 1
        let rest = others == 0 ? "" : others == 1 ? ", then 1 more" : ", then \(others) more"
        return isLate ? "Tomorrow starts at \(time): \(first.title)" : "\(time) \(first.title)\(rest)"
    }
}

private struct StoryRow: View {
    @EnvironmentObject private var vm: BoringViewModel
    let story: NewsStory

    var body: some View {
        BriefRow(help: story.main.text.isEmpty ? "Read it at \(story.main.publisher)" : story.main.text) { read(story.main) } content: {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(story.main.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        Text(origin).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let image = story.image {
                    AsyncImage(url: image, transaction: Transaction(animation: Motion.value)) { phase in
                        if let picture = phase.image { picture.resizable().scaledToFill() } else { Color.white.opacity(0.06) }
                    }
                    .frame(width: 58, height: 39)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                }
            }
        }
        .contextMenu {
            ForEach(story.items.prefix(8), id: \.link) { item in
                Button("\(item.publisher): \(item.title.beginning(60))") { read(item) }
            }
        }
    }

    /// "BBC, NPR and 2 more, 3 h ago"
    private var origin: String {
        let all = story.publishers, named = all.prefix(all.count > 3 ? 2 : 3).joined(separator: ", ")
        let publishers = all.count > 3 ? "\(named) and \(all.count - 2) more" : named
        guard let date = story.date else { return publishers }
        let minutes = Int(-date.timeIntervalSinceNow / 60)
        return "\(publishers)  ·  \(minutes < 2 ? "now" : minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h")"
    }

    private func read(_ item: NewsItem) {
        NSWorkspace.shared.open(item.link)
        withAnimation(Motion.close) { vm.close() }
    }
}

// MARK: - Mail

private struct MailList: View {
    @EnvironmentObject private var vm: BoringViewModel
    let tint: Color
    @ObservedObject private var monitor = BriefMonitor.shared

    var body: some View {
        if !monitor.hasMail {
            BriefNotice(symbol: "envelope", text: "See what's in your mail without opening it. It's read and summed up on this Mac.", button: "Connect…") {
                SettingsWindowController.shared.showWindow(page: "Brief")
            }
        } else if let brief = monitor.brief, !brief.mails.isEmpty {
            BriefList {
                ForEach(Array(brief.mails.enumerated()), id: \.element.id) { index, mail in
                    MailRow(mail: mail, tint: tint) {
                        if let link = mail.link { NSWorkspace.shared.open(link) }
                        withAnimation(Motion.close) { vm.close() }
                    }
                    .cascade(index)
                    .softScrollEdges()
                    .transition(.opacity)
                }
                if brief.newsletters > 0 {
                    Text(brief.newsletters == 1 ? "and 1 newsletter" : "and \(brief.newsletters) newsletters")
                        .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.45)).frame(maxWidth: .infinity).padding(.top, 3)
                }
            }
        } else if monitor.isPreparing {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let problem = monitor.mailProblem {
            BriefNotice(symbol: "exclamationmark.triangle", text: problem, button: "Settings…") { SettingsWindowController.shared.showWindow(page: "Brief") }
        } else {
            BriefNotice(symbol: "checkmark.circle", text: monitor.brief.map { $0.newsletters > 0 ? "Nothing new since yesterday but newsletters." : "No unread mail since yesterday." } ?? "Nothing yet.")
        }
    }
}

private struct MailRow: View {
    let mail: MailNote
    let tint: Color
    let open: () -> Void

    var body: some View {
        BriefRow(help: mail.subject, action: open) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(mail.sender).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    if mail.needsReply {
                        Text("To answer")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 6)
                            .frame(height: 14)
                            .background(Capsule().fill(tint))
                    }
                    Spacer(minLength: 4)
                    Text(mail.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.45))
                }
                .lineLimit(1)
                Text(mail.line ?? (mail.subject.isEmpty ? "No subject" : mail.subject))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Shared parts

private struct BriefList<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 3) { content }.padding(.bottom, 10)
        }
        .defaultScrollAnchor(.top)
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
            }
        }
    }
}

private struct BriefRow<Content: View>: View {
    let help: String
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            content
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(isHovering ? 0.12 : 0.05)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable(0.985))
        .onHover { isHovering = $0 }
        .animation(Motion.hover, value: isHovering)
        .help(help)
    }
}

private struct BriefNotice: View {
    let symbol: String
    let text: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(.gray)
            Text(text).font(.callout).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.center).frame(maxWidth: 300)
            if let button { CapsuleButton(title: button, isMain: true, action: action) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cascade(1)
    }
}
