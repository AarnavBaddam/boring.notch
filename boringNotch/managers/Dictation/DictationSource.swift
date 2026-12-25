//
//  DictationSource.swift
//  boringNotch
//
//  Who listens when the user dictates: the notch itself, a server of theirs, or another app.
//

import AppKit
import Defaults
import KeyboardShortcuts

extension Defaults.Keys {
    /// "notch", "server", or the ID of another dictation app.
    static let dictationSource = Key<String>("dictationSource", default: DictationSource.notch)
    /// Such as "en_US". Empty for the Mac's own language.
    static let dictationLanguage = Key<String>("dictationLanguage", default: "")
    /// Empty for the Mac's current microphone.
    static let dictationMicrophone = Key<String>("dictationMicrophone", default: "")
    static let dictationKey = Key<DictationKey>("dictationKey", default: .rightOption)
    static let dictationShowsWords = Key<Bool>("dictationShowsWords", default: true)
    static let dictationLeavesOutFillers = Key<Bool>("dictationLeavesOutFillers", default: true)
    static let dictationTidiesUp = Key<Bool>("dictationTidiesUp", default: false)
    static let dictationWords = Key<[String]>("dictationWords", default: [])
}

extension KeyboardShortcuts.Name {
    /// Starts a dictation, and ends it.
    static let dictate = Self("dictate")
    /// What another dictation app listens to. The notch only presses it.
    static let otherDictationApp = Self("otherDictationApp")
}

/// Whoever does the listening, except for OpenWhispr, which `DictationMonitor` follows itself.
@MainActor
protocol DictationProvider: AnyObject {
    /// For the moving bars.
    var level: Double? { get }
    /// "start", "stop", "cancel", and "press" for a button on a message.
    func perform(_ action: String)
    func start()
    func stop()
}

@MainActor
enum DictationSource {
    nonisolated static let notch = "notch"
    nonisolated static let server = "server"

    static var provider: DictationProvider? {
        switch Defaults[.dictationSource] {
        case notch, server: DictationEngine.shared
        case DictationMonitor.appID: nil
        default: OtherDictationApp.shared
        }
    }

    private static var running: DictationProvider?

    /// Whenever the choice, or whether there should be dictation at all, has changed.
    static func update() {
        let new = Defaults[.dictationInNotch] ? provider : nil
        if running !== new { running?.stop() }
        running = new
        new?.start()
    }
}

// MARK: - Other apps

struct DictationApp: Identifiable, Hashable {
    let id: String
    let name: String
    let url: URL
    /// Links that start and stop it. Without them the notch presses the app's own shortcut.
    var start: URL?
    var stop: URL?

    var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }

    /// Those that can be told what to do by a link.
    private static let links = [
        // https://superwhisper.com/docs/modes/switching-modes
        ("superwhisper", "record/start", "record/stop"),
        ("wispr-flow", "start-hands-free", "stop-hands-free"),
        // https://spokenly.app/docs/deeplinks
        ("spokenly", "toggle", "toggle"),
    ]

    private static let names = ["VoiceInk", "MacWhisper", "Aqua Voice", "Willow Voice", "Typeless", "Handy", "BetterDictation", "FluidVoice"]

    @MainActor static var installed: [DictationApp] {
        var all = links.compactMap { scheme, start, stop -> DictationApp? in
            guard let url = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "\(scheme)://")!), var app = DictationApp(at: url) else { return nil }
            (app.start, app.stop) = (URL(string: "\(scheme)://\(start)"), URL(string: "\(scheme)://\(stop)"))
            return app
        }
        all += names.compactMap { DictationApp(at: URL(fileURLWithPath: "/Applications/\($0).app")) }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: DictationMonitor.appID), let app = DictationApp(at: url) { all.append(app) }
        return all
    }

    init?(at url: URL) {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        self.id = id
        self.url = url
        name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    /// The one that was chosen, with its links if there are any.
    @MainActor static func with(id: String) -> DictationApp? {
        installed.first { $0.id == id } ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).flatMap(DictationApp.init(at:))
    }
}
