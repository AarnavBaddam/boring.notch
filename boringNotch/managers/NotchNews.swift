//
//  NotchNews.swift
//  boringNotch
//
//  A line that comes down from the closed notch for a few seconds. Opening the notch while it's there leads to what it's about.
//

import SwiftUI

@MainActor
final class NotchNews: ObservableObject {
    static let shared = NotchNews()

    struct Item: Identifiable, Equatable {
        let id = UUID()
        let symbol: String
        var tint = Color.white
        let title: String
        let text: String
        /// Where it's explained.
        var page: NotchViews?
    }

    @Published private(set) var current: Item?
    private var waiting: [Item] = []
    private var end: Task<Void, Never>?

    private init() {}

    /// - Parameter seconds: Long enough to read it, short enough not to be in the way.
    func show(_ item: Item, for seconds: Double = 7) {
        guard current == nil else { return waiting.append(item) }
        withAnimation(Motion.open) { current = item }
        end = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            clear()
        }
    }

    /// The notch is about to open. Returns the page it should open on.
    func take() -> NotchViews? {
        let page = current?.page
        clear()
        return page
    }

    func clear() {
        end?.cancel()
        guard current != nil else { return }
        withAnimation(Motion.close) { current = nil }
        guard !waiting.isEmpty else { return }
        let next = waiting.removeFirst()
        Task {
            try? await Task.sleep(for: .seconds(0.6))
            show(next)
        }
    }
}

struct NotchNewsLine: View {
    @ObservedObject private var news = NotchNews.shared

    var body: some View {
        ZStack {
            if let item = news.current {
                HStack(spacing: 6) {
                    Image(systemName: item.symbol).foregroundStyle(item.tint).fontWeight(.semibold)
                    Text(item.title).fontWeight(.semibold).foregroundStyle(.white)
                    Text(item.text.count > 60 ? item.text.prefix(58) + "…" : item.text[...]).foregroundStyle(.white.opacity(0.7))
                }
                .font(.system(size: 12))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.top, 3)
                .padding(.bottom, 9)
                .id(item.id)
                .transition(NotchReveal.transition)
            }
        }
    }
}
