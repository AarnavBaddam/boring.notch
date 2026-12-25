//
//  OpenWhisprLink.swift
//  Follows dictation in the OpenWhispr app, and keeps its floating circle out of sight while the notch shows it instead.
//
//  OpenWhispr runs a service on this Mac for its own command line tool. Its address and key are in a file only the
//  user can read; the key stays inside this helper.
//

import AppKit
import ApplicationServices

final class OpenWhisprLink {
    static let shared = OpenWhisprLink()

    private struct Service: Decodable {
        let port: Int
        let token: String
    }

    private struct Status: Decodable {
        struct Body: Decodable { let state: String }
        let data: Body
    }

    private let queue = DispatchQueue(label: "OpenWhisprLink")
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 1
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }()
    private var service: Service?

    /// "idle", "preparing", "recording" or "processing"; nil when OpenWhispr can't be reached.
    func state(_ reply: @escaping (String?) -> Void) {
        queue.async { self.ask(mayReload: true, reply) }
    }

    func send(_ command: String) {
        queue.async {
            guard let request = self.request("POST", command) else { return }
            self.session.dataTask(with: request).resume()
        }
    }

    private func request(_ method: String, _ command: String) -> URLRequest? {
        guard let service, let url = URL(string: "http://127.0.0.1:\(service.port)/v1/dictation/\(command)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(service.token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func ask(mayReload: Bool, _ reply: @escaping (String?) -> Void) {
        if service == nil {
            let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".openwhispr/cli-bridge.json")
            service = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Service.self, from: $0) }
        }
        guard let request = request("GET", "status") else { return reply(nil) }
        session.dataTask(with: request) { data, response, _ in
            self.queue.async {
                if (response as? HTTPURLResponse)?.statusCode == 200, let data,
                   let status = try? JSONDecoder().decode(Status.self, from: data) {
                    return reply(status.data.state)
                }
                // OpenWhispr picks a new key each time it starts.
                self.service = nil
                if mayReload { self.ask(mayReload: false, reply) } else { reply(nil) }
            }
        }.resume()
    }
}

/// macOS keeps a corner of every window on screen. The circle sits at the bottom of a larger see-through window, so
/// in the lowest corner of the screen only an empty part of that window is left.
final class OpenWhisprCircle {
    static let shared = OpenWhisprCircle()

    private static let bundleID = "com.gizmolabs.openwhispr"
    private static let windowTitle = "Voice Recorder"
    private static let circleWindowSize = CGSize(width: 230, height: 140)

    private var runLoop: CFRunLoop!
    private var pid: pid_t = 0
    private var window: AXUIElement?
    private var observer: AXObserver?
    private var isWatching = false
    private var isHidden = false
    private var isDictating = false
    private var hasTranscript = false
    private var parked: CGPoint?
    /// Where OpenWhispr put the circle.
    private var home: CGRect?
    private var recentMoves: [Date] = []

    private init() {
        let isReady = DispatchSemaphore(value: 0)
        let thread = Thread {
            self.runLoop = CFRunLoopGetCurrent()
            RunLoop.current.add(NSMachPort(), forMode: .default)
            isReady.signal()
            while true { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        thread.name = "OpenWhisprCircle"
        thread.start()
        isReady.wait()
    }

    /// Replies with the live transcript, or nil when it isn't open.
    func update(isDictating: Bool, hidden: Bool, reply: @escaping (String?) -> Void) {
        perform {
            self.isDictating = isDictating
            let transcript = self.readTranscript()
            self.hasTranscript = transcript != nil
            self.apply(hidden: hidden)
            reply(transcript)
        }
    }

    func setHidden(_ hidden: Bool, done: (() -> Void)? = nil) {
        perform {
            self.apply(hidden: hidden)
            done?()
        }
    }

    func collapseTranscript() {
        perform {
            guard let window = self.findWindow(), let panel = OpenWhisprTranscript.panel(in: window) else { return }
            OpenWhisprTranscript.collapse(panel)
        }
    }

    private func perform(_ work: @escaping () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, work)
        CFRunLoopWakeUp(runLoop)
    }

    private func apply(hidden: Bool) {
        if hidden {
            isHidden = true
            place()
        } else if isHidden {
            isHidden = false
            bringBack()
        }
    }

    private func isCircle(_ frame: CGRect) -> Bool {
        frame.width <= Self.circleWindowSize.width && frame.height <= Self.circleWindowSize.height
    }

    /// Pass the window when it is already known: every question to OpenWhispr is time the circle is on screen.
    private func place(_ known: AXUIElement? = nil) {
        guard isHidden, let window = known ?? findWindow(), let frame = window.frame else { return }
        // The window grows for the live transcript, which the notch shows, and for messages and menus, which it doesn't.
        guard isCircle(frame) || isDictating || hasTranscript else { return bringBack() }
        if let parked, isClose(frame.origin, parked) { return }
        if isCircle(frame) { home = Self.home(for: frame) }
        guard mayMove(), let corner = Self.corner(for: frame) else { return }
        window.setPosition(corner)
        parked = window.frame?.origin
    }

    private func bringBack() {
        guard let window, let home, let place = parked, let frame = window.frame else { return }
        parked = nil
        guard isClose(frame.origin, place) else { return }
        let isOnLeft = Self.screens().first { $0.intersects(home) }.map { home.midX < $0.midX } ?? false
        window.setPosition(CGPoint(x: isOnLeft ? home.minX : home.maxX - frame.width, y: home.maxY - frame.height))
    }

    /// Gives up for a moment rather than fight over the window's place.
    private func mayMove() -> Bool {
        let now = Date()
        recentMoves = recentMoves.filter { now.timeIntervalSince($0) < 5 }
        guard recentMoves.count < 40 else { return false }
        recentMoves.append(now)
        return true
    }

    private func isClose(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) <= 2 && abs(a.y - b.y) <= 2 }

    private func readTranscript() -> String? {
        guard let window = findWindow(), let frame = window.frame, !isCircle(frame),
              let panel = OpenWhisprTranscript.panel(in: window) else { return nil }
        return OpenWhisprTranscript.text(in: panel)
    }

    private func findWindow() -> AXUIElement? {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first else { return nil }
        if isWatching, app.processIdentifier == pid, let window, window.frame != nil { return window }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.3)
        if app.processIdentifier != pid {
            (parked, home, window) = (nil, nil, nil)
            pid = app.processIdentifier
            isWatching = false
        }
        // An app that is still starting refuses, so ask again until it agrees.
        if !isWatching { isWatching = watch(element) }
        let windows: [AXUIElement] = element.value(kAXWindowsAttribute) ?? []
        // OpenWhispr can hide the window between dictations. Keep watching it, so it's caught the moment it returns.
        guard let found = windows.first(where: { $0.value(kAXTitleAttribute) == Self.windowTitle }) else { return nil }
        if found != window { follow(found) }
        window = found
        return found
    }

    /// OpenWhispr puts its window back when dictation starts, so react at once instead of at the next check.
    private func watch(_ app: AXUIElement) -> Bool {
        if let observer { CFRunLoopRemoveSource(runLoop, AXObserverGetRunLoopSource(observer), .defaultMode) }
        observer = nil
        var created: AXObserver?
        guard AXObserverCreate(pid, { _, element, name, _ in
            let isKnown = name as String != kAXWindowCreatedNotification
            OpenWhisprCircle.shared.place(isKnown ? element : nil)
        }, &created) == .success, let created,
              AXObserverAddNotification(created, app, kAXWindowCreatedNotification as CFString, nil) == .success else { return false }
        CFRunLoopAddSource(runLoop, AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
        // Its windows have to be followed again by the new observer.
        window = nil
        return true
    }

    private func follow(_ window: AXUIElement) {
        guard let observer else { return }
        for name in [kAXWindowMovedNotification, kAXWindowResizedNotification] {
            AXObserverAddNotification(observer, window, name as CFString, nil)
        }
    }

    private static func screens() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }

    /// If the notch was force quit, the window is still in the corner; then use the place OpenWhispr starts with.
    private static func home(for frame: CGRect) -> CGRect {
        let isParked = { (screen: CGRect) in
            screen.intersects(frame) && frame.maxY > screen.maxY + 40 && (frame.maxX > screen.maxX + 40 || frame.minX < screen.minX - 40)
        }
        guard let screen = screens().first(where: isParked) else { return frame }
        return CGRect(origin: CGPoint(x: screen.maxX - 4 - frame.width, y: screen.maxY - 4 - frame.height), size: frame.size)
    }

    /// A bottom corner of the window's screen with no other screen beside it for the circle to show up on.
    private static func corner(for frame: CGRect) -> CGPoint? {
        let screens = screens()
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard let own = screens.first(where: { $0.contains(center) }) ?? screens.first(where: { $0.intersects(frame) }) ?? screens.first else { return nil }
        let corners = [CGPoint(x: own.maxX - 40, y: own.maxY - 32), CGPoint(x: own.minX + 40 - frame.width, y: own.maxY - 32)]
        return corners.first { corner in
            let circle = CGRect(x: corner.x, y: corner.y + frame.height / 2, width: frame.width, height: frame.height / 2)
            return !screens.contains { $0.intersects(circle) }
        }
    }
}

/// Reads the live transcript from OpenWhispr's window the way a screen reader does.
enum OpenWhisprTranscript {
    static func panel(in element: AXUIElement, depth: Int = 0) -> AXUIElement? {
        if element.classes.contains("live-transcript-panel") { return element }
        guard depth < 16 else { return nil }
        let children: [AXUIElement] = element.value(kAXChildrenAttribute) ?? []
        for child in children {
            if let found = panel(in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    /// Empty while the panel shows only its "Say something" hint.
    static func text(in panel: AXUIElement) -> String {
        guard let paragraph = first(in: panel, where: { $0.classes.contains("leading-relaxed") }),
              !paragraph.classes.contains("text-secondary/55") else { return "" }
        return words(in: paragraph)
    }

    /// The last button in the panel is the one that closes it.
    static func collapse(_ panel: AXUIElement) {
        guard let button = buttons(in: panel).last else { return }
        AXUIElementPerformAction(button, kAXPressAction as CFString)
    }

    static func buttons(in element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
        if element.value(kAXRoleAttribute) == kAXButtonRole { return [element] }
        guard depth < 8 else { return [] }
        let children: [AXUIElement] = element.value(kAXChildrenAttribute) ?? []
        return children.flatMap { buttons(in: $0, depth: depth + 1) }
    }

    private static func words(in element: AXUIElement) -> String {
        if element.value(kAXRoleAttribute) == kAXStaticTextRole { return element.value(kAXValueAttribute) ?? "" }
        let children: [AXUIElement] = element.value(kAXChildrenAttribute) ?? []
        return children.map(words).joined()
    }

    private static func first(in element: AXUIElement, depth: Int = 0, where matches: (AXUIElement) -> Bool) -> AXUIElement? {
        if matches(element) { return element }
        guard depth < 8 else { return nil }
        let children: [AXUIElement] = element.value(kAXChildrenAttribute) ?? []
        for child in children {
            if let found = first(in: child, depth: depth + 1, where: matches) { return found }
        }
        return nil
    }
}

private extension AXUIElement {
    var classes: [String] { value("AXDOMClassList") ?? [] }

    func setPosition(_ point: CGPoint) {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        AXUIElementSetAttributeValue(self, kAXPositionAttribute as CFString, value)
    }
}
