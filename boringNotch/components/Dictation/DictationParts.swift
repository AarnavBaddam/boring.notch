//
//  DictationParts.swift
//  boringNotch
//
//  The notch's own sign for dictation, and the menu behind the microphone button.
//

import Defaults
import SwiftUI

/// Five bars that breathe while nobody has said anything yet.
struct DictationMark: View {
    private static let heights: [CGFloat] = [0.32, 0.66, 1, 0.58, 0.28]

    var body: some View {
        GeometryReader { space in
            HStack(spacing: space.size.width * 0.105) {
                ForEach(Self.heights.indices, id: \.self) { index in
                    Capsule()
                        .fill(.white)
                        .frame(width: space.size.width * 0.1, height: space.size.height * 0.92 * Self.heights[index])
                }
            }
            .frame(width: space.size.width, height: space.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// In the open notch's header, as long as there's someone to listen.
struct DictationButton: View {
    @ObservedObject private var dictation = DictationMonitor.shared
    @Default(.dictationInNotch) private var isOn
    @Default(.dictationSource) private var source
    @Default(.dictationKey) private var key

    var body: some View {
        if isOn && (source != DictationMonitor.appID || dictation.isReachable) {
            HeaderButton(symbol: "mic.fill", label: hint.map { "Dictate (\($0))" } ?? "Dictate", action: dictation.begin)
                .contextMenu { DictationMenu() }
        }
    }

    private var hint: String? {
        switch source {
        case DictationMonitor.appID: dictation.shortcut
        case DictationSource.notch, DictationSource.server: key.short
        default: DictationApp.with(id: source)?.name
        }
    }
}

private struct DictationMenu: View {
    @ObservedObject private var dictation = DictationMonitor.shared

    var body: some View {
        Button("Start dictation", action: dictation.begin)
        if let provider = DictationSource.provider {
            if provider is DictationEngine {
                Button("Copy the last dictation", action: DictationEngine.shared.copyLast)
                    .disabled(DictationEngine.shared.lastText == nil)
            }
        } else {
            Button("Ask assistant", action: dictation.askAssistant)
            Button("Start meeting recording", action: dictation.startMeeting)
        }
        Divider()
        Button("Dictation settings…") { SettingsWindowController.shared.showWindow(page: "Dictation") }
    }
}
