//
//  ClaudeSettings.swift
//  BoringNotchXPCHelper
//
//  Claude Code's own settings, where the hook that calls the notch goes.
//

import Foundation
import JavaScriptCore

enum ClaudeSettings {
    /// Claude's own folder and the one the local model uses, as far as they exist.
    static let paths: [(path: String, isLocalModel: Bool)] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [(home.appendingPathComponent(".claude").path, false), (home.appendingPathComponent("llm/claude-config").path, true)]
            .filter { FileManager.default.fileExists(atPath: $0.0) }
    }()

    static var folders: [HelperClaudeFolder] {
        paths.map { entry in
            let text = try? String(contentsOfFile: "\(entry.path)/settings.json", encoding: .utf8)
            return HelperClaudeFolder(path: entry.path, isLocalModel: entry.isLocalModel, isConnected: text?.contains(marker) == true)
        }
    }

    /// Whether a file belongs to the local model's sessions.
    static func isLocalModel(_ file: String) -> Bool {
        paths.contains { $0.isLocalModel && file.hasPrefix($0.path + "/") }
    }

    /// Tells the notch's own hook from others.
    private static let marker = "\(LocalSocket.folder.lastPathComponent)/claude.sock"

    /// Does nothing when the notch isn't running, or for runs nobody watches: those refuse by themselves. An answer given
    /// in Claude doesn't end it, so `ClaudeRequests` looks for that.
    private static let command = [
        #"case "$CLAUDE_CODE_ENTRYPOINT" in sdk*) exit 0;; esac"#,
        #"s="$HOME/Library/Application Support/\#(marker)""#,
        #"[ -S "$s" ] || exit 0"#,
        "exec 2>/dev/null",
        #"/usr/bin/nc -U "$s" <&0 & p=$!"#,
        #"trap "kill $p" TERM INT HUP"#,
        "wait $p",
        "exit 0",
    ].joined(separator: "; ")

    /// JavaScript, because it keeps the user's own settings in their order.
    private static let script = """
        (text, command, marker, isOn) => {
          const settings = JSON.parse(text);
          const others = (settings.hooks?.PermissionRequest ?? []).filter(entry => !JSON.stringify(entry).includes(marker));
          if (isOn) others.push({ hooks: [{ type: 'command', command, timeout: 86400 }] });
          settings.hooks = { ...settings.hooks, PermissionRequest: others };
          if (!others.length) delete settings.hooks.PermissionRequest;
          if (!Object.keys(settings.hooks).length) delete settings.hooks;
          return JSON.stringify(settings, null, 2) + '\\n';
        }
        """

    /// Returns what went wrong, or nil.
    static func connect(_ folder: String, isOn: Bool) -> String? {
        guard paths.contains(where: { $0.path == folder }) else { return "That isn't one of Claude's folders." }
        let files = FileManager.default
        // It may be a link into a folder of dotfiles.
        let file = URL(fileURLWithPath: folder).appendingPathComponent("settings.json").resolvingSymlinksInPath()
        let exists = files.fileExists(atPath: file.path)
        let unreadable = "Claude's settings file can't be read, so nothing was changed."

        guard let text = exists ? try? String(contentsOf: file, encoding: .utf8) : "{}", let context = JSContext(),
              let result = context.evaluateScript("(\(script))").call(withArguments: [text, command, marker, isOn]),
              context.exception == nil, result.isString, let new = result.toString() else { return unreadable }

        do {
            let backup = file.appendingPathExtension("before-notch")
            if exists, !files.fileExists(atPath: backup.path) { try files.copyItem(at: file, to: backup) }
            let permissions = exists ? try files.attributesOfItem(atPath: file.path)[.posixPermissions] : 0o600
            try Data(new.utf8).write(to: file, options: .atomic)
            if let permissions { try files.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path) }
            return nil
        } catch {
            return "Claude's settings file can't be changed."
        }
    }
}
