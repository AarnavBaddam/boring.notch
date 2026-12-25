//
//  CodexSettings.swift
//  BoringNotchXPCHelper
//
//  Codex's own settings, where the hooks that call the notch go. https://developers.openai.com/codex/hooks
//

import Foundation
import JavaScriptCore

enum CodexSettings {
    /// Nil when nobody uses Codex on this Mac.
    static let path: String? = {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex").path
        return FileManager.default.fileExists(atPath: folder) ? folder : nil
    }()

    static var folder: HelperClaudeFolder? {
        path.map { path in
            let text = try? String(contentsOfFile: "\(path)/hooks.json", encoding: .utf8)
            return HelperClaudeFolder(path: path, isLocalModel: false, isConnected: text?.contains(marker) == true, agent: .codex)
        }
    }

    /// Tells the notch's own hooks from others.
    private static let marker = "\(LocalSocket.folder.lastPathComponent)/claude.sock"

    /// Goes to the same place as Claude's questions, marked as Codex's. Does nothing while the notch isn't running.
    private static let command = [
        #"s="$HOME/Library/Application Support/\#(marker)""#,
        #"[ -S "$s" ] || exit 0"#,
        "exec 2>/dev/null 3<&0",
        #"{ printf '{"codex":'; cat <&3; printf '}'; } | /usr/bin/nc -U "$s" & p=$!"#,
        #"trap "kill $p" TERM INT HUP"#,
        "wait $p",
        "exit 0",
    ].joined(separator: "; ")

    /// The first waits for an answer. The others only say what's going on, so Codex doesn't wait for them.
    private static let events = ["PermissionRequest", "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop"]

    /// JavaScript, because it keeps the user's own hooks in their order.
    private static let script = """
        (text, command, marker, events, isOn) => {
          const settings = JSON.parse(text);
          const hooks = { ...settings.hooks };
          for (const event of events) {
            const others = (hooks[event] ?? []).filter(entry => !JSON.stringify(entry).includes(marker));
            if (isOn) {
              const hook = event === 'PermissionRequest'
                ? { type: 'command', command, timeout: 600, statusMessage: 'The notch is asking you' }
                : { type: 'command', command, timeout: 5, async: true };
              others.push({ hooks: [hook] });
            }
            if (others.length) hooks[event] = others; else delete hooks[event];
          }
          settings.hooks = hooks;
          return JSON.stringify(settings, null, 2) + '\\n';
        }
        """

    /// Returns what went wrong, or nil.
    static func connect(isOn: Bool) -> String? {
        guard let path else { return "Codex isn't set up on this Mac." }
        let files = FileManager.default
        let file = URL(fileURLWithPath: path).appendingPathComponent("hooks.json").resolvingSymlinksInPath()
        let exists = files.fileExists(atPath: file.path)
        guard let text = exists ? try? String(contentsOf: file, encoding: .utf8) : "{}", let context = JSContext(),
              let result = context.evaluateScript("(\(script))").call(withArguments: [text, command, marker, events, isOn]),
              context.exception == nil, result.isString, let new = result.toString() else { return "Codex's hooks file can't be read, so nothing was changed." }
        do {
            let backup = file.appendingPathExtension("before-notch")
            if exists, !files.fileExists(atPath: backup.path) { try files.copyItem(at: file, to: backup) }
            let permissions = exists ? try files.attributesOfItem(atPath: file.path)[.posixPermissions] : 0o600
            try Data(new.utf8).write(to: file, options: .atomic)
            if let permissions { try files.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path) }
            return nil
        } catch {
            return "Codex's hooks file can't be changed."
        }
    }
}
