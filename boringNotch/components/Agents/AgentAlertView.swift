//
//  AgentAlertView.swift
//  boringNotch
//
//  What Claude Code or Codex needs from the user: a line under the closed notch, and everything to answer it under the pointer.
//

import Defaults
import SwiftUI

/// How many are waiting. A ring spreads from it while it's new.
struct AgentBadge: View {
    let count: Int
    let isNew: Bool

    var body: some View {
        Text("\(count)")
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .contentTransition(.numericText(value: Double(count)))
            .foregroundStyle(.black)
            .frame(width: 17, height: 17)
            .background(Circle().fill(.orange))
            .background {
                if isNew && !Motion.isReduced {
                    Circle()
                        .stroke(.orange, lineWidth: 1.5)
                        .phaseAnimator([false, true]) { ring, isWide in
                            ring.scaleEffect(isWide ? 1.8 : 1).opacity(isWide ? 0 : 0.8)
                        } animation: { $0 ? .easeOut(duration: 1.3) : nil }
                }
            }
            .accessibilityLabel(count == 1 ? "An agent needs you" : "\(count) agents need you")
    }
}

/// Beside the camera for as long as something waits.
struct AgentActivity: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var agents = AgentMonitor.shared

    var body: some View {
        let side = max(0, vm.effectiveClosedNotchHeight - 12)
        HStack {
            AgentStar(kind: agents.current?.kind ?? .claude)
                .frame(width: side, height: side)
            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width - cornerRadiusInsets.closed.top)
            ZStack {
                if agents.waiting.isEmpty {
                    if let outcome = agents.outcome {
                        Image(systemName: outcome.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .transition(.blurReplace)
                    }
                } else {
                    AgentBadge(count: agents.waiting.count, isNew: agents.isPeeking)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .frame(width: side, height: side)
        }
        .frame(height: vm.effectiveClosedNotchHeight)
    }
}

/// Under the closed notch: a line while something is new, the whole question while the pointer is on it.
struct AgentAlertView: View {
    let isExpanded: Bool
    @ObservedObject private var agents = AgentMonitor.shared

    var body: some View {
        ZStack(alignment: .top) {
            if isExpanded, let alert = agents.current {
                AgentCard(alert: alert)
                    .id(alert.id)
                    .frame(width: 452)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 8)
                    .transition(NotchReveal.transition)
            } else if let outcome = agents.outcome {
                // Its sign is beside the camera.
                Text(outcome.text)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .line()
                    .transition(NotchReveal.transition)
            } else if let alert = agents.current {
                HStack(spacing: 5) {
                    Text(alert.name.count > 38 ? alert.name.prefix(36) + "…" : alert.name[...])
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                    Text(alert.wish).foregroundStyle(.white.opacity(0.7))
                }
                .font(.system(size: 12))
                .id(alert.id)
                .line()
                .transition(NotchReveal.transition)
            }
        }
    }
}

private extension View {
    func line() -> some View {
        lineLimit(1).fixedSize().padding(.horizontal, 8).padding(.top, 3).padding(.bottom, 9)
    }
}

// MARK: - The whole question

struct AgentCard: View {
    let alert: AgentMonitor.Alert
    /// As much of a command, change or plan as is seen at once. The rest scrolls.
    var room: CGFloat = 136
    /// In the Claude Code tab: goes back to the list.
    var onBack: (() -> Void)?
    @ObservedObject private var agents = AgentMonitor.shared
    @State private var isReady = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header.cascade(0)
            if let request = alert.request {
                if !request.questions.isEmpty {
                    QuestionForm(request: request, room: room + 46).cascade(1)
                } else {
                    PermissionForm(request: request, sessionID: alert.sessionID, room: room)
                }
            } else {
                unanswerable.cascade(1)
            }
            if let problem = agents.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.blurReplace)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        // A click meant for what was here a moment ago must not answer this one.
        .allowsHitTesting(isReady)
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            isReady = true
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if let onBack {
                PanelButton(symbol: "chevron.left", label: "Back to all agents", size: 24, action: onBack)
            } else {
                AgentStar(kind: alert.kind, size: 14)
            }
            Text(alert.name)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .layoutPriority(1)
            Text(alert.kind == .localModel ? "Local model" : alert.folder.shortPath)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 4)
            if onBack == nil && agents.waiting.count > 1 {
                CapsuleButton(title: "\((agents.waiting.firstIndex { $0.id == alert.id } ?? 0) + 1) of \(agents.waiting.count)",
                              symbol: "chevron.right", action: agents.showNext)
                    .help("Show the next one")
            }
            PanelButton(symbol: "arrow.up.forward", label: "Open this session", size: 24, action: open)
            if onBack == nil {
                PanelButton(symbol: "xmark", label: alert.kind == .codex ? "Answer in Codex instead" : "Later", size: 24) { agents.postpone(alert) }
            }
        }
    }

    /// Without the hook, or for the few things it doesn't pass on.
    private var unanswerable: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(alert.note.isEmpty ? "Needs you" : alert.note)
                .font(.system(size: 15, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if !agents.isConnected {
                    CapsuleButton(title: "Answer from here…", height: 30) { SettingsWindowController.shared.showWindow(page: "Agents") }
                        .help("Connects Claude Code, so you can answer in the notch")
                }
                Spacer(minLength: 0)
                CapsuleButton(title: "Open", symbol: "arrow.up.forward", isMain: true, height: 30, action: open)
            }
        }
    }

    private func open() {
        Task { await agents.open(alert.sessionID) }
    }
}

// MARK: - Permission

private struct PermissionForm: View {
    let request: HelperClaudeRequest
    let sessionID: String
    let room: CGFloat
    @ObservedObject private var agents = AgentMonitor.shared
    @State private var showsAlways = false
    @State private var isReplying = false

    private var isPlan: Bool { request.plan != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(request.wish.prefix(1).uppercased() + request.wish.dropFirst())
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(2)
                if let note = request.note {
                    Text(note)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .cascade(1)

            detail.cascade(2)

            if showsAlways {
                VStack(spacing: 4) {
                    ForEach(Array(request.suggestions.enumerated()), id: \.offset) { index, suggestion in
                        ChoiceRow(title: suggestion, symbol: "checkmark.shield") { agents.allow(request, always: index) }
                    }
                }
                .transition(.blurReplace)
            }
            buttons.cascade(3)
        }
    }

    @ViewBuilder private var detail: some View {
        let room = showsAlways ? max(52, room - CGFloat(request.suggestions.count) * 34) : room
        if let plan = request.plan {
            ScrollBox(room: room + 24) { PlanText(plan: plan) }
        } else if !request.lines.isEmpty {
            ScrollBox(room: room, inset: 0) { ChangeText(file: request.file, lines: request.lines) }
        } else if !request.detail.isEmpty {
            ScrollBox(room: room) {
                Text(request.detail)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.92))
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        if isReplying {
            ReplyField(prompt: isPlan ? "What should change?" : "What should \(request.kind.name) do instead?") {
                agents.deny(request, saying: $0)
            } onCancel: {
                withAnimation(Motion.tab) { isReplying = false }
            }
            .transition(.blurReplace)
        } else {
            HStack(spacing: 8) {
                CapsuleButton(title: isPlan ? "Keep planning" : "Deny", height: 30) { agents.deny(request) }
                PanelButton(symbol: "text.bubble", label: isPlan ? "Tell Claude what to change" : "Deny, and tell \(request.kind.name) what to do instead", size: 30) {
                    withAnimation(Motion.tab) { (isReplying, showsAlways) = (true, false) }
                }
                Spacer(minLength: 0)
                if !request.isComplete {
                    Text("Too long to show here").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    CapsuleButton(title: "Open", symbol: "arrow.up.forward", isMain: true, height: 30) { Task { await agents.open(sessionID) } }
                } else {
                    if !request.suggestions.isEmpty {
                        CapsuleButton(title: "Always…", symbol: showsAlways ? "chevron.up" : "chevron.down", height: 30) {
                            withAnimation(Motion.tab) { showsAlways.toggle() }
                        }
                        .help("Shows what could be allowed from now on")
                    }
                    CapsuleButton(title: isPlan ? "Approve plan" : "Allow", isMain: true, height: 30) { agents.allow(request) }
                }
            }
            .transition(.blurReplace)
        }
    }
}

/// Grows with its content up to a limit. Says so when there's more than can be seen.
private struct ScrollBox<Content: View>: View {
    let room: CGFloat
    var inset: CGFloat = 10
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 36
    @State private var isAtEnd = true

    var body: some View {
        ScrollView(.vertical) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(inset)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("box")).maxY } action: { end in
                    let new = end <= room + 6
                    if new != isAtEnd { withAnimation(Motion.quick) { isAtEnd = new } }
                }
        }
        .coordinateSpace(.named("box"))
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, room))
        .background(.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .bottom) {
            if !isAtEnd {
                Label("Scroll to see more", systemImage: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .frame(height: 20)
                    .background(Capsule().fill(Color(white: 0.24)))
                    .padding(.bottom, 6)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
    }
}

private struct ChangeText: View {
    let file: String?
    let lines: [HelperClaudeRequest.Line]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if let file {
                Text(file.shortPath)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(line.isAdded == nil ? " " : line.isAdded == true ? "+" : "−").foregroundStyle(.white.opacity(0.5))
                    Text(line.text.isEmpty ? " " : line.text)
                        .foregroundStyle(.white.opacity(line.isAdded == nil ? 0.6 : 0.95))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11.5, design: .monospaced))
                .padding(.horizontal, 10)
                .padding(.vertical, 1)
                .background(line.isAdded == nil ? .clear : line.isAdded == true ? Color.green.opacity(0.2) : .red.opacity(0.22))
            }
        }
        .padding(.bottom, 6)
    }
}

/// Enough of Markdown for a plan: headings, lists and code.
private struct PlanText: View {
    let plan: String

    private struct Line: Identifiable {
        let id: Int
        let text: AttributedString
        let mark: String?
        let indent: CGFloat
        let isHeading: Bool
        let isCode: Bool
    }

    private var lines: [Line] {
        var isCode = false
        return plan.components(separatedBy: "\n").enumerated().compactMap { index, line in
            var text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("```") {
                isCode.toggle()
                return nil
            }
            if isCode { return Line(id: index, text: AttributedString(line), mark: nil, indent: 0, isHeading: false, isCode: true) }
            guard !text.isEmpty else { return nil }
            let indent = CGFloat(line.prefix { $0 == " " }.count) * 4
            let isHeading = text.hasPrefix("#")
            var mark: String?
            if isHeading {
                text = String(text.drop { $0 == "#" || $0 == " " })
            } else if text.hasPrefix("- ") || text.hasPrefix("* ") {
                (mark, text) = ("•", String(text.dropFirst(2)))
            } else if let number = text.range(of: #"^\d+\.\s"#, options: .regularExpression) {
                (mark, text) = (text[number].trimmingCharacters(in: .whitespaces), String(text[number.upperBound...]))
            }
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            var words = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
            // Links would leave the notch.
            words.link = nil
            return Line(id: index, text: words, mark: mark, indent: indent, isHeading: isHeading, isCode: false)
        }
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(lines) { line in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let mark = line.mark { Text(mark).foregroundStyle(.white.opacity(0.5)) }
                    Text(line.text)
                        .foregroundStyle(.white.opacity(line.isHeading ? 1 : 0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: line.isCode ? 11.5 : line.isHeading ? 13 : 12, weight: line.isHeading ? .semibold : .regular, design: line.isCode ? .monospaced : .default))
                .padding(.leading, line.indent)
                .padding(.top, line.isHeading && line.id > 0 ? 4 : 0)
            }
        }
    }
}

// MARK: - Questions

private struct QuestionForm: View {
    let request: HelperClaudeRequest
    let room: CGFloat
    @ObservedObject private var agents = AgentMonitor.shared
    @State private var index = 0
    @State private var chosen: [Int: [String]] = [:]
    @State private var written: [Int: String] = [:]
    @State private var isWriting = false
    @State private var isLeaving = false
    @State private var direction: CGFloat = 1
    @State private var height: CGFloat = 100

    private var question: HelperClaudeRequest.Question { request.questions[index] }
    private var isLast: Bool { index == request.questions.count - 1 }
    private var isAnswered: Bool { !(chosen[index] ?? []).isEmpty || written[index] != nil }
    /// One click is enough when there's only one thing to choose.
    private var isDirect: Bool { request.questions.count == 1 && !question.allowsSeveral }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .top) {
                page
                    .id(index)
                    .transition(.quickLeave(PageChange(direction: direction)))
            }
            if isWriting {
                ReplyField(prompt: "Your answer") { text in
                    written[index] = text
                    if !question.allowsSeveral { chosen[index] = nil }
                    withAnimation(Motion.tab) { isWriting = false }
                    if !question.allowsSeveral { goOn() }
                } onCancel: {
                    withAnimation(Motion.tab) { isWriting = false }
                }
                .transition(.blurReplace)
            } else if !isDirect {
                HStack(spacing: 8) {
                    if index > 0 {
                        PanelButton(symbol: "chevron.left", label: "Previous question", size: 30) { move(by: -1) }
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                    if request.questions.count > 1 {
                        Text("\(index + 1) of \(request.questions.count)")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.5))
                            .contentTransition(.numericText(value: Double(index)))
                    }
                    Spacer(minLength: 0)
                    CapsuleButton(title: isLast ? "Send" : "Next", isMain: true, height: 30) { isLast ? send() : move(by: 1) }
                        .disabled(!isAnswered)
                }
                .transition(.blurReplace)
            }
        }
        .allowsHitTesting(!isLeaving)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(question.question)
                .font(.system(size: 14, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            ScrollView(.vertical) {
                VStack(spacing: 4) {
                    ForEach(Array(question.options.enumerated()), id: \.offset) { position, option in
                        ChoiceRow(title: option.label, detail: option.description, isChosen: chosen[index]?.contains(option.label) == true,
                                  isSeveral: question.allowsSeveral) { choose(option.label) }
                            .cascade(position + 1)
                    }
                    ChoiceRow(title: written[index] ?? "Something else…", symbol: "text.bubble", isChosen: written[index] != nil) {
                        withAnimation(Motion.tab) { isWriting = true }
                    }
                    .cascade(question.options.count + 1)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(height, room))
        }
    }

    private func choose(_ label: String) {
        var labels = chosen[index] ?? []
        if question.allowsSeveral {
            if let old = labels.firstIndex(of: label) { labels.remove(at: old) } else { labels.append(label) }
        } else {
            labels = [label]
            written[index] = nil
        }
        withAnimation(Motion.quick) { chosen[index] = labels }
        if !question.allowsSeveral { goOn() }
    }

    /// Long enough to see what was chosen.
    private func goOn() {
        guard isDirect || !isLast else { return }
        isLeaving = true
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            if isDirect { send() } else { move(by: 1) }
            isLeaving = false
        }
    }

    private func move(by step: Int) {
        guard request.questions.indices.contains(index + step) else { return }
        // Set first: what leaves has to know the direction as well.
        direction = CGFloat(step)
        withAnimation(Motion.tab) { index += step }
    }

    private func send() {
        var answers: [String: String] = [:]
        for (index, question) in request.questions.enumerated() {
            // In the order Claude listed them.
            let labels = question.options.map(\.label).filter { chosen[index]?.contains($0) == true }
            answers[question.question] = (labels + [written[index]].compactMap { $0 }).joined(separator: ", ")
        }
        agents.answer(request, with: answers)
    }
}

/// The next question comes in from the side it was turned to.
private struct PageChange: Transition {
    let direction: CGFloat

    func body(content: Content, phase: TransitionPhase) -> some View {
        let distance: CGFloat = Motion.isReduced ? 0 : 44 * direction
        content
            .offset(x: phase == .willAppear ? distance : phase == .didDisappear ? -distance : 0)
            .blur(radius: phase.isIdentity ? 0 : 5)
            .opacity(phase.isIdentity ? 1 : 0)
    }
}

private struct ChoiceRow: View {
    let title: String
    var detail = ""
    var symbol: String?
    var isChosen = false
    var isSeveral = false
    let action: () -> Void
    @State private var isHovering = false

    private var mark: String { symbol ?? (isSeveral ? (isChosen ? "checkmark.square.fill" : "square") : (isChosen ? "checkmark.circle.fill" : "circle")) }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: mark)
                    .font(.system(size: 13))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(isChosen ? Color.effectiveAccent : .white.opacity(0.5))
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(3)
                    if !detail.isEmpty {
                        Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isChosen ? Color.effectiveAccent.opacity(0.28) : .white.opacity(isHovering ? 0.15 : 0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable(0.98))
        .onHover { isHovering = $0 }
        .animation(Motion.hover, value: isHovering)
        .help(detail.isEmpty ? title : detail)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

// MARK: - Writing

/// Takes the keyboard only while the user writes here, and only after a click on what leads to it.
private struct ReplyField: View {
    let prompt: String
    let onSend: (String) -> Void
    let onCancel: () -> Void
    @State private var text = ""
    @State private var window: BoringNotchSkyLightWindow?
    @FocusState private var isFocused: Bool

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack(spacing: 8) {
            TextField(prompt, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...3)
                .focused($isFocused)
                .onSubmit(send)
                .onExitCommand(perform: onCancel)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(.white.opacity(0.1)))
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(.white.opacity(isFocused ? 0.35 : 0.15)))
            PanelButton(symbol: "xmark", label: "Cancel", size: 30, action: onCancel)
            CapsuleButton(title: "Send", isMain: true, height: 30, action: send).disabled(words.isEmpty)
        }
        .background(WindowReader { found in
            window = found as? BoringNotchSkyLightWindow
            window?.takesKeyboard = true
            isFocused = true
        })
        .onAppear { AgentMonitor.shared.isTyping = true }
        .onDisappear {
            AgentMonitor.shared.isTyping = false
            window?.takesKeyboard = false
        }
    }

    private func send() {
        guard !words.isEmpty else { return }
        onSend(words)
    }
}

private struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    final class Reader: NSView {
        var onWindow: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            guard let window, let onWindow else { return }
            self.onWindow = nil
            // The field itself is in place by the next turn.
            DispatchQueue.main.async { onWindow(window) }
        }
    }

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: Reader, context: Context) {}
}
