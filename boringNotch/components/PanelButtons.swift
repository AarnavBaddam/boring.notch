//
//  PanelButtons.swift
//  boringNotch
//
//  Buttons on the panels that come down from the closed notch.
//

import SwiftUI

struct PanelButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 36
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white.opacity(isHovering ? 1 : 0.75))
                .frame(width: size, height: size)
                .background(Circle().fill(Color(white: isHovering ? 0.16 : 0.1)))
                .overlay(Circle().strokeBorder(Color(white: isHovering ? 0.32 : 0.2)))
                .contentShape(Circle())
        }
        .buttonStyle(.pressable(0.86))
        .animation(Motion.hover, value: isHovering)
        .onHover { isHovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A button with words on it. The one most people want is white.
struct CapsuleButton: View {
    let title: String
    var symbol: String?
    var isMain = false
    var height: CGFloat = 24
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).imageScale(.small).contentTransition(.symbolEffect(.replace)) }
                Text(title).lineLimit(1)
            }
            .font(.system(size: height > 26 ? 13 : 12, weight: isMain ? .semibold : .medium))
            .foregroundStyle(isMain ? .black : .white)
            .padding(.horizontal, height * 0.5)
            .frame(height: height)
            .background(Capsule().fill(.white.opacity(isMain ? (isHovering ? 1 : 0.9) : (isHovering ? 0.24 : 0.14))))
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .opacity(isEnabled ? 1 : 0.4)
        .onHover { isHovering = $0 }
        .animation(Motion.hover, value: isHovering)
        .animation(Motion.value, value: isEnabled)
    }
}
