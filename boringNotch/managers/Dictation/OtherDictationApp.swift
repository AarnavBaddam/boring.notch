//
//  OtherDictationApp.swift
//  boringNotch
//
//  Wispr Flow, superwhisper or whichever app the user dictates with. The notch starts and stops it, and shows when it listens:
//  macOS says which programs have the microphone open.
//

import AppKit
import CoreAudio
import Defaults
import KeyboardShortcuts

@MainActor
final class OtherDictationApp: DictationProvider {
    static let shared = OtherDictationApp()

    private(set) var app: DictationApp?
    private let microphone = MicrophoneLevel()
    private var loop: Task<Void, Never>?
    private var isListening = false

    var level: Double? { microphone.level }

    func start() {
        let new = DictationApp.with(id: Defaults[.dictationSource])
        guard new != app || loop == nil else { return }
        stop()
        app = new
        guard let new else { return }
        loop = Task { await follow(new.id) }
    }

    func stop() {
        loop?.cancel()
        (loop, app) = (nil, nil)
        change(to: false)
    }

    func perform(_ action: String) {
        guard let app else { return }
        switch action {
        case "start": send(app.start, to: app)
        case "stop", "cancel": send(app.stop, to: app)
        default: break
        }
    }

    private func send(_ link: URL?, to app: DictationApp) {
        if let link {
            let options = NSWorkspace.OpenConfiguration()
            // The words have to land in the app the user is in.
            options.activates = false
            NSWorkspace.shared.open([link], withApplicationAt: app.url, configuration: options)
        } else if let shortcut = KeyboardShortcuts.getShortcut(for: .otherDictationApp) {
            Task { await XPCHelperClient.shared.pressKeys(shortcut.carbonKeyCode, modifiers: UInt64(shortcut.modifiers.rawValue)) }
        } else {
            SettingsWindowController.shared.showWindow(page: "Dictation")
        }
    }

    // MARK: - Whether it listens

    private func follow(_ id: String) async {
        while !Task.isCancelled {
            let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
            if isRunning || isListening { change(to: isRunning && MicrophoneUse.isListening(id)) }
            try? await Task.sleep(for: .milliseconds(isListening ? 120 : isRunning ? 250 : 2000))
        }
    }

    private func change(to new: Bool) {
        guard new != isListening else { return }
        isListening = new
        if new {
            microphone.start()
            DictationMonitor.shared.show(.recording, transcript: nil)
        } else {
            microphone.stop()
            DictationMonitor.shared.show(.idle, transcript: nil)
        }
    }
}

/// Which programs have the microphone open.
enum MicrophoneUse {
    /// - Parameter id: Of the app. Its helpers count as well: in many apps one of them does the recording.
    static func isListening(_ id: String) -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        return objects(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).contains { process in
            let name = text(process, kAudioProcessPropertyBundleID)
            return (name == id || name.hasPrefix(id + ".")) && number(process, kAudioProcessPropertyIsRunningInput) == 1
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var address = address(selector), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &list) == noErr ? list : []
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var address = address(selector), size = UInt32(MemoryLayout<UInt32>.size), value: UInt32 = 0
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : 0
    }

    private static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String {
        var address = address(selector), size = UInt32(MemoryLayout<CFString?>.size), value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return "" }
        return value?.takeRetainedValue() as String? ?? ""
    }
}
