//
//  TabSelectionView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-25.
//

import Defaults
import SwiftUI

struct TabModel: Identifiable {
    var id: String { label }
    let label: String
    /// Nil for Claude's logo.
    let icon: String?
    let view: NotchViews
}

let tabs = [
    TabModel(label: "Home", icon: "house.fill", view: .home),
    TabModel(label: "Brief", icon: "newspaper.fill", view: .brief),
    TabModel(label: "Calendar", icon: "calendar", view: .calendar),
    TabModel(label: "Agents", icon: nil, view: .agents),
    TabModel(label: "Shelf", icon: "tray.fill", view: .shelf),
    TabModel(label: "Display", icon: "sun.max.fill", view: .display),
    TabModel(label: "Stay awake", icon: "cup.and.saucer.fill", view: .awake),
    TabModel(label: "Windows", icon: "macwindow.on.rectangle", view: .windows)
]

struct TabSelectionView: View {
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject private var displayManager = ExternalDisplayManager.shared
    @Default(.boringShelf) private var boringShelf
    @ObservedObject private var agents = AgentMonitor.shared
    @ObservedObject private var brief = BriefMonitor.shared
    @Default(.showBriefTab) private var showBriefTab
    @Default(.showCalendarTab) private var showCalendarTab
    @Default(.showAgentsTab) private var showAgentsTab
    @Default(.showDisplayTab) private var showDisplayTab
    @Default(.showAwakeTab) private var showAwakeTab
    @Default(.showWindowsTab) private var showWindowsTab
    @Namespace var animation

    private var visibleTabs: [TabModel] {
        tabs.filter { tab in
            switch tab.view {
            case .home: true
            case .brief: showBriefTab
            case .calendar: showCalendarTab
            case .agents: showAgentsTab && agents.isInstalled
            case .shelf: boringShelf
            case .display: showDisplayTab && !displayManager.displays.isEmpty
            case .awake: showAwakeTab
            case .windows: showWindowsTab
            }
        }
    }

    /// Narrow enough for every tab to fit in one line beside the camera.
    private var tabWidth: CGFloat { visibleTabs.count > 7 ? 24 : visibleTabs.count > 6 ? 27 : visibleTabs.count > 5 ? 31 : 35 }

    var body: some View {
        HStack(spacing: 0) {
            // Home on its own is not a choice, so show nothing.
            ForEach(visibleTabs.count > 1 ? visibleTabs : []) { tab in
                let isSelected = tab.view == coordinator.currentView
                TabButton(label: tab.label, icon: tab.icon, selected: isSelected, width: tabWidth) {
                    coordinator.show(tab.view)
                }
                .foregroundStyle(isSelected ? .white : .gray)
                .overlay(alignment: .topTrailing) {
                    if (tab.view == .agents && !agents.alerts.isEmpty) || (tab.view == .brief && brief.isUnread) {
                        Circle().fill(tab.view == .agents ? .orange : Color.effectiveAccent)
                            .frame(width: 7, height: 7).offset(x: tabWidth < 27 ? -1 : -4, y: 3).transition(.scale)
                    }
                }
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color(nsColor: .secondarySystemFill))
                            .matchedGeometryEffect(id: "capsule", in: animation)
                    }
                }
                .help(tab.label)
                .accessibilityLabel(tab.label)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(Motion.tab, value: visibleTabs.map(\.label))
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel())
}
