//
//  MailReader.swift
//  boringNotch
//
//  Unread mail for the brief, from Apple's Mail app and from Gmail. It's only read: nothing is marked, moved or answered,
//  and nothing leaves this Mac.
//

import AppKit
import Defaults

extension Defaults.Keys {
    static let briefReadsAppleMail = Key<Bool>("briefReadsAppleMail", default: false)
    static let gmailAddress = Key<String?>("gmailAddress", default: nil)
}

/// As it came in. The text isn't kept.
struct IncomingMail: Sendable {
    let id: String
    let sender: String
    let subject: String
    let date: Date
    let text: String
    let link: URL?
    /// Newsletters, offers and other things sent to many. They are only counted.
    let isBulk: Bool
}

struct MailNote: Codable, Identifiable, Equatable {
    let id: String
    let sender: String
    let subject: String
    let date: Date
    let link: URL?
    /// What the model made of it, or the subject again.
    var line: String?
    var needsReply = false
}

enum MailReader {
    static let most = 20

    /// "Maya Lindqvist" from "Maya Lindqvist <maya@example.com>".
    static func name(from sender: String) -> String {
        let name = sender.prefix { $0 != "<" }.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        return name.isEmpty ? sender.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) : name
    }

    /// Only what the sender wrote this time.
    static func withoutQuotes(_ text: String) -> String {
        var lines: [Substring] = []
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            if line == "-- " || line.contains(#/^\s*(On .{6,120} wrote:|Am .{6,120} schrieb .*:|-{2,} ?(Original|Forwarded) .*|From: .+@.+|Sent from my .+|Get Outlook for .+)\s*$/#) { break }
            if !line.hasPrefix(">") { lines.append(line) }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Apple Mail

    static var hasAppleMail: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.mail") != nil }

    enum Problem: LocalizedError {
        case notAllowed, noAnswer

        var errorDescription: String? {
            switch self {
            case .notAllowed: "Allow the notch to read Mail in System Settings > Privacy & Security > Automation."
            case .noAnswer: "Mail didn't answer."
            }
        }
    }

    /// Opens Mail in the background if it has to.
    static func appleMail(since start: Date) async throws -> [IncomingMail] {
        let script = """
            with timeout of 45 seconds
                tell application id "com.apple.mail"
                    set theStart to (current date) - \(Int(-start.timeIntervalSinceNow))
                    set found to {}
                    repeat with theMessage in (messages of inbox whose read status is false and date received > theStart)
                        if (count of found) is \(most * 2) then exit repeat
                        set theText to ""
                        set isBulk to false
                        try
                            set isBulk to (all headers of theMessage) contains "List-Unsubscribe"
                        end try
                        if not isBulk then
                            try
                                set theText to content of theMessage
                                if (length of theText) > 2500 then set theText to text 1 thru 2500 of theText
                            end try
                        end if
                        set end of found to {message id of theMessage, sender of theMessage, subject of theMessage, (current date) - (date received of theMessage), theText, isBulk}
                    end repeat
                    return found
                end tell
            end timeout
            """
        let answer: NSAppleEventDescriptor?
        do {
            answer = try await AppleScriptHelper.execute(script)
        } catch {
            let number = (error as NSError).userInfo[NSAppleScript.errorNumber] as? Int
            throw number == -1743 ? Problem.notAllowed : Problem.noAnswer
        }
        guard let answer, answer.numberOfItems > 0 else { return [] }
        return (1...answer.numberOfItems).compactMap { index in
            guard let entry = answer.atIndex(index), entry.numberOfItems == 6, let id = entry.atIndex(1)?.stringValue else { return nil }
            func text(_ place: Int) -> String { entry.atIndex(place)?.stringValue ?? "" }
            return IncomingMail(
                id: id, sender: name(from: text(2)), subject: text(3), date: Date(timeIntervalSinceNow: -Double(entry.atIndex(4)?.int32Value ?? 0)),
                text: withoutQuotes(text(5)), link: URL(string: "message://%3C\(id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")%3E"),
                isBulk: entry.atIndex(6)?.booleanValue == true)
        }
    }
}

// MARK: - Gmail

/// A sign-in of its own, so mail and calendar can belong to different accounts. It only allows reading.
@MainActor
final class GmailAccount: ObservableObject {
    static let shared = GmailAccount()

    @Published private(set) var isSigningIn = false
    @Published private(set) var problem: String?

    private let session = GoogleSession(file: "gmail-sign-in.json")
    private let prompt = GoogleSignInPrompt()

    var address: String? { Defaults[.gmailAddress] }

    private struct Profile: Decodable { let emailAddress: String }

    private struct List: Decodable {
        struct Entry: Decodable { let id: String }
        let messages: [Entry]?
    }

    private struct Message: Decodable, Sendable {
        struct Header: Decodable, Sendable { let name: String, value: String }
        struct Body: Decodable, Sendable { let data: String? }
        struct Part: Decodable, Sendable {
            let mimeType: String?
            let headers: [Header]?
            let body: Body?
            let parts: [Part]?

            func text(_ type: String) -> String? {
                if mimeType == type, let data = body?.data.flatMap(Data.init(base64URL:)) { return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) }
                return parts?.lazy.compactMap { $0.text(type) }.first
            }
        }
        let id: String
        let threadId: String
        let snippet: String?
        let internalDate: String?
        let payload: Part?
    }

    func signIn() async {
        guard let client = GoogleClient(Defaults[.googleClientID]), !isSigningIn else { return }
        (isSigningIn, problem) = (true, nil)
        defer { isSigningIn = false }
        do {
            let request = GoogleSignInRequest(client: client, scope: GoogleSignInRequest.mail)
            let code = try request.code(from: try await prompt.callbackURL(for: request))
            try await session.finishSignIn(request, code: code)
            Defaults[.gmailAddress] = try await session.get(Profile.self, Self.url("profile")).emailAddress
        } catch {
            problem = error as? GoogleError == .cancelled ? nil : Self.words(for: error)
        }
        objectWillChange.send()
    }

    func cancelSignIn() { prompt.cancel() }

    func signOut() async {
        Defaults[.gmailAddress] = nil
        problem = nil
        objectWillChange.send()
        await session.signOut()
    }

    /// Gmail has sorted out newsletters and offers already.
    func unread(since start: Date) async throws -> [IncomingMail] {
        do {
            let found = try await session.get(List.self, Self.url("messages", [
                "q": "in:inbox is:unread category:primary after:\(Int(start.timeIntervalSince1970))", "maxResults": "\(MailReader.most)",
            ]))
            let session = session, address = address
            let mails = try await withThrowingTaskGroup(of: IncomingMail.self) { group in
                for entry in found.messages ?? [] {
                    group.addTask { Self.mail(from: try await session.get(Message.self, Self.url("messages/\(entry.id)", ["format": "full"])), for: address) }
                }
                return try await group.reduce(into: []) { $0.append($1) }
            }
            problem = nil
            return mails
        } catch {
            problem = Self.words(for: error)
            throw error
        }
    }

    private nonisolated static func mail(from message: Message, for address: String?) -> IncomingMail {
        func header(_ name: String) -> String { message.payload?.headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value ?? "" }
        let text = message.payload?.text("text/plain") ?? message.payload?.text("text/html")?.plainText ?? message.snippet?.decodingEntities ?? ""
        var link = URLComponents(string: "https://mail.google.com/mail/")!
        link.queryItems = address.map { [URLQueryItem(name: "authuser", value: $0)] }
        link.fragment = "inbox/\(message.threadId)"
        return IncomingMail(
            id: message.id, sender: MailReader.name(from: header("From")), subject: header("Subject"),
            date: Date(timeIntervalSince1970: (message.internalDate.flatMap(Double.init) ?? 0) / 1000),
            text: String(MailReader.withoutQuotes(text).prefix(2500)), link: link.url, isBulk: !header("List-Unsubscribe").isEmpty)
    }

    private nonisolated static func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var url = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/\(path)")!
        if !query.isEmpty { url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return url.url!
    }

    /// Where the Gmail API is turned on, for the project the client ID belongs to.
    static var setupPage: URL {
        URL(string: "https://console.cloud.google.com/apis/library/gmail.googleapis.com?project=\(Defaults[.googleClientID].prefix { $0 != "-" })")!
    }

    private static func words(for error: Error) -> String {
        error as? GoogleError == .calendarAPIDisabled ? "You're signed in, but the Gmail API isn't turned on for your Google project yet." : error.localizedDescription
    }
}

private extension Data {
    init?(base64URL text: String) {
        let text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: text + String(repeating: "=", count: (4 - text.count % 4) % 4))
    }
}
