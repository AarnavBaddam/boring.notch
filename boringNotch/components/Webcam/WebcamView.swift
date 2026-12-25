//
//  WebcamView.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 19/08/24.
//

import AVFoundation
import Defaults
import SwiftUI

/// The mirror: the camera's picture, or what keeps it from showing.
struct CameraPreviewView: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var camera = WebcamManager.shared
    @Default(.mirrorShape) private var mirrorShape
    @Default(.cornerRadiusScaling) private var cornerRadiusScaling

    private var shape: RoundedRectangle {
        let radii = MusicPlayerImageSizes.cornerRadiusInset
        return RoundedRectangle(cornerRadius: mirrorShape == .circle ? 100 : cornerRadiusScaling ? radii.opened : radii.closed)
    }

    private var message: (symbol: String, text: String, help: String) {
        switch camera.status {
        case .off, .starting, .on: ("web.camera", "Mirror", "Close the mirror")
        case .blocked: ("exclamationmark.triangle", "Allow the camera", "Open System Settings")
        case .missing: ("web.camera", "No camera found", "Look again")
        case .failed: ("arrow.clockwise", "Try again", "Try again")
        }
    }

    var body: some View {
        Button(action: act) {
            ZStack {
                shape
                    .fill(Color(white: 0.08))
                    .strokeBorder(.white.opacity(0.04), lineWidth: 1)
                if let layer = camera.previewLayer {
                    CameraPicture(picture: layer)
                        .scaleEffect(x: -1)
                        .clipShape(shape)
                        .transition(.opacity)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: message.symbol).font(.system(size: 34)).frame(height: 38)
                        Text(message.text).font(.caption2).multilineTextAlignment(.center).lineLimit(2)
                    }
                    .foregroundStyle(.gray)
                    .padding(8)
                    .id(message.text)
                    .transition(.opacity)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .contentShape(shape)
        }
        .buttonStyle(.pressable(0.97))
        .animation(Motion.value, value: camera.status)
        .help(message.help)
        .accessibilityLabel(message.text)
    }

    private func act() {
        switch camera.status {
        case .blocked:
            guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") else { return }
            NSWorkspace.shared.open(url)
        case .missing, .failed: camera.start()
        case .off, .starting, .on: vm.toggleCameraPreview()
        }
    }
}

private struct CameraPicture: NSViewRepresentable {
    let picture: CALayer

    func makeNSView(context: Context) -> PictureView { PictureView() }
    func updateNSView(_ view: PictureView, context: Context) { view.picture = picture }

    final class PictureView: NSView {
        var picture: CALayer? {
            didSet {
                guard picture !== oldValue else { return }
                oldValue?.removeFromSuperlayer()
                wantsLayer = true
                if let picture { layer?.addSublayer(picture) }
                needsLayout = true
            }
        }

        override func layout() {
            super.layout()
            // It follows the notch at once, without an animation of its own.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture?.frame = bounds
            CATransaction.commit()
        }
    }
}

#Preview {
    CameraPreviewView().environmentObject(BoringViewModel())
}
