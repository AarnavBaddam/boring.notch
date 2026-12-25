//
//  ClaudeLogo.swift
//  boringNotch
//
//  Claude's logo, drawn from the outline in the Claude app.
//

import SwiftUI

extension Color {
    static let claude = Color(red: 217 / 255, green: 119 / 255, blue: 87 / 255)
    static let localModel = Color(red: 0.36, green: 0.74, blue: 0.78)
}

struct ClaudeLogo: Shape {
    /// Sends waves around the rays; 1 brings each to where the next one was. Nil for the logo as it is.
    var wave: Double?

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 100
        return Path { path in
            path.addLines(Self.outline.map { point in
                var x = point.x - Self.center.x, y = point.y - Self.center.y
                let radius = hypot(x, y)
                if let wave, radius > Self.core {
                    let height = 0.76 + 0.24 * cos(3 * atan2(y, x) - 2 * .pi * wave)
                    let shorter = (Self.core + (radius - Self.core) * height) / radius
                    x *= shorter
                    y *= shorter
                }
                return CGPoint(x: rect.midX + x * scale, y: rect.midY + y * scale)
            })
            path.closeSubpath()
        }
    }

    /// Where the rays meet, and how far around it nothing moves.
    private static let center = CGPoint(x: 49, y: 50), core = 15.0

    /// In a box of 100 by 100: x and y in turn.
    private static let outline: [CGPoint] = {
        let numbers: [Double] = [
            19.6, 66.5,  39.3, 55.5,  39.6, 54.5,  39.3, 54,  38.3, 54,  35, 53.8,  23.8, 53.5,  14, 53,  4.5, 52.5,  2.1, 52,
            0, 49,  0.2, 47.5,  2.2, 46.2,  5.1, 46.4,  11.4, 46.9,  20.9, 47.5,  27.8, 47.9,  38, 49.1,  39.6, 49.1,
            39.8, 48.4,  39.3, 48,  38.9, 47.6,  29, 41,  18.4, 34,  12.8, 29.9,  9.8, 27.9,  8.3, 25.9,  7.7, 21.7,
            10.4, 18.7,  14.1, 19,  15, 19.2,  18.7, 22.1,  26.7, 28.2,  37, 36,  38.5, 37.2,  39.1, 36.8,  39.2, 36.5,
            38.5, 35.4,  33, 25,  27, 14.6,  24.3, 10.3,  23.6, 7.7,  23.4, 6.7,  23.2, 5.7,  23.2, 4.7,  26.2, 0.5,  28, 0,
            32.2, 0.6,  33.8, 2,  36.4, 8,  40.5, 17.3,  47, 29.9,  49, 33.7,  50, 37.1,  50.3, 38.1,  51, 38.1,  51, 37.6,
            51.5, 30.4,  52.5, 21.7,  53.5, 10.5,  53.8, 7.3,  55.4, 3.5,  58.4, 1.5,  61, 2.6,  63, 5.5,  62.7, 7.3,
            61.6, 15,  59, 27.1,  57.5, 35.3,  58.4, 35.3,  59.4, 34.2,  63.5, 28.8,  70.4, 20.2,  73.4, 16.7,  77, 13,
            79.3, 11.2,  83.6, 11.2,  86.7, 15.9,  85.3, 20.8,  80.9, 26.4,  77.2, 31.1,  71.9, 38.2,  68.7, 43.9,  69, 44.3,
            69.7, 44.3,  81.7, 41.7,  88.1, 40.6,  95.7, 39.3,  99.2, 40.9,  99.6, 42.5,  98.2, 45.9,  90, 47.9,  80.4, 49.9,
            66.1, 53.2,  66.1, 53.6,  72.5, 54.2,  75.3, 54.4,  82.1, 54.4,  94.7, 55.4,  98, 57.4,  99.9, 60.1,  99.6, 62.1,
            94.5, 64.7,  87.7, 63.1,  71.7, 59.3,  66.3, 58,  65.5, 58,  65.5, 58.4,  70.1, 62.9,  78.4, 70.4,  89, 80.1,
            89.5, 82.5,  88.2, 84.5,  86.8, 84.3,  77.6, 77.3,  74, 74.3,  66, 67.5,  65.5, 67.5,  65.5, 68.2,  67.3, 70.9,
            77.1, 85.6,  77.6, 90.1,  76.9, 91.5,  74.3, 92.5,  71.6, 91.9,  65.8, 83.9,  59.8, 74.9,  55.1, 66.7,
            54.6, 67.1,  51.7, 97.3,  50.4, 98.8,  47.4, 100,  44.9, 98,  43.5, 95,  44.9, 88.8,  46.5, 80.8,  47.8, 74.4,
            49, 66.5,  49.7, 63.9,  49, 63.7,  43, 72,  34, 84.3,  26.8, 91.9,  25.1, 92.6,  22.1, 91.1,  22.4, 88.3,  24, 86,
            34, 73.2,  40, 65.3,  44, 60.7,  43.9, 60.2,  43.6, 60.2,  17.2, 77.4,  12.5, 78,  10.5, 76,  10.7, 73,  11.7, 72,
            19.7, 66.5
        ]
        return stride(from: 0, to: numbers.count, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
    }()
}

/// The sign of whoever does the work: Claude's logo, in another colour for the local model, or Codex's prompt. It moves while they work.
struct AgentStar: View {
    var isWorking = false
    var kind = AgentKind.claude
    var size: CGFloat = 15

    var body: some View {
        Group {
            if kind == .codex {
                CodexSign(isWorking: isWorking)
            } else if isWorking && !Motion.isReduced {
                MovingLogo(color: NSColor(kind.color))
            } else {
                ClaudeLogo().fill(kind.color)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Left to Core Animation. In SwiftUI each step would have the whole window worked out again.
private struct MovingLogo: NSViewRepresentable {
    let color: NSColor

    func makeNSView(context: Context) -> LogoView { LogoView() }
    func updateNSView(_ view: LogoView, context: Context) { view.shape.fillColor = color.cgColor }

    final class LogoView: NSView {
        let shape = CAShapeLayer()

        override var isFlipped: Bool { true }

        /// Clicks are for the row it's in.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            wantsLayer = true
            layer?.addSublayer(shape)
            // Outside of a window it loses its animation.
            move()
        }

        override func layout() {
            super.layout()
            if shape.frame != bounds { move() }
        }

        private func move() {
            guard let window, !bounds.isEmpty else { return }
            let steps = (0...12).map { ClaudeLogo(wave: Double($0) / 12).path(in: bounds).cgPath }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shape.frame = bounds
            shape.contentsScale = window.backingScaleFactor
            shape.path = steps[0]
            CATransaction.commit()

            let wave = CAKeyframeAnimation(keyPath: "path")
            wave.values = steps
            wave.duration = 1.1
            wave.repeatCount = .infinity
            // All of them started long ago, so they move together.
            wave.beginTime = 1
            wave.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 60, preferred: 30)
            shape.add(wave, forKey: "wave")
        }
    }
}
