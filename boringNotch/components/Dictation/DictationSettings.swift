//
//  DictationSettings.swift
//  boringNotch
//
//  Settings > Dictation: who listens, how it's started, and what becomes of the words.
//

import AVFoundation
import Defaults
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

struct DictationSettings: View {
    @ObservedObject private var monitor = DictationMonitor.shared
    @Default(.dictationInNotch) private var isOn
    @Default(.dictationSource) private var source
    @State private var apps = DictationApp.installed

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .dictationInNotch) { Text("Dictate with the notch") }
                Picker("Who listens", selection: $source) {
                    Label("The notch", systemImage: "waveform").tag(DictationSource.notch)
                    if !apps.isEmpty {
                        Section("On this Mac") {
                            ForEach(apps) { app in Text(app.name).tag(app.id) }
                        }
                    }
                    Section {
                        Text("My own server").tag(DictationSource.server)
                    }
                }
                .disabled(!isOn)
                HStack {
                    Text("Use another dictation app")
                    Spacer()
                    Button("Choose…", action: chooseApp)
                }
                .disabled(!isOn)
            } footer: {
                Text(explanation).font(.caption).foregroundColor(.secondary)
            }
            if isOn {
                switch source {
                case DictationSource.notch: NotchDictationSections()
                case DictationSource.server:
                    ServerSections()
                    NotchDictationSections(isServer: true)
                case DictationMonitor.appID: OpenWhisprSections()
                default: OtherAppSection(id: source).id(source)
                }
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Dictation")
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            monitor.checkMicrophone()
            refreshApps()
        }
        .onAppear(perform: refreshApps)
    }

    private var explanation: String {
        switch source {
        case DictationSource.notch: "Speak, and the text appears where your cursor is, in any app. The recogniser is part of macOS and runs on this Mac: nothing you say is recorded or sent anywhere."
        case DictationSource.server: "The notch records while you speak and sends it to your server for the words."
        case DictationMonitor.appID: "OpenWhispr listens, and the notch shows what its circle shows."
        default: "The notch starts and stops the app, and shows the moving bars while it listens."
        }
    }

    private func refreshApps() {
        apps = DictationApp.installed
        if let chosen = DictationApp.with(id: source), !apps.contains(where: { $0.id == chosen.id }) { apps.append(chosen) }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Use"
        guard panel.runModal() == .OK, let url = panel.url, let app = DictationApp(at: url) else { return }
        if !apps.contains(where: { $0.id == app.id }) { apps.append(app) }
        source = app.id
    }
}

// MARK: - The notch listens

private struct NotchDictationSections: View {
    var isServer = false
    @ObservedObject private var monitor = DictationMonitor.shared
    @Default(.dictationKey) private var key
    @Default(.dictationMicrophone) private var microphone

    var body: some View {
        Section {
            Picker("Hold to talk", selection: $key) {
                ForEach(DictationKey.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            KeyboardShortcuts.Recorder("Start and stop with", name: .dictate)
        } header: {
            Text("Starting")
        } footer: {
            Text(key == .none ? "The microphone button in the notch works as well. Esc cancels."
                 : "Hold the key while you talk, or press it twice quickly to keep going until you press it again. The microphone button in the notch works as well. Esc cancels.")
                .font(.caption).foregroundColor(.secondary)
        }
        Section(header: Text("Listening")) {
            LanguagePicker(isServer: isServer)
            Picker("Microphone", selection: $microphone) {
                Text("The Mac's current one").tag("")
                ForEach(DictationMicrophone.all, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
            }
            if !isServer { Defaults.Toggle(key: .dictationShowsWords) { Text("Show my words while I talk") } }
        }
        Section {
            Defaults.Toggle(key: .dictationLeavesOutFillers) { Text("Leave out “um” and “uh”") }
            Defaults.Toggle(key: .dictationTidiesUp) { Text("Tidy up what I said with Apple Intelligence") }
                .disabled(LocalModel.status != .ready)
            OwnWords()
        } header: {
            Text("The text")
        } footer: {
            Text(LocalModel.status.hint.map { "Tidying up: \($0)" } ?? "Tidying up fixes slips and false starts, also on this Mac. It takes a second longer.")
                .font(.caption).foregroundColor(.secondary)
        }
        Section(header: Text("Access")) {
            if monitor.microphoneAccess == .authorized {
                ConnectionRow(state: .on, title: "Microphone", detail: "Only on while you dictate.") { EmptyView() }
            } else {
                ConnectionRow(state: .warning, title: "Microphone", detail: "The notch needs it to hear you.") {
                    Button("Allow") {
                        if monitor.microphoneAccess == .notDetermined {
                            monitor.requestMicrophone()
                        } else {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                        }
                    }
                }
            }
            AccessibilityRow(purpose: "Needed for the key you hold, and to type the text for you. Without it, the text is copied.")
        }
    }
}

private struct LanguagePicker: View {
    let isServer: Bool
    @Default(.dictationLanguage) private var language
    @State private var languages: [Locale] = []

    var body: some View {
        Picker("Language", selection: $language) {
            Text("The Mac's language").tag("")
            ForEach(languages, id: \.identifier) { locale in
                Text(Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier).tag(locale.identifier)
            }
        }
        .task {
            guard #available(macOS 26, *), languages.isEmpty else { return }
            let all = await SpeechLanguages.all()
            languages = all.sorted { (Locale.current.localizedString(forIdentifier: $0.identifier) ?? "") < (Locale.current.localizedString(forIdentifier: $1.identifier) ?? "") }
        }
    }
}

/// Names and terms the recogniser can't know how to spell.
private struct OwnWords: View {
    @Default(.dictationWords) private var words
    @State private var new = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("My words")
                TextField("", text: $new, prompt: Text("A name or term, spelled your way"))
                    .onSubmit(add)
                Button("Add", action: add).disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !words.isEmpty {
                WordCloud(words: words) { word in words.removeAll { $0 == word } }
            }
        }
    }

    private func add() {
        let word = new.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return }
        words.removeAll { $0.caseInsensitiveCompare(word) == .orderedSame }
        words.append(word)
        new = ""
    }
}

private struct WordCloud: View {
    let words: [String]
    let onRemove: (String) -> Void

    var body: some View {
        FlowRows(spacing: 6) {
            ForEach(words, id: \.self) { word in
                HStack(spacing: 4) {
                    Text(word)
                    Button { onRemove(word) } label: { Image(systemName: "xmark").imageScale(.small) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Remove \(word)")
                }
                .font(.callout)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Capsule().fill(.quaternary))
            }
        }
    }
}

/// Puts views one after the other and starts a new row when one is full.
struct FlowRows: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // Without a width it asks for little: it can always use more rows.
        let width = proposal.width ?? 200, rows = place(subviews, width: width)
        return CGSize(width: width.isFinite ? width : rows.map(\.maxX).max() ?? 0, height: rows.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, place(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { (x, y, height) = (0, y + height + spacing, 0) }
            defer { (x, height) = (x + size.width + spacing, max(height, size.height)) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}

// MARK: - A server

private struct ServerSections: View {
    @State private var server = DictationServer.load()
    @State private var state: (ConnectionRow<Button<Text>>.State, String)?

    var body: some View {
        Section {
            TextField("Address", text: $server.address, prompt: Text("localhost:8080"))
            TextField("Model", text: $server.model, prompt: Text("whisper-1"))
            SecureField("Key", text: $server.key, prompt: Text("Only if it needs one"))
            ConnectionRow(state: state?.0 ?? .off, title: "Connection", detail: state?.1 ?? server.url?.absoluteString ?? "Enter its address first.") {
                Button("Test") { Task { await test() } }
            }
            .disabled(server.url == nil)
        } header: {
            Text("My server")
        } footer: {
            Text(server.url == nil || server.isNearby
                 ? "Works with whisper.cpp, Speaches, LocalAI, and every service with OpenAI's transcription interface."
                 : "What you say is sent to \(server.url?.host() ?? "this address"). Its owner's rules apply to it there.")
                .font(.caption).foregroundColor(.secondary)
        }
        .onChange(of: server) {
            server.save()
            state = nil
        }
    }

    /// Half a second of silence is enough to see whether it answers.
    private func test() async {
        state = (.busy, "Asking it…")
        do {
            _ = try await server.words(in: Data(count: 16_000), language: "")
            state = (.on, "It answers.")
        } catch {
            state = (.warning, error.localizedDescription)
        }
    }
}

// MARK: - Another app

private struct OtherAppSection: View {
    let id: String
    @ObservedObject private var monitor = DictationMonitor.shared
    @State private var app: DictationApp?

    var body: some View {
        Section {
            if let app {
                HStack(spacing: 10) {
                    Image(nsImage: app.icon).resizable().frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name)
                        Text(NSRunningApplication.runningApplications(withBundleIdentifier: app.id).isEmpty ? "It isn't open. The notch follows it once it is." : "Connected.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open") { NSWorkspace.shared.openApplication(at: app.url, configuration: .init()) }
                }
                if app.start == nil {
                    KeyboardShortcuts.Recorder("Its shortcut", name: .otherDictationApp)
                }
            } else {
                ConnectionRow(state: .warning, title: "Not found", detail: "This app isn't on the Mac any more. Choose another one.") { EmptyView() }
            }
            if monitor.microphoneAccess != .authorized {
                ConnectionRow(state: .off, title: "Microphone", detail: "Only for the moving bars. Without it they stay flat.") {
                    Button("Allow", action: monitor.requestMicrophone)
                }
            }
        } footer: {
            if let app {
                Text(app.start == nil
                     ? "Record the shortcut that starts and stops \(app.name). The microphone button in the notch presses it for you, which needs Accessibility."
                     : "The microphone button in the notch starts and stops \(app.name). Its own shortcuts keep working, and the notch shows when it listens.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .onAppear { app = DictationApp.with(id: id) }
    }
}
