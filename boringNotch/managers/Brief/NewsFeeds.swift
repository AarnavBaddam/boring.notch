//
//  NewsFeeds.swift
//  boringNotch
//
//  Where the headlines come from: the feeds that newspapers and broadcasters publish for programs like this one.
//

import Defaults
import Foundation

struct NewsFeed: Codable, Hashable, Identifiable, Defaults.Serializable {
    var id: URL { url }
    let publisher: String
    let url: URL

    init(_ publisher: String, _ address: String) { self.init(publisher: publisher, url: URL(string: address)!) }

    init(publisher: String, url: URL) { (self.publisher, self.url) = (publisher, url) }
}

enum NewsTopic: String, CaseIterable, Codable, Identifiable, Defaults.Serializable {
    case top, world, unitedStates, business, technology, science, sport, apple

    var id: String { rawValue }

    var title: String {
        switch self {
        case .top: "Top stories"
        case .world: "World"
        case .unitedStates: "United States"
        case .business: "Business"
        case .technology: "Technology"
        case .science: "Science"
        case .sport: "Sport"
        case .apple: "Apple"
        }
    }

    var symbol: String {
        switch self {
        case .top: "newspaper"
        case .world: "globe"
        case .unitedStates: "building.columns"
        case .business: "chart.line.uptrend.xyaxis"
        case .technology: "cpu"
        case .science: "atom"
        case .sport: "sportscourt"
        case .apple: "macbook"
        }
    }

    var feeds: [NewsFeed] {
        switch self {
        case .top: [
            NewsFeed("BBC", "https://feeds.bbci.co.uk/news/rss.xml"),
            NewsFeed("The New York Times", "https://rss.nytimes.com/services/xml/rss/nyt/HomePage.xml"),
            NewsFeed("NPR", "https://feeds.npr.org/1001/rss.xml"),
            NewsFeed("Al Jazeera", "https://www.aljazeera.com/xml/rss/all.xml"),
            NewsFeed("PBS News", "https://www.pbs.org/newshour/feeds/rss/headlines"),
            NewsFeed("CBS News", "https://www.cbsnews.com/latest/rss/main"),
            NewsFeed("ABC News", "https://abcnews.go.com/abcnews/topstories"),
        ]
        case .world: [
            NewsFeed("BBC", "https://feeds.bbci.co.uk/news/world/rss.xml"),
            NewsFeed("The New York Times", "https://rss.nytimes.com/services/xml/rss/nyt/World.xml"),
            NewsFeed("NPR", "https://feeds.npr.org/1004/rss.xml"),
            NewsFeed("Al Jazeera", "https://www.aljazeera.com/xml/rss/all.xml"),
            NewsFeed("DW", "https://rss.dw.com/rdf/rss-en-all"),
            NewsFeed("France 24", "https://www.france24.com/en/rss"),
        ]
        case .unitedStates: [
            NewsFeed("NPR", "https://feeds.npr.org/1003/rss.xml"),
            NewsFeed("The New York Times", "https://rss.nytimes.com/services/xml/rss/nyt/US.xml"),
            NewsFeed("CBS News", "https://www.cbsnews.com/latest/rss/us"),
            NewsFeed("ABC News", "https://abcnews.go.com/abcnews/usheadlines"),
            NewsFeed("PBS News", "https://www.pbs.org/newshour/feeds/rss/headlines"),
        ]
        case .business: [
            NewsFeed("BBC", "https://feeds.bbci.co.uk/news/business/rss.xml"),
            NewsFeed("The New York Times", "https://rss.nytimes.com/services/xml/rss/nyt/Business.xml"),
            NewsFeed("CNBC", "https://search.cnbc.com/rs/search/combinedcms/view.xml?partnerId=wrss01&id=10001147"),
            NewsFeed("NPR", "https://feeds.npr.org/1006/rss.xml"),
        ]
        case .technology: [
            NewsFeed("BBC", "https://feeds.bbci.co.uk/news/technology/rss.xml"),
            NewsFeed("The Verge", "https://www.theverge.com/rss/index.xml"),
            NewsFeed("Ars Technica", "https://feeds.arstechnica.com/arstechnica/index"),
            NewsFeed("The New York Times", "https://rss.nytimes.com/services/xml/rss/nyt/Technology.xml"),
            NewsFeed("NPR", "https://feeds.npr.org/1019/rss.xml"),
        ]
        case .science: [
            NewsFeed("BBC", "https://feeds.bbci.co.uk/news/science_and_environment/rss.xml"),
            NewsFeed("NPR", "https://feeds.npr.org/1007/rss.xml"),
            NewsFeed("NASA", "https://www.nasa.gov/feed/"),
            NewsFeed("ScienceDaily", "https://www.sciencedaily.com/rss/top/science.xml"),
            NewsFeed("The New York Times", "https://rss.nytimes.com/services/xml/rss/nyt/Science.xml"),
        ]
        case .sport: [
            NewsFeed("BBC Sport", "https://feeds.bbci.co.uk/sport/rss.xml"),
            NewsFeed("ESPN", "https://www.espn.com/espn/rss/news"),
        ]
        case .apple: [
            NewsFeed("MacRumors", "https://feeds.macrumors.com/MacRumors-All"),
            NewsFeed("9to5Mac", "https://9to5mac.com/feed/"),
            NewsFeed("Apple Newsroom", "https://www.apple.com/newsroom/rss-feed.rss"),
        ]
        }
    }
}
