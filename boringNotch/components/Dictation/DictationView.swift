//
//  DictationView.swift
//  boringNotch
//
//  OpenWhispr's floating circle, drawn inside the notch.
//  Shapes, colours and timing follow OpenWhispr (MIT licence, https://github.com/OpenWhispr/openwhispr).
//

import AVFoundation
import Defaults
import SwiftUI

struct DictationView: View {
    @ObservedObject private var monitor = DictationMonitor.shared
    @ObservedObject private var accessibility = AccessibilityStatus.shared
    @State private var isExpanded = false
    @State private var showsWaveform = false
    @State private var isHovering = false

    static let height: CGFloat = 40
    private static let transcriptWidth: CGFloat = 402

    private var isRecording: Bool { monitor.phase == .recording }

    /// Without the link to OpenWhispr, only Accessibility can hide the circle and read the words.
    private var needsAccess: Bool { !monitor.isLinked && !accessibility.isGranted && monitor.phase != .idle }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The notch has room for two of them beside the words.
            ForEach(monitor.messages.suffix(2)) { message in
                MessageCard(message: message)
                    .padding(.top, message.id == monitor.messages.suffix(2).first?.id ? 6 : 0)
                    .transition(NotchReveal.transition)
            }
            if let transcript = monitor.transcript {
                LiveTranscript(text: transcript, isLive: monitor.phase != .idle, lines: monitor.messages.isEmpty ? 4 : 2)
                    .padding(.top, monitor.messages.isEmpty ? 6 : 0)
                    .transition(.opacity)
            } else if needsAccess {
                HStack {
                    Text("Allow Accessibility to see your words here and hide the dot.")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Button("Allow", action: accessibility.request)
                }
                .padding(.top, 6)
            }
            if monitor.phase != .idle || monitor.transcript != nil { controls }
        }
        .frame(width: isPanel ? Self.transcriptWidth : nil)
        .padding(.horizontal, isPanel ? 20 : 0)
        .foregroundStyle(.white)
        .onHover { inside in
            monitor.isPointerInside = inside
            withAnimation(Motion.quick) { isHovering = inside }
        }
        .onDisappear { monitor.isPointerInside = false }
    }

    private var isPanel: Bool { monitor.transcript != nil || !monitor.messages.isEmpty || needsAccess }

    private var controls: some View {
        HStack(spacing: 8) {
            if monitor.phase != .idle {
                if isRecording {
                    circle.contentShape(Rectangle()).onTapGesture { monitor.finish() }.help("Finish dictation")
                } else {
                    circle
                }
                if (isPanel || isHovering) && monitor.phase != .preparing {
                    PanelButton(symbol: "xmark", label: "Cancel dictation", size: 28, action: monitor.cancel)
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
            if let transcript = monitor.transcript {
                Spacer(minLength: 0)
                CopyButton(text: transcript)
                PanelButton(symbol: "chevron.down", label: "Hide the words", action: monitor.collapse)
            }
        }
        .frame(height: Self.height)
    }

    private var circle: some View {
        HStack(spacing: 0) {
            ZStack {
                if monitor.phase == .processing {
                    ProcessingGlow().transition(.opacity)
                }
                OpenWhisprLogo()
                    .frame(width: 22, height: 22)
                    .modifier(Pulse(isOn: monitor.phase == .preparing))
            }
            .frame(width: isExpanded ? 22 : Self.height, height: Self.height)
            DictationWaveform(isActive: isRecording)
                .opacity(showsWaveform ? 1 : 0)
                .frame(width: isExpanded ? DictationWaveform.width : 0, alignment: .leading)
                .clipped()
                .padding(.leading, isExpanded ? 6 : 0)
        }
        .task(id: isRecording) {
            guard isRecording else {
                withAnimation(.easeOut(duration: 0.15)) { showsWaveform = false }
                withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.2)) { isExpanded = false }
                return
            }
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.2)) { isExpanded = true }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.15)) { showsWaveform = true }
        }
    }
}

// MARK: - Buttons

private struct CopyButton: View {
    let text: String
    @State private var isCopied = false

    var body: some View {
        PanelButton(symbol: isCopied ? "checkmark" : "doc.on.doc", label: isCopied ? "Copied" : "Copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            withAnimation(Motion.quick) { isCopied = true }
        }
        .disabled(text.isEmpty)
        .opacity(text.isEmpty ? 0.35 : 1)
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(Motion.quick) { isCopied = false }
        }
    }
}

// MARK: - Messages

/// One of OpenWhispr's messages, with its buttons.
private struct MessageCard: View {
    let message: HelperDictation.Message
    @ObservedObject private var monitor = DictationMonitor.shared
    @State private var isHovering = false
    @State private var arrivals = 0

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: message.isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(message.isError ? .orange : Color.effectiveAccent)
                .symbolEffect(.bounce, value: arrivals)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(message.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                if !message.text.isEmpty {
                    Text(message.text)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(3)
                }
                if !message.actions.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(message.actions.enumerated()), id: \.offset) { index, action in
                            CapsuleButton(title: action, isMain: index == 0) { monitor.press(index, of: message) }
                        }
                    }
                    .padding(.top, 5)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if message.canDismiss {
                PanelButton(symbol: "xmark", label: "Close", size: 24) { monitor.dismiss(message) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(isHovering ? 0.1 : 0.07)))
        .onHover { inside in
            withAnimation(Motion.hover) { isHovering = inside }
            monitor.hover(inside, over: message)
        }
        .onAppear { if !Motion.isReduced { arrivals += 1 } }
    }
}

// MARK: - Live transcript

private struct LiveTranscript: View {
    let text: String
    let isLive: Bool
    /// As many as the notch has room for; older ones scroll away.
    let lines: CGFloat
    @State private var height = lineHeight

    private static let lineHeight: CGFloat = 26

    var body: some View {
        ScrollView(showsIndicators: false) {
            words
                .font(.system(size: 16))
                .lineSpacing(Self.lineHeight - 19)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                    withAnimation(Motion.quick) { height = new }
                }
        }
        .defaultScrollAnchor(.bottom)
        .frame(height: min(max(height, Self.lineHeight), Self.lineHeight * lines))
    }

    @ViewBuilder
    private var words: some View {
        if text.isEmpty {
            Text("Say something...").foregroundStyle(.white.opacity(0.55))
        } else if isLive {
            let (settled, newest) = Self.split(text)
            TimelineView(.periodic(from: .now, by: 2.2 / 24)) { timeline in
                Text("\(Text(settled))\(Text(newest).foregroundStyle(Self.shimmer(at: timeline.date)))")
            }
        } else {
            Text(text)
        }
    }

    /// The last six words may still change.
    private static func split(_ text: String) -> (String, String) {
        let starts = text.indices.filter { !text[$0].isWhitespace && ($0 == text.startIndex || text[text.index(before: $0)].isWhitespace) }
        guard starts.count > 6 else { return ("", text) }
        let start = starts[starts.count - 6]
        return (String(text[..<start]), String(text[start...]))
    }

    private static func shimmer(at date: Date) -> LinearGradient {
        let progress = Motion.isReduced ? 0.5 : (date.timeIntervalSinceReferenceDate / 2.2).truncatingRemainder(dividingBy: 1)
        let center = -0.6 + 2.2 * progress
        return LinearGradient(
            colors: [.white.opacity(0.62), .white, .white.opacity(0.62)],
            startPoint: UnitPoint(x: center - 0.6, y: 0.5), endPoint: UnitPoint(x: center + 0.6, y: 0.5))
    }
}

private struct OpenWhisprLogo: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 24, y: size.height / 24)
            let stroke = StrokeStyle(lineWidth: 2, lineCap: .round)
            context.stroke(Path(ellipseIn: CGRect(x: 2, y: 2, width: 20, height: 20)), with: .foreground, style: stroke)
            for (x, top, bottom) in [(8.75, 10.0, 14.0), (12, 8, 16), (15.25, 10, 14)] {
                context.stroke(Path { $0.move(to: CGPoint(x: x, y: top)); $0.addLine(to: CGPoint(x: x, y: bottom)) }, with: .foreground, style: stroke)
            }
        }
    }
}

private struct Pulse: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        content
            .phaseAnimator(isOn ? [1, 0.5] : [1]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 1) }
            .opacity(isOn ? 0.7 : 1)
    }
}

// MARK: - Processing

private struct ProcessingGlow: View {
    private let bright = Color(red: 0.22, green: 0.74, blue: 0.97)
    private let core = Color(red: 0.15, green: 0.39, blue: 0.92)
    private let deep = Color(red: 0.39, green: 0.4, blue: 0.95)
    private let head = Color(red: 0.92, green: 0.96, blue: 1)

    var body: some View {
        TimelineView(.animation(paused: Motion.isReduced)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let angle = Angle.degrees((time / 1.6).truncatingRemainder(dividingBy: 1) * 360 - 90)
            let breath = Motion.isReduced ? 1 : (1 - cos(time / 1.9 * 2 * .pi)) / 2
            ZStack {
                Circle()
                    .fill(RadialGradient(
                        stops: [.init(color: core.opacity(0.9), location: 0.45), .init(color: deep.opacity(0.7), location: 0.75), .init(color: .clear, location: 1)],
                        center: .center, startRadius: 0, endRadius: 22))
                    .padding(-4)
                    .blur(radius: 5)
                    .scaleEffect(0.96 + 0.09 * breath)
                    .opacity(0.8 * (0.55 + 0.45 * breath))
                Circle()
                    .fill(AngularGradient(
                        stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.55), .init(color: core.opacity(0.7), location: 0.82), .init(color: bright, location: 1)],
                        center: .center, angle: angle))
                    .padding(-4)
                    .blur(radius: 4)
                    .opacity(0.95)
                Circle().fill(Color(white: 0.1))
                Circle()
                    .strokeBorder(AngularGradient(
                        stops: [
                            .init(color: core.opacity(0.25), location: 0), .init(color: deep.opacity(0.55), location: 0.45), .init(color: core, location: 0.75),
                            .init(color: bright, location: 0.94), .init(color: head, location: 1),
                        ], center: .center, angle: angle), lineWidth: 2.5)
                    .padding(-2)
            }
            .frame(width: 36, height: 36)
        }
    }
}

// MARK: - Waveform

private struct DictationWaveform: View {
    static let width: CGFloat = 74
    let isActive: Bool
    @State private var trace = WaveformTrace()

    var body: some View {
        TimelineView(.animation(paused: !isActive)) { timeline in
            Canvas { context, size in
                if isActive { trace.advance(to: timeline.date, level: DictationMonitor.shared.level) }
                for (index, bar) in trace.bars.enumerated() {
                    let rect = CGRect(x: CGFloat(index) * WaveformTrace.pitch - trace.offset, y: (size.height - bar.height) / 2, width: 2, height: bar.height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .style(.foreground.opacity(bar.opacity)))
                }
            }
        }
        .frame(width: Self.width, height: 24)
        .mask(LinearGradient(
            stops: [.init(color: .clear, location: 0), .init(color: .black, location: 8 / Self.width), .init(color: .black, location: 1 - 6 / Self.width), .init(color: .clear, location: 1)],
            startPoint: .leading, endPoint: .trailing))
        .onChange(of: isActive, initial: true) {
            if isActive { trace.reset() }
        }
    }
}

/// Bars enter on the right and drift left, one every 4 points, each as tall as the loudest moment since the last.
@MainActor
final class WaveformTrace {
    struct Bar {
        var height: CGFloat
        var opacity: Double
    }

    static let pitch: CGFloat = 4
    private static let speed: CGFloat = 30
    private static let quiet = Bar(height: 2, opacity: 0.42)

    private(set) var bars: [Bar] = []
    private(set) var offset: CGFloat = 0
    private var scale = LoudnessScale()
    private var loudest: Double?
    private var last: Date?
    private var hasNewest = false

    init() { reset() }

    func reset() {
        bars = Array(repeating: Bar(height: 2, opacity: 0.24), count: 20)
        offset = 1.9
        scale = LoudnessScale()
        (loudest, last, hasNewest) = (nil, nil, false)
    }

    func advance(to date: Date, level: Double?) {
        let elapsed = last.map { min(0.25, max(0, date.timeIntervalSince($0))) } ?? 1 / 60
        last = date
        if let level { loudest = max(loudest ?? level, level) }
        offset += Self.speed * elapsed
        if !hasNewest, offset >= 2 {
            bars[19] = next()
            hasNewest = true
        }
        while offset >= Self.pitch {
            offset -= Self.pitch
            if !hasNewest { bars[19] = next() }
            bars.removeFirst()
            bars.append(Self.quiet)
            hasNewest = offset >= 2
            if hasNewest { bars[19] = next() }
        }
    }

    private func next() -> Bar {
        defer { loudest = nil }
        let loudness = scale.next(loudest, elapsed: Double(Self.pitch / Self.speed))
        return Bar(height: 2 + 20 * loudness, opacity: loudness <= 0.01 ? 0.42 : 0.42 + min(1, loudness * 1.5) * 0.48)
    }
}

/// Fits the bars to the microphone: follows the room's background noise and the speaker's recent peak.
struct LoudnessScale {
    private var noise = 0.0018
    private var peak = 0.012

    mutating func next(_ level: Double?, elapsed: Double) -> Double {
        let fade = exp(-elapsed / 3.2)
        guard let level, level > 0 else {
            peak = max(0.012, peak * fade)
            return 0
        }
        if level < noise {
            noise = max(0.0018, noise + (level - noise) * (1 - exp(-elapsed / 0.18)))
        } else if level < min(0.007, noise * 2.2) {
            noise = min(0.007, noise + (level - noise) * (1 - exp(-elapsed / 2.2)))
        }
        peak = max(0.012, peak * fade, level - noise)
        return pow(min(1, max(0, level - noise) / peak), 0.68)
    }
}

// MARK: - Settings

struct DictationSettings: View {
    @ObservedObject private var monitor = DictationMonitor.shared
    @Default(.dictationInNotch) private var isOn
    @Default(.hideDictationCircle) private var hidesCircle

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .dictationInNotch) { Text("Show OpenWhispr in the notch") }
                Defaults.Toggle(key: .hideDictationCircle) { Text("Hide OpenWhispr's own circle") }
                    .disabled(!isOn)
            } footer: {
                Text("While you dictate, the notch grows and shows everything OpenWhispr's circle shows: your words, the moving bars and its messages. The microphone button in the notch starts a dictation. Right-click it for OpenWhispr's assistant and meeting recording.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Section(header: Text("Access")) {
                if !isOn {
                    ConnectionRow(state: .off, title: "OpenWhispr", detail: "Turned off.") { EmptyView() }
                } else if !monitor.isRunning {
                    ConnectionRow(state: .off, title: "OpenWhispr", detail: "OpenWhispr isn't open.") { EmptyView() }
                } else if monitor.isLinked {
                    ConnectionRow(state: .on, title: "OpenWhispr", detail: hidesCircle ? "Connected. Its circle is hidden." : "Connected.") { EmptyView() }
                } else if monitor.isReachable {
                    ConnectionRow(state: .busy, title: "OpenWhispr", detail: "Connecting…") { EmptyView() }
                } else {
                    ConnectionRow(state: .warning, title: "OpenWhispr", detail: "It's open but not answering. Restarting OpenWhispr usually helps.") { EmptyView() }
                }
                // Only needed while OpenWhispr can't say for itself.
                if isOn && monitor.isReachable && !monitor.isLinked {
                    fallback
                }
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Dictation")
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in monitor.checkMicrophone() }
    }

    @ViewBuilder private var fallback: some View {
        if monitor.microphoneAccess == .authorized {
            ConnectionRow(state: .on, title: "Microphone", detail: "Used only for the moving bars. Nothing is recorded.") { EmptyView() }
        } else {
            ConnectionRow(state: .warning, title: "Microphone", detail: "Without it the bars stay flat while you talk. Nothing is recorded.") {
                Button("Allow") {
                    if monitor.microphoneAccess == .notDetermined {
                        monitor.requestMicrophone()
                    } else {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                    }
                }
            }
        }
        if hidesCircle { AccessibilityRow(purpose: "Needed to hide OpenWhispr's circle.") }
    }
}
