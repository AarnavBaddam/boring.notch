//
//  BoringNotchXPCHelper.swift
//  BoringNotchXPCHelper
//
//  Created by Alexander on 2025-11-16.
//

import Foundation
import ApplicationServices
import IOKit
import CoreGraphics

class BoringNotchXPCHelper: NSObject, BoringNotchXPCHelperProtocol {
    
    @objc func isAccessibilityAuthorized(with reply: @escaping (Bool) -> Void) {
        reply(AXIsProcessTrusted())
    }

    @objc func requestAccessibilityAuthorization() {
        let options: CFDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    @objc func ensureAccessibilityAuthorization(_ promptIfNeeded: Bool, with reply: @escaping (Bool) -> Void) {
        if AXIsProcessTrusted() {
            reply(true)
            return
        }

        if promptIfNeeded {
            let options: CFDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            reply(AXIsProcessTrusted())
        }
    }
    
    private class KeyboardBrightnessClient {
        private static let keyboardID: UInt64 = 1
        private var clientInstance: NSObject?
        private let getSelector = NSSelectorFromString("brightnessForKeyboard:")
        private let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

        init() {
            var loaded = false
            let bundlePaths = [
                "/System/Library/PrivateFrameworks/CoreBrightness.framework",
                "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
            ]
            for path in bundlePaths where !loaded {
                if let bundle = Bundle(path: path) {
                    loaded = bundle.load()
                }
            }
            if loaded, let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type {
                clientInstance = cls.init()
            }
        }

        var isAvailable: Bool { clientInstance != nil }

        func currentBrightness() -> Float? {
            guard let clientInstance,
                  let fn: BrightnessGetter = methodIMP(on: clientInstance, selector: getSelector, as: BrightnessGetter.self)
            else { return nil }
            return fn(clientInstance, getSelector, Self.keyboardID)
        }

        func setBrightness(_ value: Float) -> Bool {
            guard let clientInstance,
                  let fn: BrightnessSetter = methodIMP(on: clientInstance, selector: setSelector, as: BrightnessSetter.self)
            else { return false }
            return fn(clientInstance, setSelector, value, Self.keyboardID).boolValue
        }

        private typealias BrightnessGetter = @convention(c) (NSObject, Selector, UInt64) -> Float
        private typealias BrightnessSetter = @convention(c) (NSObject, Selector, Float, UInt64) -> ObjCBool

        private func methodIMP<T>(on object: NSObject, selector: Selector, as type: T.Type) -> T? {
            guard let cls = object_getClass(object),
                  let method = class_getInstanceMethod(cls, selector)
            else { return nil }
            let imp = method_getImplementation(method)
            return unsafeBitCast(imp, to: type)
        }
    }

    private static let keyboardClient = KeyboardBrightnessClient()

    @objc func isKeyboardBrightnessAvailable(with reply: @escaping (Bool) -> Void) {
        reply(Self.keyboardClient.isAvailable)
    }

    @objc func currentKeyboardBrightness(with reply: @escaping (NSNumber?) -> Void) {
        reply(Self.keyboardClient.currentBrightness().map { NSNumber(value: $0) })
    }

    @objc func setKeyboardBrightness(_ value: Float, with reply: @escaping (Bool) -> Void) {
        reply(Self.keyboardClient.setBrightness(value))
    }
    // MARK: - Screen Brightness (moved from client app into helper)

    @objc func isScreenBrightnessAvailable(with reply: @escaping (Bool) -> Void) {
        var b: Float = 0
        reply(displayServicesGetBrightness(displayID: CGMainDisplayID(), out: &b) || ioServiceFor(displayID: CGMainDisplayID()) != nil)
    }

    @objc func currentScreenBrightness(with reply: @escaping (NSNumber?) -> Void) {
        var b: Float = 0
        if displayServicesGetBrightness(displayID: CGMainDisplayID(), out: &b) {
            reply(NSNumber(value: b))
            return
        }
        if let io = ioServiceFor(displayID: CGMainDisplayID()) {
            var level: Float = 0
            if IODisplayGetFloatParameter(io, 0, kIODisplayBrightnessKey as CFString, &level) == kIOReturnSuccess {
                IOObjectRelease(io)
                reply(NSNumber(value: level))
                return
            }
            IOObjectRelease(io)
        }
        reply(nil)
    }

    @objc func setScreenBrightness(_ value: Float, with reply: @escaping (Bool) -> Void) {
        let clamped = max(0, min(1, value))
        if displayServicesSetBrightness(displayID: CGMainDisplayID(), value: clamped) {
            reply(true)
            return
        }
        if let io = ioServiceFor(displayID: CGMainDisplayID()) {
            let ok = IODisplaySetFloatParameter(io, 0, kIODisplayBrightnessKey as CFString, clamped) == kIOReturnSuccess
            IOObjectRelease(io)
            reply(ok)
            return
        }
        reply(false)
    }

    // MARK: - External Display Brightness

    @objc func externalDisplayBrightness(_ displayID: UInt32, with reply: @escaping (NSNumber?) -> Void) {
        ExternalDisplayBrightness.shared.read(displayID) { reply($0.map { NSNumber(value: $0) }) }
    }

    @objc func setExternalDisplayBrightness(_ value: Float, displayID: UInt32, with reply: @escaping (Bool) -> Void) {
        ExternalDisplayBrightness.shared.write(value, to: displayID, reply: reply)
    }

    // MARK: - Dictation

    @objc func dictation(hidingCircle: Bool, with reply: @escaping (Data?) -> Void) {
        OpenWhisprLink.shared.state { state in
            guard let state else {
                OpenWhisprCircle.shared.setHidden(false)
                return reply(nil)
            }
            OpenWhisprPage.shared.update(hidden: hidingCircle) { linked in
                if let linked {
                    // Invisible already, so its window can stay where OpenWhispr puts it.
                    OpenWhisprCircle.shared.setHidden(false)
                    let dictation = HelperDictation(state: state, transcript: linked.page.words, label: linked.page.label,
                                                    messages: linked.page.messages, level: linked.level, isLinked: true)
                    return reply(try? JSONEncoder().encode(dictation))
                }
                OpenWhisprCircle.shared.update(isDictating: state != "idle", hidden: hidingCircle) { transcript in
                    reply(try? JSONEncoder().encode(HelperDictation(state: state, transcript: transcript)))
                }
            }
        }
    }

    @objc func performDictationAction(_ action: String, message: Int, button: Int) {
        switch action {
        case "start", "stop", "cancel": OpenWhisprLink.shared.send(action)
        case "collapse":
            OpenWhisprPage.shared.perform(action, message: message, button: button) { OpenWhisprCircle.shared.collapseTranscript() }
        default: OpenWhisprPage.shared.perform(action, message: message, button: button)
        }
    }

    @objc func showDictationCircle(with reply: @escaping () -> Void) {
        OpenWhisprPage.shared.show { OpenWhisprCircle.shared.setHidden(false, done: reply) }
    }

    // MARK: - Typing and the lid

    @objc func insertText(_ text: String, with reply: @escaping (Bool) -> Void) {
        TextInsertion.insert(text, reply: reply)
    }

    @objc func pressKeys(_ key: Int, modifiers: UInt64, with reply: @escaping (Bool) -> Void) {
        reply(TextInsertion.press(CGKeyCode(key), CGEventFlags(rawValue: modifiers)))
    }

    @objc func setLidSleepAllowed(_ isAllowed: Bool, with reply: @escaping (Bool) -> Void) {
        LidSleep.shared.set(allowed: isAllowed, reply: reply)
    }

    // MARK: - Claude Code

    @objc func claudeRequests(after version: Int, with reply: @escaping (Data?) -> Void) {
        ClaudeRequests.shared.changes(after: version) { reply(try? JSONEncoder().encode($0)) }
    }

    @objc func answerClaudeRequest(_ id: String, with answer: Data, reply: @escaping (Bool) -> Void) {
        guard let answer = try? JSONDecoder().decode(HelperClaudeAnswer.self, from: answer) else { return reply(false) }
        ClaudeRequests.shared.answer(id, answer, reply: reply)
    }

    @objc func stopClaudeRequests() {
        ClaudeRequests.shared.stop()
    }

    @objc func claudeFolders(with reply: @escaping (Data?) -> Void) {
        reply(try? JSONEncoder().encode(AgentSessions.folders))
    }

    @objc func connectClaude(_ folder: String, isOn: Bool, with reply: @escaping (String?) -> Void) {
        reply(AgentSessions.connect(folder, isOn: isOn))
    }

    @objc func claudeSessions(withActivity: Bool, with reply: @escaping (Data?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { reply(try? JSONEncoder().encode(AgentSessions.list(withActivity: withActivity))) }
    }

    @objc func openClaudeSession(_ id: String, with reply: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { reply(AgentSessions.open(id)) }
    }

    @objc func agentLimits(with reply: @escaping (Data?) -> Void) {
        AgentLimits.read { reply(try? JSONEncoder().encode($0)) }
    }

    // MARK: - Spotify
    
    @objc func spotifyPlaylists(with reply: @escaping (Data?) -> Void) {
        reply(SpotifyAppLibrary.playlists().flatMap { try? JSONEncoder().encode($0) })
    }
    
    // MARK: - Windows of other apps

    @objc func appWindows(_ pids: [NSNumber], with reply: @escaping (Data?) -> Void) {
        guard AXIsProcessTrusted() else { return reply(nil) }
        reply(try? JSONEncoder().encode(WindowAccess.windows(of: pids.map(\.int32Value))))
    }

    @objc func performWindowAction(_ action: String, windowID: UInt32, pid: Int32, with reply: @escaping (Bool) -> Void) {
        reply(WindowAccess.perform(action, windowID: windowID, pid: pid))
    }

    @objc func dockItem(atX x: Double, y: Double, with reply: @escaping (Data?) -> Void) {
        reply(WindowAccess.dockItem(at: CGPoint(x: x, y: y)).flatMap { try? JSONEncoder().encode($0) })
    }

    @objc func appSwitcherSelection(with reply: @escaping (Data?) -> Void) {
        reply(WindowAccess.appSwitcherSelection().flatMap { try? JSONEncoder().encode($0) })
    }

    // MARK: - Private helpers for DisplayServices / IOKit access
    private func displayServicesGetBrightness(displayID: CGDirectDisplayID, out: inout Float) -> Bool {
        guard let sym = dlsym(DisplayServicesHandle.handle, "DisplayServicesGetBrightness") else { return false }
        typealias Fn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        var tmp: Float = 0
        let r = fn(displayID, &tmp)
        if r == 0 { out = tmp; return true }
        return false
    }

    private func displayServicesSetBrightness(displayID: CGDirectDisplayID, value: Float) -> Bool {
        guard let sym = dlsym(DisplayServicesHandle.handle, "DisplayServicesSetBrightness") else { return false }
        typealias Fn = @convention(c) (CGDirectDisplayID, Float) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        return fn(displayID, value) == 0
    }

    private func ioServiceFor(displayID: CGDirectDisplayID) -> io_service_t? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iterator) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            let info = IODisplayCreateInfoDictionary(service, 0).takeRetainedValue() as NSDictionary
            if let vendorID = info[kDisplayVendorID] as? UInt32,
               let productID = info[kDisplayProductID] as? UInt32,
               vendorID == CGDisplayVendorNumber(displayID),
               productID == CGDisplayModelNumber(displayID) {
                return service
            }
            IOObjectRelease(service)
        }
        return nil
    }

    // MARK: - Helper handle for private framework
    private enum DisplayServicesHandle {
        static let handle: UnsafeMutableRawPointer? = {
            let paths = [
                "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                "/System/Library/PrivateFrameworks/DisplayServices.framework/Versions/Current/DisplayServices"
            ]
            for p in paths {
                if let h = dlopen(p, RTLD_LAZY) { return h }
            }
            return nil
        }()
    }
}
