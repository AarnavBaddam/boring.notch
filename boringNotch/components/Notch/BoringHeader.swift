//
//  BoringHeader.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 04/08/24.
//

import Defaults
import SwiftUI

struct BoringHeader: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @StateObject var tvm = ShelfStateViewModel.shared
    @ObservedObject private var dictation = DictationMonitor.shared
    @Default(.dictationInNotch) private var dictationInNotch

    var body: some View {
        HStack(spacing: 0) {
            HStack {
                if coordinator.alwaysShowTabs || (!tvm.isEmpty && Defaults[.boringShelf]) {
                    TabSelectionView()
                } else if vm.notchState == .open {
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .zIndex(2)

            if vm.notchState == .open {
                Rectangle()
                    .fill(NSScreen.screen(withUUID: coordinator.selectedScreenUUID)?.safeAreaInsets.top ?? 0 > 0 ? .black : .clear)
                    .frame(width: vm.closedNotchSize.width)
                    .mask {
                        NotchShape()
                    }
            }

            HStack(spacing: 4) {
                if vm.notchState == .open {
                    if Defaults[.showMirror] {
                        HeaderButton(symbol: "web.camera", label: "Camera") {
                            vm.toggleCameraPreview()
                        }
                    }
                    // What a click on OpenWhispr's circle does, and its menu.
                    if dictationInNotch && dictation.isReachable {
                        HeaderButton(symbol: "mic.fill", label: dictation.shortcut.map { "Dictate (\($0))" } ?? "Dictate") {
                            dictation.begin()
                        }
                        .contextMenu {
                            Button("Start dictation", action: dictation.begin)
                            Button("Ask assistant", action: dictation.askAssistant)
                            Button("Start meeting recording", action: dictation.startMeeting)
                        }
                    }
                    if Defaults[.settingsIconInNotch] {
                        HeaderButton(symbol: "gear", label: "Settings", turn: 60) {
                            SettingsWindowController.shared.showWindow()
                        }
                    }
                    if Defaults[.showBatteryIndicator] {
                        BoringBatteryView(
                            batteryWidth: 30,
                            isCharging: batteryModel.isCharging,
                            isInLowPowerMode: batteryModel.isInLowPowerMode,
                            isPluggedIn: batteryModel.isPluggedIn,
                            levelBattery: batteryModel.levelBattery,
                            maxCapacity: batteryModel.maxCapacity,
                            timeToFullCharge: batteryModel.timeToFullCharge,
                            isForNotification: false
                        )
                    }
                }
            }
            .font(.system(.headline, design: .rounded))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .zIndex(2)
        }
        .foregroundColor(.gray)
        .environmentObject(vm)
    }
}

private struct HeaderButton: View {
    let symbol: String
    let label: String
    /// How far the symbol turns while the pointer is over it.
    var turn: Double = 0
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .imageScale(.medium)
                .foregroundStyle(.white)
                .rotationEffect(.degrees(isHovering && !Motion.isReduced ? turn : 0))
                .scaleEffect(isHovering ? 1.08 : 1)
                .frame(width: 30, height: 30)
                .background(Circle().fill(.white.opacity(isHovering ? 0.12 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.pressable(0.86))
        .onHover { isHovering = $0 }
        .animation(Motion.hover, value: isHovering)
        .help(label)
        .accessibilityLabel(label)
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel())
}
