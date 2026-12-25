//
//  LocalSocket.swift
//  BoringNotchXPCHelper
//
//  A socket only this user's programs can reach. OpenWhispr and Claude Code each talk to the notch through one.
//

import Foundation

/// Everything here, callbacks included, happens on `queue`.
final class LocalSocket {
    final class Client {
        let pid: pid_t
        /// What has arrived and wasn't taken yet.
        var received = Data()

        fileprivate let descriptor: Int32
        fileprivate weak var socket: LocalSocket?
        fileprivate var input: DispatchSourceRead?
        fileprivate var exit: DispatchSourceProcess?
        fileprivate var isReading = true
        fileprivate var hasEnded = false

        fileprivate init(descriptor: Int32, pid: pid_t, socket: LocalSocket) {
            (self.descriptor, self.pid, self.socket) = (descriptor, pid, socket)
        }

        @discardableResult
        func send(_ data: Data) -> Bool {
            guard !hasEnded else { return false }
            let isSent = data.withUnsafeBytes { bytes in
                var rest = bytes[...]
                while !rest.isEmpty {
                    let count = write(descriptor, UnsafeRawBufferPointer(rebasing: rest).baseAddress, rest.count)
                    guard count > 0 else { return false }
                    rest = rest.dropFirst(count)
                }
                return true
            }
            if !isSent { close() }
            return isSent
        }

        func close() { socket?.end(self) }
    }

    /// Its name is the app's, so a second copy of the notch gets a folder of its own.
    static let folder: URL = {
        // App.app/Contents/XPCServices/Helper.xpc
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support")
            .appendingPathComponent(app.deletingPathExtension().lastPathComponent)
    }()

    let queue: DispatchQueue
    let path: String
    /// Called whenever more has arrived.
    var onData: (Client) -> Void = { _ in }
    /// Called once for each client, whichever side ended it.
    var onClose: (Client) -> Void = { _ in }

    private static let mostWaiting = 8 << 20
    private let waitsAfterInput: Bool
    private var descriptor: Int32 = -1
    private var arrivals: DispatchSourceRead?
    private var clients: [ObjectIdentifier: Client] = [:]

    /// - Parameter waitsAfterInput: For programs that say everything at once and then wait for the answer.
    init(_ name: String, waitsAfterInput: Bool = false) {
        queue = DispatchQueue(label: "LocalSocket.\(name)")
        path = Self.folder.appendingPathComponent("\(name).sock").path
        self.waitsAfterInput = waitsAfterInput
    }

    func open() {
        guard descriptor < 0, let new = listen() else { return }
        descriptor = new
        let source = DispatchSource.makeReadSource(fileDescriptor: new, queue: queue)
        source.setEventHandler { [weak self] in self?.accept(from: new) }
        source.setCancelHandler { Darwin.close(new) }
        source.activate()
        arrivals = source
    }

    func close() {
        guard descriptor >= 0 else { return }
        clients.values.forEach(end)
        arrivals?.cancel()
        (arrivals, descriptor) = (nil, -1)
        unlink(path)
    }

    /// Nil when the socket can't be made; the next open() tries again.
    private func listen() -> Int32? {
        let onlyMe = [FileAttributeKey.posixPermissions: 0o700]
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true, attributes: onlyMe)
        try? FileManager.default.setAttributes(onlyMe, ofItemAtPath: Self.folder.path)

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }

        let new = socket(AF_UNIX, SOCK_STREAM, 0)
        guard new >= 0 else { return nil }
        // Left over from a notch that was force quit.
        unlink(path)
        let isBound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(new, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        } == 0
        guard isBound, chmod(path, 0o600) == 0, Darwin.listen(new, 16) == 0 else {
            Darwin.close(new)
            return nil
        }
        _ = fcntl(new, F_SETFD, FD_CLOEXEC)
        _ = fcntl(new, F_SETFL, O_NONBLOCK)
        return new
    }

    private func accept(from descriptor: Int32) {
        while case let new = Darwin.accept(descriptor, nil, nil), new >= 0 {
            var user = uid_t(), group = gid_t(), pid = pid_t(), size = socklen_t(MemoryLayout<pid_t>.size)
            guard getpeereid(new, &user, &group) == 0, user == getuid(),
                  getsockopt(new, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 else {
                Darwin.close(new)
                continue
            }
            var yes: Int32 = 1, limit = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(new, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(new, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
            _ = fcntl(new, F_SETFD, FD_CLOEXEC)
            // It starts out like the listening socket, but answers should be sent in one go.
            _ = fcntl(new, F_SETFL, 0)
            follow(Client(descriptor: new, pid: pid, socket: self))
        }
    }

    private func follow(_ client: Client) {
        clients[ObjectIdentifier(client)] = client
        if waitsAfterInput {
            let exit = DispatchSource.makeProcessSource(identifier: client.pid, eventMask: .exit, queue: queue)
            exit.setEventHandler { [weak client] in client?.close() }
            exit.activate()
            client.exit = exit
        }
        let input = DispatchSource.makeReadSource(fileDescriptor: client.descriptor, queue: queue)
        input.setEventHandler { [weak self, weak client] in
            if let client { self?.read(client) }
        }
        // The descriptor has to outlive its source.
        input.setCancelHandler {
            client.isReading = false
            if client.hasEnded { Darwin.close(client.descriptor) }
        }
        input.activate()
        client.input = input
    }

    private func read(_ client: Client) {
        var bytes = [UInt8](repeating: 0, count: 65_536)
        let count = Darwin.read(client.descriptor, &bytes, bytes.count)
        if count > 0 {
            client.received.append(contentsOf: bytes[..<count])
            guard client.received.count <= Self.mostWaiting else { return end(client) }
            return onData(client)
        }
        guard waitsAfterInput, count == 0, kill(client.pid, 0) == 0 else { return end(client) }
        // It has said everything. From here on only the end of its process tells that nobody waits anymore.
        client.input?.cancel()
    }

    private func end(_ client: Client) {
        guard clients.removeValue(forKey: ObjectIdentifier(client)) != nil else { return }
        client.hasEnded = true
        client.exit?.cancel()
        client.input?.cancel()
        if !client.isReading { Darwin.close(client.descriptor) }
        onClose(client)
    }
}
