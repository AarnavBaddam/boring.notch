//
//  GoogleSession.swift
//  boringNotch
//
//  Google sign-in (OAuth 2.0 for native apps, with PKCE) and authorised requests.
//  https://developers.google.com/identity/protocols/oauth2/native-app
//

import AuthenticationServices
import CryptoKit
import Foundation

enum GoogleError: LocalizedError, Equatable {
    case cancelled
    case denied
    case signInExpired
    case calendarAPIDisabled
    case offline
    case storage(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled: "Sign-in was cancelled."
        case .denied: "Google sign-in finished without the permission the notch asked for. Sign in again and leave its box ticked."
        case .signInExpired: "Google needs you to sign in again."
        case .calendarAPIDisabled: "You're signed in, but the Google Calendar API isn't turned on for your Google project yet."
        case .offline: "Can't reach Google right now."
        case .storage(let reason): "Couldn't keep your sign-in on this Mac: \(reason)"
        case .failed(let message): "Google reported a problem: \(message)"
        }
    }
}

/// An "iOS" type OAuth client. It has no secret, and its redirect scheme is the client ID reversed.
struct GoogleClient: Equatable {
    let id: String

    private static let suffix = ".apps.googleusercontent.com"

    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[0-9]+-[a-z0-9]+\.apps\.googleusercontent\.com$"#, options: .regularExpression) != nil else { return nil }
        id = trimmed
    }

    var scheme: String { "com.googleusercontent.apps." + id.dropLast(Self.suffix.count) }
    var redirectURI: String { scheme + ":/oauth2redirect" }
}

/// One sign-in attempt: the values that tie Google's answer to our question.
struct GoogleSignInRequest {
    static let calendar = "https://www.googleapis.com/auth/calendar.readonly"
    static let mail = "https://www.googleapis.com/auth/gmail.readonly"

    let client: GoogleClient
    var scope = Self.calendar
    let verifier = Self.randomToken()
    let state = Self.randomToken()

    var url: URL {
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: client.id),
            URLQueryItem(name: "redirect_uri", value: client.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "code_challenge", value: Data(SHA256.hash(data: Data(verifier.utf8))).base64URL),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            // Always ask which account, so a browser signed in to another one doesn't decide.
            URLQueryItem(name: "prompt", value: "select_account"),
        ]
        return components.url!
    }

    func code(from callback: URL) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { throw GoogleError.failed("the sign-in response didn't match the request") }
        if let error = value("error") { throw error == "access_denied" ? GoogleError.denied : .failed(error) }
        guard let code = value("code") else { throw GoogleError.failed("no sign-in code was returned") }
        return code
    }

    private static func randomToken() -> String {
        Data(SymmetricKey(size: .bits256).withUnsafeBytes { Array($0) }).base64URL
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Shows Google's sign-in page in the user's browser.
@MainActor
final class GoogleSignInPrompt: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func callbackURL(for request: GoogleSignInRequest) async throws -> URL {
        try await callbackURL(opening: request.url, scheme: request.client.scheme)
    }

    func callbackURL(opening page: URL, scheme: String) async throws -> URL {
        defer { session = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let answer = SingleAnswer(continuation)
            let session = ASWebAuthenticationSession(url: page, callbackURLScheme: scheme) { @Sendable url, error in
                if let url {
                    answer.resume(.success(url))
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    answer.resume(.failure(GoogleError.cancelled))
                } else {
                    answer.resume(.failure(GoogleError.failed(error?.localizedDescription ?? "the sign-in page closed")))
                }
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() {
                answer.resume(.failure(GoogleError.failed("the sign-in page couldn't be opened")))
            }
        }
    }

    func cancel() { session?.cancel() }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        SettingsWindowController.shared.window ?? NSApp.keyWindow ?? ASPresentationAnchor()
    }

    /// The session may both fail to start and call back; a continuation must resume only once.
    private final class SingleAnswer: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<URL, Error>?
        init(_ continuation: CheckedContinuation<URL, Error>) { self.continuation = continuation }
        func resume(_ result: Result<URL, Error>) {
            let pending = lock.withLock { () -> CheckedContinuation<URL, Error>? in
                defer { continuation = nil }
                return continuation
            }
            pending?.resume(with: result)
        }
    }
}

/// Holds the sign-in and makes authorised requests. The sign-in is kept in a private file in the app's own
/// folder, not in the Keychain: macOS ties Keychain items of an ad hoc signed app to that exact build, so every update would lose them.
actor GoogleSession {
    private struct Credential: Codable {
        let clientID: String
        let refreshToken: String
    }

    private struct TokenResponse: Decodable {
        let access_token: String?
        let expires_in: Double?
        let refresh_token: String?
        let scope: String?
        let error: String?
        let error_description: String?
    }

    private struct APIError: Decodable {
        struct Body: Decodable {
            struct Item: Decodable { let reason: String? }
            let message: String?
            let errors: [Item]?
        }
        let error: Body
    }

    private let http: URLSession
    private let credentialFile: URL
    private var credential: Credential?
    private var access: (token: String, expires: Date)?
    private var renewal: Task<String, Error>?

    /// - Parameter file: Where the sign-in is kept. Another name makes it another account's.
    init(file: String = "google-sign-in.json", configuration: URLSessionConfiguration = .ephemeral) {
        credentialFile = URL.applicationSupportDirectory.appendingPathComponent(bundleIdentifier, isDirectory: true).appendingPathComponent(file)
        configuration.timeoutIntervalForRequest = 15
        http = URLSession(configuration: configuration)
    }

    // MARK: - Signing in and out

    func finishSignIn(_ request: GoogleSignInRequest, code: String) async throws {
        let response = try await requestToken([
            "client_id": request.client.id,
            "code": code,
            "code_verifier": request.verifier,
            "grant_type": "authorization_code",
            "redirect_uri": request.client.redirectURI,
        ])
        // People can untick permissions on Google's page.
        guard response.scope?.split(separator: " ").contains(Substring(request.scope)) == true else { throw GoogleError.denied }
        guard let refreshToken = response.refresh_token else { throw GoogleError.failed("no lasting sign-in was returned") }
        let credential = Credential(clientID: request.client.id, refreshToken: refreshToken)
        try saveCredential(credential)
        self.credential = credential
        remember(response)
    }

    func signOut() async {
        let token = (try? loadCredential())?.refreshToken
        credential = nil
        access = nil
        renewal?.cancel()
        renewal = nil
        try? FileManager.default.removeItem(at: credentialFile)
        // Also withdraw access on Google's side; signing out here must work even when that can't be reached.
        if let token { _ = try? await post("https://oauth2.googleapis.com/revoke", ["token": token]) }
    }

    // MARK: - Requests

    func get<T: Decodable>(_ type: T.Type, _ url: URL) async throws -> T {
        var (data, status) = try await send(url, token: try await accessToken())
        if status == 401 {
            access = nil
            (data, status) = try await send(url, token: try await accessToken())
        }
        guard status == 200 else {
            let body = try? JSONDecoder().decode(APIError.self, from: data).error
            if status == 401 { throw GoogleError.signInExpired }
            if body?.errors?.contains(where: { $0.reason == "accessNotConfigured" }) == true { throw GoogleError.calendarAPIDisabled }
            throw GoogleError.failed(body?.message ?? "error \(status)")
        }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw GoogleError.failed("the reply couldn't be read")
        }
    }

    private func send(_ url: URL, token: String) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await load(request)
    }

    private func load(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await http.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch is URLError {
            throw GoogleError.offline
        }
    }

    private func post(_ url: String, _ form: [String: String]) async throws -> (Data, Int) {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        request.httpBody = Data(form.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: allowed)!)" }.joined(separator: "&").utf8)
        return try await load(request)
    }

    // MARK: - Tokens

    private func accessToken() async throws -> String {
        if let access, access.expires > Date() { return access.token }
        // Calendars load in parallel; they must share one renewal.
        if let renewal { return try await renewal.value }
        let task = Task { try await renew() }
        renewal = task
        defer { renewal = nil }
        return try await task.value
    }

    private func renew() async throws -> String {
        let credential = try loadCredential()
        let response = try await requestToken([
            "client_id": credential.clientID,
            "grant_type": "refresh_token",
            "refresh_token": credential.refreshToken,
        ])
        try Task.checkCancellation()
        remember(response)
        guard let token = response.access_token else { throw GoogleError.failed("no access was returned") }
        return token
    }

    private func requestToken(_ form: [String: String]) async throws -> TokenResponse {
        let (data, status) = try await post("https://oauth2.googleapis.com/token", form)
        guard let response = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
            throw GoogleError.failed("error \(status)")
        }
        if let error = response.error {
            throw error == "invalid_grant" ? GoogleError.signInExpired : .failed(response.error_description ?? error)
        }
        guard response.access_token != nil else { throw GoogleError.failed("no access was returned") }
        return response
    }

    private func remember(_ response: TokenResponse) {
        guard let token = response.access_token else { return }
        // Renew a minute early so a token never runs out mid-request.
        access = (token, Date().addingTimeInterval((response.expires_in ?? 3600) - 60))
    }

    // MARK: - Keeping the sign-in

    private func loadCredential() throws -> Credential {
        if let credential { return credential }
        guard FileManager.default.fileExists(atPath: credentialFile.path) else { throw GoogleError.signInExpired }
        let data: Data
        do {
            data = try Data(contentsOf: credentialFile)
        } catch {
            throw GoogleError.storage(error.localizedDescription)
        }
        guard let saved = try? JSONDecoder().decode(Credential.self, from: data) else { throw GoogleError.signInExpired }
        credential = saved
        return saved
    }

    private func saveCredential(_ credential: Credential) throws {
        do {
            try FileManager.default.createDirectory(at: credentialFile.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(credential).write(to: credentialFile, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: credentialFile.path)
        } catch {
            throw GoogleError.storage(error.localizedDescription)
        }
    }
}
