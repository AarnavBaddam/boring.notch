//
//  AccessibilityStatus.swift
//  boringNotch
//
//  Whether macOS lets the notch use Accessibility, kept current while the app runs.
//

import AppKit
import SwiftUI

@MainActor
final class AccessibilityStatus: ObservableObject {
    static let shared = AccessibilityStatus()

    @Published private(set) var isGranted = false
    private var poll: Task<Void, Never>?

    private init() {}

    /// macOS doesn't announce changes, so look often until access is given and now and then afterwards.
    func start() {
        guard poll == nil else { return }
        poll = Task {
            while !Task.isCancelled {
                await check()
                try? await Task.sleep(for: .seconds(isGranted ? 15 : 2))
            }
        }
    }

    func check() async {
        let granted = await XPCHelperClient.shared.isAccessibilityAuthorized()
        if granted != isGranted { isGranted = granted }
    }

    func request() {
        XPCHelperClient.shared.requestAccessibilityAuthorization()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

struct AccessibilityRow: View {
    let purpose: String
    @ObservedObject private var accessibility = AccessibilityStatus.shared

    var body: some View {
        if accessibility.isGranted {
            ConnectionRow(state: .on, title: "Accessibility", detail: "Access is on.") { EmptyView() }
        } else {
            ConnectionRow(
                state: .warning, title: "Accessibility",
                detail: "\(purpose) If the notch is already switched on in System Settings, remove it from the list with the minus button and add it again."
            ) {
                Button("Open System Settings", action: accessibility.request)
            }
        }
    }
}
