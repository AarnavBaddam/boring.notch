//
//  OpenWhisprPage.swift
//  BoringNotchXPCHelper
//
//  Everything OpenWhispr's floating circle shows, read inside OpenWhispr itself, so the circle can stay invisible.
//

import AppKit

enum OpenWhisprApp {
    static let bundleID = "com.gizmolabs.openwhispr"
    static var pid: pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier }
}

/// Everything in it happens on its socket's queue.
final class OpenWhisprPage: @unchecked Sendable {
    static let shared = OpenWhisprPage()

    struct Page: Decodable {
        let label: String?
        /// The live words, or nil while they aren't open.
        let words: String?
        let messages: [HelperDictation.Message]
    }

    private struct Report: Decodable {
        let page: Page?
        let level: Double?
    }

    private struct Target: Decodable {
        let webSocketDebuggerUrl: URL
    }

    // All of this belongs to the socket's queue.
    private let socket = LocalSocket("openwhispr")
    private var client: LocalSocket.Client?
    private var page: Page?
    private var isHidden = false
    private var loudest: Double?
    private var latest: (level: Double, date: Date)?

    private let started = Date()
    private var isLinking = false
    private var lastAttempt = Date.distantPast
    private var attempts: [pid_t: Int] = [:]

    private init() {
        socket.onData = { [weak self] in self?.read($0) }
        socket.onClose = { [weak self] client in
            guard let self, client === self.client else { return }
            (self.client, page, loudest, latest) = (nil, nil, nil, nil)
        }
    }

    /// Replies with the page and the loudest moment since the last call, or nil while OpenWhispr isn't linked.
    func update(hidden: Bool, reply: @escaping ((page: Page, level: Double?)?) -> Void) {
        socket.queue.async { [self] in
            socket.open()
            setHidden(hidden)
            guard client != nil, let page else {
                linkIfNeeded()
                return reply(nil)
            }
            let recent = latest.flatMap { -$0.date.timeIntervalSinceNow < 0.3 ? $0.level : nil }
            reply((page, loudest ?? recent))
            loudest = nil
        }
    }

    /// `otherwise` is for what can also be done without the link.
    func perform(_ action: String, message: Int, button: Int, otherwise: (() -> Void)? = nil) {
        socket.queue.async { [self] in
            guard client != nil else { return otherwise?() ?? () }
            tell(["act": action, "message": message, "button": button])
        }
    }

    func show(done: @escaping () -> Void) {
        socket.queue.async { [self] in
            setHidden(false)
            done()
        }
    }

    private func setHidden(_ hidden: Bool) {
        guard hidden != isHidden else { return }
        isHidden = hidden
        tell(["hide": hidden])
    }

    private func tell(_ message: [String: Any]) {
        guard let client, let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        client.send(data + Data("\n".utf8))
    }

    private func read(_ new: LocalSocket.Client) {
        guard new.pid == OpenWhisprApp.pid else { return new.close() }
        if new !== client {
            client?.close()
            client = new
            tell(["hide": isHidden])
        }
        let lines = new.received.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        new.received = Data(lines.last ?? Data())
        for line in lines.dropLast() {
            guard let report = try? JSONDecoder().decode(Report.self, from: line) else { continue }
            if let page = report.page { self.page = page }
            if let level = report.level {
                loudest = max(loudest ?? 0, level)
                latest = (level, Date())
            }
        }
    }

    // MARK: - Linking

    /// OpenWhispr comes back by itself when only the notch was restarted, so give it a moment first.
    private func linkIfNeeded() {
        guard !isLinking, -started.timeIntervalSinceNow > 2.5, -lastAttempt.timeIntervalSinceNow > 6,
              let pid = OpenWhisprApp.pid, attempts[pid, default: 0] < 3, Self.isReadyForSignal(pid) else { return }
        (isLinking, lastAttempt) = (true, Date())
        attempts[pid, default: 0] += 1
        Task {
            await link(to: pid)
            socket.queue.async { self.isLinking = false }
        }
    }

    /// The signal ends a program that doesn't expect it, so look first.
    private static func isReadyForSignal(_ pid: pid_t) -> Bool {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0 else { return false }
        return info.kp_proc.p_sigcatch & (1 << UInt32(SIGUSR1 - 1)) != 0
    }

    /// Node, which OpenWhispr runs on, opens a debugging port for this signal. Only this Mac can reach it, and it's
    /// closed again as soon as the link is in place.
    private func link(to pid: pid_t) async {
        guard kill(pid, SIGUSR1) == 0 else { return }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 1
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        for _ in 0..<30 {
            try? await Task.sleep(for: .milliseconds(100))
            guard let (data, _) = try? await session.data(from: URL(string: "http://127.0.0.1:9229/json/list")!),
                  let target = try? JSONDecoder().decode([Target].self, from: data).first else { continue }
            let debugger = session.webSocketTask(with: target.webSocketDebuggerUrl)
            debugger.resume()
            let limit = Task {
                try await Task.sleep(for: .seconds(5))
                debugger.cancel()
            }
            defer {
                limit.cancel()
                debugger.cancel(with: .goingAway, reason: nil)
            }
            guard let owner = await evaluate("process.pid", in: debugger) as? NSNumber else { continue }
            // Another program may be using that port.
            guard owner.int32Value == pid else { return }
            _ = await evaluate(OpenWhisprScripts.link(socket: socket.path), in: debugger)
            // The port can only close once nobody is connected.
            _ = await evaluate("setTimeout(() => process.mainModule.require('inspector').close(), 300); 0", in: debugger)
            return
        }
    }

    private func evaluate(_ script: String, in debugger: URLSessionWebSocketTask) async -> Any? {
        let request: [String: Any] = ["id": 1, "method": "Runtime.evaluate", "params": ["expression": script, "returnByValue": true]]
        guard let data = try? JSONSerialization.data(withJSONObject: request),
              (try? await debugger.send(.string(String(decoding: data, as: UTF8.self)))) != nil else { return nil }
        while let message = try? await debugger.receive() {
            guard case .string(let text) = message,
                  let reply = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
                  // The rest is news about other things.
                  reply["id"] != nil else { continue }
            return ((reply["result"] as? [String: Any])?["result"] as? [String: Any])?["value"]
        }
        return nil
    }
}
