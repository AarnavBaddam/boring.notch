//
//  AgentKind.swift
//  boringNotch
//
//  Who does the work: Claude, Codex, or a model on this Mac.
//

import SwiftUI

enum AgentKind: String, CaseIterable, Identifiable {
    case claude, codex, localModel

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .localModel: "Local model"
        }
    }

    /// In a sentence: "What should Codex do instead?"
    var name: String { self == .codex ? "Codex" : "Claude" }

    var color: Color {
        switch self {
        case .claude: .claude
        case .codex: .codex
        case .localModel: .localModel
        }
    }
}

extension Color {
    static let codex = Color(red: 0.6, green: 0.65, blue: 1)
}

extension HelperAgent {
    var kind: AgentKind { self == .codex ? .codex : .claude }
}

extension HelperClaudeSession {
    var kind: AgentKind { agent == .codex ? .codex : isLocalModel ? .localModel : .claude }

    /// "Codex · Terminal"
    var placeTitle: String {
        let place = kind == .codex && place == .app ? "ChatGPT app" : place.title
        return kind == .claude ? place : "\(kind.title) · \(place)"
    }
}

extension HelperClaudeRequest {
    var kind: AgentKind { agent == .codex ? .codex : isLocalModel ? .localModel : .claude }
}

extension HelperClaudeFolder {
    var kind: AgentKind { agent == .codex ? .codex : isLocalModel ? .localModel : .claude }
}

/// Codex's sign: a prompt with its cursor, which blinks while it works.
struct CodexSign: View {
    var isWorking = false
    private static let blink = 0.53

    var body: some View {
        if isWorking && !Motion.isReduced {
            TimelineView(.periodic(from: .now, by: Self.blink)) { context in
                sign(isCursorOn: Int(context.date.timeIntervalSinceReferenceDate / Self.blink).isMultiple(of: 2))
            }
        } else {
            sign(isCursorOn: true)
        }
    }

    private func sign(isCursorOn: Bool) -> some View {
        GeometryReader { space in
            let size = min(space.size.width, space.size.height), line = StrokeStyle(lineWidth: size * 0.15, lineCap: .round, lineJoin: .round)
            Path { path in
                path.addLines([CGPoint(x: 0.14, y: 0.24), CGPoint(x: 0.42, y: 0.5), CGPoint(x: 0.14, y: 0.76)].map { CGPoint(x: $0.x * size, y: $0.y * size) })
            }
            .stroke(Color.codex, style: line)
            Path { path in
                path.addLines([CGPoint(x: 0.56 * size, y: 0.78 * size), CGPoint(x: 0.88 * size, y: 0.78 * size)])
            }
            .stroke(Color.codex.opacity(isCursorOn ? 1 : 0.15), style: line)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
