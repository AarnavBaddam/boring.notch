//
//  HoverButton.swift
//  boringNotch
//
//  Created by Kraigo on 04.09.2024.
//

import SwiftUI

struct HoverButton: View {
    var icon: String
    var iconColor: Color = .white;
    var scale: Image.Scale = .medium
    var action: () -> Void
    var contentTransition: ContentTransition = .symbolEffect;
    
    @State private var isHovering = false

    var body: some View {
        let size = CGFloat(scale == .large ? 40 : 30)
        
        Button(action: action) {
            Rectangle()
                .fill(.clear)
                .contentShape(Rectangle())
                .frame(width: size, height: size)
                .overlay {
                    Capsule()
                        .fill(isHovering ? Color.gray.opacity(0.2) : .clear)
                        .frame(width: size, height: size)
                        .overlay {
                            Image(systemName: icon)
                                .foregroundColor(iconColor)
                                .contentTransition(contentTransition)
                                .scaleEffect(isHovering ? 1.1 : 1)
                                .font(scale == .large ? .largeTitle : .body)
                        }
                }
        }
        .buttonStyle(.pressable(0.82))
        .animation(Motion.quick, value: icon)
        .animation(Motion.quick, value: iconColor)
        .onHover { hovering in
            withAnimation(Motion.hover) {
                isHovering = hovering
            }
        }
    }
}
