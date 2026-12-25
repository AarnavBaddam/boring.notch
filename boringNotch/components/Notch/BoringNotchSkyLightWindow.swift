//
//  BoringNotchSkyLightWindow.swift
//  boringNotch
//
//  Created by Alexander on 2025-10-20.
//

import Cocoa
import SkyLightWindow
import Defaults
import Combine

extension SkyLightOperator {
    func undelegateWindow(_ window: NSWindow) {
        typealias F_SLSRemoveWindowsFromSpaces = @convention(c) (Int32, CFArray, CFArray) -> Int32
        
        let handler = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW)
        guard let SLSRemoveWindowsFromSpaces = unsafeBitCast(
            dlsym(handler, "SLSRemoveWindowsFromSpaces"),
            to: F_SLSRemoveWindowsFromSpaces?.self
        ) else {
            return
        }
        
        // Remove the window from the SkyLight space
        _ = SLSRemoveWindowsFromSpaces(
            connection,
            [window.windowNumber] as CFArray,
            [space] as CFArray
        )
    }
}

class BoringNotchSkyLightWindow: NSPanel {
    private var isSkyLightEnabled: Bool = false
    
    override init(
        contentRect: NSRect,
        styleMask: NSWindow.StyleMask,
        backing: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: backing,
            defer: flag
        )
        
        configureWindow()
        setupObservers()
        followPointer()
    }

    deinit {
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
        pointerTimer?.invalidate()
    }
    
    private func configureWindow() {
        isFloatingPanel = true
        isOpaque = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        backgroundColor = .clear
        isMovable = false
        level = .mainMenu + 3
        hasShadow = false
        isReleasedWhenClosed = false
        
        collectionBehavior = [
            .fullScreenAuxiliary,
            .stationary,
            .canJoinAllSpaces,
            .ignoresCycle,
        ]
        
        // Apply initial sharing type setting
        updateSharingType()
    }
    
    private func setupObservers() {
        // Listen for changes to the hideFromScreenRecording setting
        Defaults.publisher(.hideFromScreenRecording)
            .sink { [weak self] _ in
                self?.updateSharingType()
            }
            .store(in: &observers)
    }
    
    private func updateSharingType() {
        if Defaults[.hideFromScreenRecording] {
            sharingType = .none
        } else {
            sharingType = .readWrite
        }
    }
    
    func enableSkyLight() {
        if !isSkyLightEnabled {
            SkyLightOperator.shared.delegateWindow(self)
            isSkyLightEnabled = true
        }
    }
    
    func disableSkyLight() {
        if isSkyLightEnabled {
            SkyLightOperator.shared.undelegateWindow(self)
            isSkyLightEnabled = false
        }
    }
    
    private var observers: Set<AnyCancellable> = []
    
    /// On only while the user writes in the notch, so it never takes the keyboard away from the app in front.
    var takesKeyboard = false {
        didSet {
            guard takesKeyboard != oldValue else { return }
            if takesKeyboard {
                makeKey()
            } else if isKeyWindow {
                // Leaving the screen for a moment hands the keyboard back to that app.
                orderOut(nil)
                orderFrontRegardless()
            }
        }
    }

    override var canBecomeKey: Bool { takesKeyboard }
    override var canBecomeMain: Bool { false }

    // MARK: - Pointer

    private var pointerMonitor: Any?
    private var pointerTimer: Timer?
    /// Where the pointer was in the last movement that reached the notch, and when this last looked itself.
    private var heardPointer = NSPoint.zero
    private var seenPointer = NSPoint.zero

    /// Many pointer movements get lost on their way to an app in the background, at times even the last one. The notch
    /// would then never hear that the pointer came to rest on it, or beside it. So while the pointer moves around here,
    /// this looks where it really is, and tells the notch if that's news to it.
    private func followPointer() {
        pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseEntered, .mouseExited]) { [weak self] event in
            guard let self else { return event }
            heardPointer = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
            if pointerTimer == nil && isNear(heardPointer) {
                pointerTimer = .scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.lookForPointer() }
            }
            return event
        }
    }

    private func lookForPointer() {
        let pointer = NSEvent.mouseLocation, isResting = pointer.isNextTo(seenPointer)
        seenPointer = pointer
        if !pointer.isNextTo(heardPointer) {
            // Something is being dragged. That goes its own way.
            guard NSEvent.pressedMouseButtons == 0 else { return }
            heardPointer = pointer
            if let event = NSEvent.mouseEvent(
                with: .mouseMoved, location: convertPoint(fromScreen: pointer), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber, context: nil,
                eventNumber: 0, clickCount: 0, pressure: 0
            ) {
                contentView?.mouseMoved(with: event)
            }
        }
        if isResting || !isNear(pointer) {
            pointerTimer?.invalidate()
            pointerTimer = nil
        }
    }

    /// The top edge of the screen counts too.
    private func isNear(_ point: NSPoint) -> Bool { frame.insetBy(dx: -2, dy: -2).contains(point) }
}

private extension NSPoint {
    func isNextTo(_ other: NSPoint) -> Bool { abs(x - other.x) < 1 && abs(y - other.y) < 1 }
}
