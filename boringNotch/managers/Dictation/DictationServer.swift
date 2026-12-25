//
//  DictationServer.swift
//  boringNotch
//
//  A speech server of the user's own: anything with OpenAI's transcription interface, such as whisper.cpp or Speaches on
//  this Mac, or a service on the internet. What's said goes there, and nowhere else.
//

import AVFoundation
import Foundation

struct DictationServer: Codable, Equatable {
    var address = ""
    var model = ""
    var key = ""

    /// Takes "localhost:8080", "https://example.com/v1" and the whole address.
    var url: URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = (Self.isNearby(text) ? "http://" : "https://") + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard var url = URL(string: text), url.host() != nil else { return nil }
        if !url.path().hasSuffix("/transcriptions") && !url.path().hasSuffix("/inference") {
            url.append(path: url.path().hasSuffix("/v1") ? "audio/transcriptions" : "v1/audio/transcriptions")
        }
        return url
    }

    /// Whether what's said stays in the house.
    var isNearby: Bool { url?.host().map(Self.isNearby) ?? false }

    private static func isNearby(_ host: String) -> Bool {
        let name = host.split(separator: ":").first.map(String.init) ?? host
        return ["localhost", "127.0.0.1", "[::1]"].contains(name) || name.hasSuffix(".local") || name.range(of: #"^(10|192\.168|172\.(1[6-9]|2\d|3[01]))\."#, options: .regularExpression) != nil
    }

    // MARK: - Keeping it

    /// In a private file rather than the Keychain, for the same reason as Google's sign-in.
    private static var file: URL {
        URL.applicationSupportDirectory.appendingPathComponent(bundleIdentifier, isDirectory: true).appendingPathComponent("dictation-server.json")
    }

    static func load() -> DictationServer {
        (try? JSONDecoder().decode(DictationServer.self, from: Data(contentsOf: file))) ?? DictationServer()
    }

    func save() {
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(self), (try? data.write(to: Self.file, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }

    // MARK: - Asking it

    enum Problem: LocalizedError {
        case address
        case answer(String)

        var errorDescription: String? {
            switch self {
            case .address: "Its address isn't set up yet."
            case .answer(let text): text
            }
        }
    }

    private struct Reply: Decodable {
        struct Failure: Decodable { let message: String? }
        let text: String?
        let error: Failure?
    }

    /// - Parameter sound: 16 kHz, 16 bit, one channel.
    func words(in sound: Data, language: String) async throws -> String {
        guard let url else { throw Problem.address }
        let boundary = UUID().uuidString
        var body = Data()
        func add(_ name: String, _ value: String) { body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)) }
        add("model", model.isEmpty ? "whisper-1" : model)
        add("response_format", "json")
        if !language.isEmpty { add("language", language) }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(Self.wave(sound))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.upload(for: request, from: body)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0, reply = try? JSONDecoder().decode(Reply.self, from: data)
        guard status == 200, let text = reply?.text ?? (reply == nil ? String(data: data, encoding: .utf8) : nil) else {
            throw Problem.answer(reply?.error?.message ?? (status == 401 ? "It didn't take the key." : "It answered with error \(status)."))
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func wave(_ sound: Data) -> Data {
        var file = Data()
        func add(_ text: String) { file.append(Data(text.utf8)) }
        func add32(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { file.append(contentsOf: $0) } }
        func add16(_ value: Int) { withUnsafeBytes(of: UInt16(value).littleEndian) { file.append(contentsOf: $0) } }
        add("RIFF"); add32(36 + sound.count)
        add("WAVEfmt "); add32(16); add16(1); add16(1); add32(16_000); add32(32_000); add16(2); add16(16)
        add("data"); add32(sound.count)
        return file + sound
    }
}

/// Keeps what's said until it's over, then asks the server for the words.
@MainActor
final class ServerListener: DictationListener {
    private final class Tape: @unchecked Sendable {
        private let lock = NSLock()
        private var sound = Data()
        func add(_ buffer: AVAudioPCMBuffer) {
            guard let samples = buffer.int16ChannelData?[0] else { return }
            lock.withLock { sound.append(Data(bytes: samples, count: Int(buffer.frameLength) * 2)) }
        }
        var all: Data { lock.withLock { sound } }
    }

    private let server: DictationServer
    private let language: String
    private let tape = Tape()
    private let microphone: DictationMicrophone
    private let end: AsyncStream<Void>
    private let ended: AsyncStream<Void>.Continuation

    var level: Double? { microphone.level }

    init(_ server: DictationServer, language: String) {
        (self.server, self.language) = (server, language)
        (end, ended) = AsyncStream<Void>.makeStream()
        let tape = tape
        microphone = DictationMicrophone(format: AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!) { tape.add($0) }
    }

    func start(microphone id: String) throws { try microphone.start(id) }

    func listen(onWords: (String) -> Void) async throws -> String {
        for await _ in end {}
        try Task.checkCancellation()
        let sound = tape.all
        // Less than a third of a second is a slip of the finger.
        guard sound.count > 10_000 else { return "" }
        return try await server.words(in: sound, language: language)
    }

    func finish() {
        microphone.stop()
        ended.finish()
    }

    func cancel() { finish() }
}
