//
//  TabButton.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-24.
//

import SwiftUI

struct TabButton: View {
    let label: String
    /// Nil for Claude's logo.
    let icon: String?
    let selected: Bool
    var width: CGFloat = 35
    let onClick: () -> Void
    @State private var isHovering = false
    @State private var arrivals = 0

    var body: some View {
        Button(action: onClick) {
            picture
                .brightness(isHovering && !selected ? 0.25 : 0)
                .scaleEffect(selected ? 1 : isHovering ? 1.06 : 0.92)
                .frame(width: width, height: 26)
                .background { Capsule().fill(.white.opacity(isHovering && !selected ? 0.08 : 0)) }
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable(0.86))
        .onHover { isHovering = $0 }
        .animation(Motion.hover, value: isHovering)
        .onChange(of: selected) { if selected && !Motion.isReduced { arrivals += 1 } }
    }

    @ViewBuilder private var picture: some View {
        if let icon {
            Image(systemName: icon).symbolEffect(.bounce, options: .speed(1.4), value: arrivals)
        } else {
            AgentStar()
                .rotationEffect(.degrees(360 * Double(arrivals)))
                .animation(.spring(duration: 0.8, bounce: 0.25), value: arrivals)
        }
    }
}

#Preview {
    TabButton(label: "Home", icon: "tray.fill", selected: true) {
        print("Tapped")
    }
}
