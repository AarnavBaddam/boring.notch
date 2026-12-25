//
//  NewsSorter.swift
//  boringNotch
//
//  Finds the same story in several feeds and decides what comes first: what many publishers have near the top.
//

import Foundation

struct NewsStory: Codable, Identifiable, Equatable {
    var id: String { main.link.absoluteString }
    let topic: NewsTopic?
    /// One for each article about it. The first is the one to show.
    let items: [NewsItem]

    var main: NewsItem { items[0] }
    /// Each once, in order.
    var publishers: [String] { items.map(\.publisher).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    var image: URL? { main.image ?? items.lazy.compactMap(\.image).first }
    var date: Date? { items.compactMap(\.date).max() }
}

enum NewsSorter {
    /// What can't be read isn't a headline.
    private static let unwanted = #/^(watch|listen|video|live|podcast|photos?|in pictures|quiz|crossword|wordle|connections|newsletter|news wrap|the papers|morning briefing)\b|\b(hints|answers|horoscope|coupon|promo codes?|best deals?|deals? of the|livestream|live updates?)\b/#.ignoresCase()

    static func stories(from feeds: [(topic: NewsTopic?, items: [NewsItem])], since start: Date, atMost most: Int) -> [NewsStory] {
        var seen: Set<URL> = [], found: [(topic: NewsTopic?, item: NewsItem)] = []
        for feed in feeds {
            for item in feed.items.prefix(30) where item.date ?? .now > start && item.title.count > 12 && !item.title.contains(unwanted) {
                if seen.insert(item.link).inserted { found.append((feed.topic, item)) }
            }
        }
        let vectors = vectors(for: found.map(\.item))
        var groups: [[Int]] = []
        for index in found.indices.sorted(by: { found[$0].item.place < found[$1].item.place }) {
            let best = groups.indices.map { group in (group, closeness(of: index, to: groups[group], vectors)) }.max { $0.1 < $1.1 }
            if let best, best.1 > 0.3 { groups[best.0].append(index) } else { groups.append([index]) }
        }
        // Two halves of one story, each started by an article that had little in common with the other.
        for index in groups.indices.reversed() {
            guard let other = groups[..<index].firstIndex(where: { group in average(groups[index], group, vectors) > 0.2 }) else { continue }
            groups[other] += groups.remove(at: index)
        }

        let ranked = groups.map { group -> (story: NewsStory, score: Double) in
            let items = group.map { found[$0].item }
            var byPublisher: [String: Double] = [:]
            for item in items { byPublisher[item.publisher] = max(byPublisher[item.publisher] ?? 0, 1 / (1 + Double(item.place) * 0.15)) }
            // The one that has most in common with the others tells best what it's about.
            // An older one may be behind with its facts.
            let newest = items.compactMap(\.date).max() ?? .now
            let ordered = group.map { index -> (item: NewsItem, value: Double) in
                let item = found[index].item, delay = min(12, newest.timeIntervalSince(item.date ?? newest) / 3600)
                return (item, value(item) + average([index], group, vectors) - delay * 0.06)
            }
                .sorted { $0.value > $1.value }.map(\.item)
            let story = NewsStory(topic: found[group[0]].topic, items: ordered)
            let age = max(0, -(story.date ?? .now).timeIntervalSinceNow) / 3600
            return (story, byPublisher.values.reduce(0, +) * exp(-age / 30))
        }
        return mix(ranked, atMost: most)
    }

    private static func value(_ item: NewsItem) -> Double {
        1 / (1 + Double(item.place) * 0.1) + (item.text.count > 60 ? 0.4 : 0) + (item.image == nil ? 0 : 0.15)
    }

    /// Something from every topic, the most from the top stories.
    private static func mix(_ stories: [(story: NewsStory, score: Double)], atMost most: Int) -> [NewsStory] {
        let highest = Dictionary(stories.map { ($0.story.topic, $0.score) }, uniquingKeysWith: max)
        var rest = stories.map { (story: $0.story, score: $0.score / (highest[$0.story.topic] ?? 1) * ($0.story.topic == .top ? 1.4 : 1)) }
        var chosen: [NewsStory] = []
        while chosen.count < most, let index = rest.indices.max(by: { rest[$0].score < rest[$1].score }) {
            let next = rest.remove(at: index).story
            chosen.append(next)
            for index in rest.indices where rest[index].story.topic == next.topic { rest[index].score *= 0.86 }
        }
        return chosen
    }

    // MARK: - How alike two texts are

    private static func closeness(of index: Int, to group: [Int], _ vectors: [[String: Double]]) -> Double {
        let all = group.map { other in dot(vectors[index], vectors[other]) }
        // One that is close to a single article of a large group is usually about something else.
        return (all.max() ?? 0) * 0.6 + all.reduce(0, +) / Double(max(1, all.count)) * 0.4
    }

    private static func average(_ one: [Int], _ other: [Int], _ vectors: [[String: Double]]) -> Double {
        let all = one.flatMap { a in other.filter { $0 != a }.map { b in dot(vectors[a], vectors[b]) } }
        return all.isEmpty ? 0 : all.reduce(0, +) / Double(all.count)
    }

    private static func dot(_ a: [String: Double], _ b: [String: Double]) -> Double {
        let (small, large) = a.count < b.count ? (a, b) : (b, a)
        return small.reduce(0) { $0 + $1.value * (large[$1.key] ?? 0) }
    }

    /// Rare words count for more, names above all.
    private static func vectors(for items: [NewsItem]) -> [[String: Double]] {
        let words = items.map { item in (title: self.words(in: item.title), text: self.words(in: String(item.text.prefix(260)))) }
        var frequency: [String: Double] = [:]
        for entry in words { for word in Set((entry.title + entry.text).map(\.word)) { frequency[word, default: 0] += 1 } }
        return words.map { entry in
            var vector: [String: Double] = [:]
            for (list, weight) in [(entry.title, 1.0), (entry.text, 0.55)] {
                for (word, isName) in list {
                    let rarity = log(Double(items.count + 1) / (frequency[word] ?? 1))
                    vector[word] = max(vector[word] ?? 0, rarity * weight * (isName ? 1.35 : 1))
                }
            }
            let length = vector.values.reduce(0) { $0 + $1 * $1 }.squareRoot()
            return length > 0 ? vector.mapValues { $0 / length } : vector
        }
    }

    static func words(in text: String) -> [(word: String, isName: Bool)] {
        text.replacing(#/['’]s\b/#, with: "").split { !$0.isLetter && !$0.isNumber }.compactMap { part in
            let word = part.lowercased()
            guard word.count > 2 || part.allSatisfy(\.isNumber) || part.allSatisfy(\.isUppercase), !common.contains(word) else { return nil }
            // "strikes" and "strike" are the same.
            let stem = word.count > 4 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
            return (stem, part.first?.isUppercase == true)
        }
    }

    private static let common = Set("""
        the and for with from that this these those are was were has have had not but his her its their our your you she they them him who whom what when where why how will would could \
        should can may might must into onto over under after before during about against between through than then there here more most less least very just also only even still again \
        new news says said say saying told tells tell according report reports reported year years day days week weeks month months today yesterday tomorrow monday tuesday wednesday \
        thursday friday saturday sunday first last next two three four five one all any some many much each every other another such being been made make makes making get gets got \
        people man woman men women time way back out off down near amid while since until because as at by in is it of on or to up an be do we he so if no us my me am
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}
