//
//  BoringNotchXPCHelperProtocol.swift
//  BoringNotchXPCHelper
//
//  Created by Alexander on 2025-11-16.
//

import Foundation

/// The protocol that this service will vend as its API. This protocol will also need to be visible to the process hosting the service.
@objc protocol BoringNotchXPCHelperProtocol {
    func isAccessibilityAuthorized(with reply: @escaping (Bool) -> Void)
    func requestAccessibilityAuthorization()
    func ensureAccessibilityAuthorization(_ promptIfNeeded: Bool, with reply: @escaping (Bool) -> Void)
    // Keyboard backlight / CoreBrightness access (performed by the helper)
    func isKeyboardBrightnessAvailable(with reply: @escaping (Bool) -> Void)
    func currentKeyboardBrightness(with reply: @escaping (NSNumber?) -> Void)
    func setKeyboardBrightness(_ value: Float, with reply: @escaping (Bool) -> Void)
    // Screen brightness access (performed by the helper)
    func isScreenBrightnessAvailable(with reply: @escaping (Bool) -> Void)
    func currentScreenBrightness(with reply: @escaping (NSNumber?) -> Void)
    func setScreenBrightness(_ value: Float, with reply: @escaping (Bool) -> Void)
    // External display brightness over DDC/CI (performed by the helper)
    func externalDisplayBrightness(_ displayID: UInt32, with reply: @escaping (NSNumber?) -> Void)
    func setExternalDisplayBrightness(_ value: Float, displayID: UInt32, with reply: @escaping (Bool) -> Void)
    // Windows of other apps, through Accessibility (performed by the helper). Replies are JSON.
    func appWindows(_ pids: [NSNumber], with reply: @escaping (Data?) -> Void)
    func performWindowAction(_ action: String, windowID: UInt32, pid: Int32, with reply: @escaping (Bool) -> Void)
    func dockItem(atX x: Double, y: Double, with reply: @escaping (Data?) -> Void)
    func appSwitcherSelection(with reply: @escaping (Data?) -> Void)
    // Dictation in the OpenWhispr app, and its floating circle (through Accessibility). The reply is JSON.
    func dictation(hidingCircle: Bool, with reply: @escaping (Data?) -> Void)
    /// "start", "stop", "cancel", "collapse" (closes the live words, dictation goes on), "assistant" or "meeting".
    /// For a message: "press" (one of its buttons), "dismiss", "hover" (keeps it open) or "leave".
    func performDictationAction(_ action: String, message: Int, button: Int)
    func showDictationCircle(with reply: @escaping () -> Void)
    /// Puts text where the cursor is in the app in front, through the clipboard, which gets its old contents back. Replies whether that was possible.
    func insertText(_ text: String, with reply: @escaping (Bool) -> Void)
    /// Presses a shortcut, as if on the keyboard. Replies whether Accessibility allows that.
    func pressKeys(_ key: Int, modifiers: UInt64, with reply: @escaping (Bool) -> Void)
    /// Whether closing the lid puts the Mac to sleep. Allowed again as soon as the notch quits. Replies whether macOS took it.
    func setLidSleepAllowed(_ isAllowed: Bool, with reply: @escaping (Bool) -> Void)
    // Playlists saved on this Mac by the Spotify app (read by the helper). The reply is JSON.
    func spotifyPlaylists(with reply: @escaping (Data?) -> Void)
    // Claude Code: what it asks, and the answers (through a hook in Claude's settings). Replies are JSON.
    /// Replies once something has changed since `version`, or with the same version after 20 seconds.
    func claudeRequests(after version: Int, with reply: @escaping (Data?) -> Void)
    /// Replies whether Claude was still waiting for it.
    func answerClaudeRequest(_ id: String, with answer: Data, reply: @escaping (Bool) -> Void)
    func stopClaudeRequests()
    /// The folders with Claude's settings, and whether each sends its requests here.
    func claudeFolders(with reply: @escaping (Data?) -> Void)
    /// Replies with what went wrong, or nil.
    func connectClaude(_ folder: String, isOn: Bool, with reply: @escaping (String?) -> Void)
    /// Without `activity` only names and states are read, which is quick enough to do all the time.
    func claudeSessions(withActivity: Bool, with reply: @escaping (Data?) -> Void)
    /// Brings the session to the front. Replies with what went wrong, or nil.
    func openClaudeSession(_ id: String, with reply: @escaping (String?) -> Void)
    /// How much of Claude's and Codex's limits is used up, as a JSON list. Takes a few seconds.
    func agentLimits(with reply: @escaping (Data?) -> Void)
}

/// What OpenWhispr's floating circle shows.
struct HelperDictation: Codable, Equatable {
    /// "Added to your dictionary", "We didn't catch that" and the like.
    struct Message: Codable, Equatable, Identifiable {
        let id: Int
        let title: String
        let text: String
        let isError: Bool
        let actions: [String]
        let canDismiss: Bool
    }

    /// "idle", "preparing", "recording" or "processing"
    let state: String
    /// The words so far while OpenWhispr's live transcript is open; empty before the first word.
    let transcript: String?
    /// The circle's own label. Between dictations that's the shortcut that starts one.
    var label: String?
    var messages: [Message] = []
    /// How loud OpenWhispr's microphone is, or nil while it's off.
    var level: Double?
    /// False when only the state is known and the circle has to be moved out of the way instead.
    var isLinked = false
}

/// Whose session, question or limits it is.
enum HelperAgent: String, Codable {
    case claude, codex
}

/// How much of a plan's limits is used up.
struct HelperLimits: Codable, Equatable, Identifiable {
    struct Window: Codable, Equatable {
        /// 300 for five hours, 10080 for a week. Nil when the agent doesn't say.
        let minutes: Int?
        /// What it's limited to, such as one model. Nil for everything.
        let scope: String?
        /// Of what the plan allows, from 0 to 100.
        let percent: Double
        let reset: Date?
    }

    var id: HelperAgent { agent }
    let agent: HelperAgent
    let date: Date
    let windows: [Window]
}

/// Something Claude Code or Codex waits for.
struct HelperClaudeRequest: Codable, Equatable, Identifiable {
    struct Option: Codable, Equatable {
        let label: String
        let description: String
    }
    struct Question: Codable, Equatable {
        let question: String
        let header: String
        let options: [Option]
        let allowsSeveral: Bool
    }
    /// A line of a change to a file.
    struct Line: Codable, Equatable {
        let text: String
        /// Nil for a line that stays.
        let isAdded: Bool?
    }

    let id: String
    let sessionID: String
    /// The folder the session works in.
    let folder: String
    let isLocalModel: Bool
    let date: Date
    /// Claude's name for the tool: "Bash", "Edit", "mcp__github__create_issue".
    let tool: String
    /// Everything that would happen: the whole command, the address, the input of an unknown tool. Empty for questions and plans.
    let detail: String
    /// False when `detail` is too long to show here. Nobody should allow what they can't see.
    let isComplete: Bool
    /// Claude's own words about it.
    let note: String?
    let file: String?
    let lines: [Line]
    let questions: [Question]
    let plan: String?
    /// What "always allow" could mean here, in words. An answer names one by its place in this list.
    let suggestions: [String]
    var agent = HelperAgent.claude
}

struct HelperClaudeRequests: Codable {
    let version: Int
    let requests: [HelperClaudeRequest]
}

struct HelperClaudeAnswer: Codable {
    var isAllowed: Bool
    var suggestion: Int?
    /// The text of each question, with what was chosen or typed.
    var answers: [String: String]?
    /// For a refusal: what Claude should do instead.
    var message: String?
    /// No answer from here: the agent asks in its own window.
    var isLeftToAgent = false
}

struct HelperClaudeFolder: Codable, Equatable, Identifiable {
    var id: String { path }
    let path: String
    let isLocalModel: Bool
    let isConnected: Bool
    var agent = HelperAgent.claude
}

/// A Claude Code or Codex session that is open on this Mac.
struct HelperClaudeSession: Codable, Equatable, Identifiable {
    enum Place: String, Codable {
        case terminal, app, background, script
    }
    enum State: String, Codable {
        case working, waiting, idle
    }
    /// Another agent this session has put to work.
    struct Helper: Codable, Equatable, Identifiable {
        let id: String
        let title: String
        let activity: String
    }

    let id: String
    /// Stays the same when a session in the app or in the background goes on under a new ID.
    let origin: String
    let name: String
    let folder: String
    let place: Place
    let isLocalModel: Bool
    let state: State
    /// When it got into this state.
    let since: Date
    /// What it's doing, or what it said last. Empty when unknown.
    let activity: String
    let helpers: [Helper]
    var agent = HelperAgent.claude
}

/// A window as the helper reports it. Coordinates start at the top left of the main display.
struct HelperWindow: Codable {
    let id: UInt32
    let pid: Int32
    let title: String
    let frame: CGRect
    let isMinimized: Bool
    let isFullScreen: Bool
}

/// A playlist as the Spotify app stores it. The name is missing until Spotify has loaded the playlist once.
struct HelperPlaylist: Codable {
    let uri: String
    let name: String?
    let count: Int?
    let isEpisodes: Bool
    let imageURL: URL?
}

/// An icon in the Dock or in the Command-Tab switcher.
struct HelperAppIcon: Codable {
    let title: String
    let path: String?
    let frame: CGRect
}

/*
 To use the service from an application or other process, use NSXPCConnection to establish a connection to the service by doing something like this:

     connectionToService = NSXPCConnection(serviceName: "theboringteam.boringnotch.BoringNotchXPCHelper")
     connectionToService.remoteObjectInterface = NSXPCInterface(with: (any BoringNotchXPCHelperProtocol).self)
     connectionToService.resume()

 Once you have a connection to the service, you can use it like this:

     if let proxy = connectionToService.remoteObjectProxy as? BoringNotchXPCHelperProtocol {
         proxy.performCalculation(firstNumber: 23, secondNumber: 19) { result in
             NSLog("Result of calculation is: \(result)")
         }
     }

 And, when you are finished with the service, clean up the connection like this:

     connectionToService.invalidate()
*/
