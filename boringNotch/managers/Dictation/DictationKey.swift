//
//  DictationKey.swift
//  boringNotch
//
//  A key to hold while talking. Pressed twice quickly, it keeps listening until it's pressed again.
//

import AppKit
import Carbon.HIToolbox
import Defaults

enum DictationKey: String, CaseIterable, Defaults.Serializable {
    case rightOption, rightCommand, function, none

    var title: String {
        switch self {
        case .rightOption: "Right ⌥ Option"
        case .rightCommand: "Right ⌘ Command"
        case .function: "fn / Globe"
        case .none: "None"
        }
    }

    /// For the button in the notch.
    var short: String? {
        switch self {
        case .rightOption: "hold right ⌥"
        case .rightCommand: "hold right ⌘"
        case .function: "hold fn"
        case .none: nil
        }
    }

    fileprivate var code: Int? {
        switch self {
        case .rightOption: kVK_RightOption
        case .rightCommand: kVK_RightCommand
        case .function: kVK_Function
        case .none: nil
        }
    }

    fileprivate var flag: NSEvent.ModifierFlags {
        switch self {
        case .rightOption: .option
        case .rightCommand: .command
        case .function: .function
        case .none: []
        }
    }
}

@MainActor
final class DictationKeyWatcher {
    /// Long enough that typing a special character with the key doesn't start anything.
    private static let holdTime = 0.22
    private static let secondPress = 0.4

    var onBegin: () -> Void = {}
    var onFinish: () -> Void = {}
    /// The key turned out to be part of a shortcut.
    var onCancel: () -> Void = {}
    /// Whether a dictation is under way.
    var isBusy: () -> Bool = { false }

    private var monitors: [Any] = []
    private var key = DictationKey.none
    private var hold: Task<Void, Never>?
    private var isDown = false
    private var isHeld = false
    private var lastTap = Date.distantPast

    /// Has to happen again once Accessibility is allowed: what was set up before stays silent.
    func start(_ key: DictationKey) {
        stop()
        self.key = key
        guard key != .none else { return }
        let events: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) { monitors.append(monitor) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        hold?.cancel()
        (isDown, isHeld) = (false, false)
    }

    private func handle(_ event: NSEvent) {
        guard event.type == .flagsChanged else { return interrupt() }
        guard Int(event.keyCode) == key.code else { return isDown ? interrupt() : () }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
        if modifiers == key.flag {
            press()
        } else if !modifiers.contains(key.flag) {
            release()
        }
    }

    private func press() {
        guard !isDown else { return }
        isDown = true
        if isBusy() {
            lastTap = .distantPast
            return onFinish()
        }
        guard -lastTap.timeIntervalSinceNow > Self.secondPress else {
            lastTap = .distantPast
            return onBegin()
        }
        hold = Task {
            try? await Task.sleep(for: .seconds(Self.holdTime))
            guard !Task.isCancelled, isDown else { return }
            isHeld = true
            onBegin()
        }
    }

    private func release() {
        guard isDown else { return }
        hold?.cancel()
        if isHeld { onFinish() } else if !isBusy() { lastTap = .now }
        (isDown, isHeld) = (false, false)
    }

    private func interrupt() {
        guard isDown else { return }
        hold?.cancel()
        if isHeld { onCancel() }
        (isDown, isHeld, lastTap) = (false, false, .distantPast)
    }
}

/// Escape ends a dictation, and only that: the app in front doesn't get to see it.
@MainActor
final class EscapeKey {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let onPress: () -> Void

    init(onPress: @escaping () -> Void) { self.onPress = onPress }

    /// Does nothing without Accessibility.
    func start() {
        guard tap == nil else { return }
        let new = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
            callback: { _, type, event, info in
                guard type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape), let info else { return Unmanaged.passUnretained(event) }
                let key = Unmanaged<EscapeKey>.fromOpaque(info).takeUnretainedValue()
                MainActor.assumeIsolated { key.onPress() }
                return nil
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let new else { return }
        tap = new
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, new, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func stop() {
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        (tap, source) = (nil, nil)
    }
}
