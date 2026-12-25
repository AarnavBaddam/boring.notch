//
//  FeedReader.swift
//  boringNotch
//
//  Reads RSS, RDF and Atom.
//

import Foundation

struct NewsItem: Codable, Hashable {
    let title: String
    /// The publisher's own words about it, often empty.
    let text: String
    let link: URL
    let publisher: String
    let date: Date?
    let image: URL?
    /// Its place in the feed. Editors put first what matters most.
    let place: Int
}

enum FeedReader {
    enum Problem: LocalizedError {
        case address, noFeed

        var errorDescription: String? {
            switch self {
            case .address: "That isn't a web address."
            case .noFeed: "There's no news feed at this address."
            }
        }
    }

    private static let http: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 12
        settings.httpAdditionalHeaders = ["Accept": "application/rss+xml, application/atom+xml, application/xml;q=0.9, text/html;q=0.8"]
        return URLSession(configuration: settings)
    }()

    /// Empty when the publisher can't be reached. The others make up for it.
    static func items(from feed: NewsFeed) async -> [NewsItem] {
        guard let (data, response) = try? await http.data(from: feed.url), (response as? HTTPURLResponse)?.statusCode ?? 200 == 200 else { return [] }
        return FeedParser(data, publisher: feed.publisher, base: feed.url).items
    }

    /// For a feed of the user's own. Takes the address of the feed or of the page it belongs to.
    static func find(_ address: String) async throws -> NewsFeed {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.host()?.contains(".") == true else { throw Problem.address }
        let (data, response) = try await http.data(from: url)
        if let feed = feed(in: data, at: response.url ?? url) { return feed }
        // Pages name their feed in a link that browsers used to show.
        let page = String(decoding: data.prefix(400_000), as: UTF8.self)
        for tag in page.matches(of: #/<link\b[^>]*>/#.ignoresCase()).map({ String($0.output) }) where tag.contains(#/application/(rss|atom)\+xml/#.ignoresCase()) {
            guard let match = tag.firstMatch(of: #/href\s*=\s*["']([^"']+)["']/#.ignoresCase()),
                  let link = URL(string: String(match.1).decodingEntities, relativeTo: response.url ?? url)?.absoluteURL,
                  let (data, _) = try? await http.data(from: link), let feed = feed(in: data, at: link) else { continue }
            return feed
        }
        throw Problem.noFeed
    }

    private static func feed(in data: Data, at url: URL) -> NewsFeed? {
        let parser = FeedParser(data, publisher: "", base: url)
        guard !parser.items.isEmpty else { return nil }
        // "Example News - Latest headlines" is more than a name.
        let name = parser.title.components(separatedBy: [" - ", " | ", " – ", " — ", ": "].first { parser.title.contains($0) } ?? "\n")[0]
        return NewsFeed(publisher: name.isEmpty ? url.host() ?? "My feed" : String(name.prefix(40)), url: url)
    }
}

final class FeedParser: NSObject, XMLParserDelegate {
    private(set) var title = ""
    private(set) var items: [NewsItem] = []

    private let publisher: String
    private let base: URL
    private var fields: [String: String]?
    private var link: String?
    private var image: (address: String, width: Int)?
    private var text = ""

    init(_ data: Data, publisher: String, base: URL) {
        (self.publisher, self.base) = (publisher, base)
        super.init()
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        text = ""
        switch name {
        case "item", "entry": (fields, link, image) = ([:], nil, nil)
        case "link":
            // Atom keeps the address in an attribute, and may have several.
            if let address = attributes["href"], attributes["rel"] ?? "alternate" == "alternate", link == nil { link = address }
        case "media:thumbnail", "media:content", "enclosure":
            guard fields != nil, let address = attributes["url"] else { return }
            let type = attributes["type"] ?? attributes["medium"] ?? ""
            guard name == "media:thumbnail" || type.hasPrefix("image") || (type.isEmpty && address.contains(#/\.(jpe?g|png|webp)/#)) else { return }
            // The smallest one that's still sharp.
            let width = attributes["width"].flatMap(Int.init) ?? 500
            if let image, (image.width >= 160) == (width >= 160) ? image.width <= width : image.width >= 160 { return }
            image = (address, width)
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA data: Data) { text += String(decoding: data, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        defer { text = "" }
        guard fields != nil else {
            if name == "title", title.isEmpty { title = text.plainText }
            return
        }
        switch name {
        case "item", "entry": add()
        case "link": if link == nil, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { link = text }
        default: if fields?[name] == nil { fields?[name] = text }
        }
    }

    private func add() {
        defer { fields = nil }
        guard let fields, let title = fields["title"]?.plainText, !title.isEmpty,
              let link = URL(string: (link ?? fields["guid"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: base)?.absoluteURL,
              link.scheme?.hasPrefix("http") == true else { return }
        let words = (fields["description"] ?? fields["summary"] ?? fields["content"] ?? "").plainText
        let date = ["pubDate", "published", "dc:date", "updated"].lazy.compactMap { fields[$0] }.compactMap(Self.date).first
        items.append(NewsItem(title: title, text: words == title ? "" : words.beginning(400), link: link, publisher: publisher, date: date,
                              image: image.flatMap { URL(string: $0.address, relativeTo: base)?.absoluteURL }, place: items.count))
    }

    // MARK: - Dates

    private static let formats: [DateFormatter] = ["EEE, d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss zzz", "EEE, d MMM yyyy HH:mm Z", "d MMM yyyy HH:mm:ss Z"].map {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = $0
        return format
    }

    private static func date(_ text: String) -> Date? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? formats.lazy.compactMap { $0.date(from: text) }.first
    }
}

// MARK: - Text

extension String {
    /// Without tags, entities and line breaks.
    var plainText: String {
        replacing(#/<(script|style)\b.*?</\1>/#.dotMatchesNewlines().ignoresCase(), with: " ")
            .replacing(#/<[^>]*>/#, with: " ").decodingEntities
            // Some feeds pack their markup in twice.
            .replacing(#/</?[a-z][^>]*>/#, with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacing(#/\s*(Continue reading|Read more|Read full article|The post .* appeared first on).*$/#, with: "")
    }

    var decodingEntities: String {
        guard contains("&") else { return self }
        return replacing(#/&(\#x?[0-9a-fA-F]+|[a-zA-Z]+[0-9]*);/#) { match -> String in
            let name = match.1
            if name.hasPrefix("#") {
                let isHex = name.hasPrefix("#x") || name.hasPrefix("#X")
                return UInt32(name.dropFirst(isHex ? 2 : 1), radix: isHex ? 16 : 10).flatMap(Unicode.Scalar.init).map { String($0) } ?? ""
            }
            return Self.entities[String(name)] ?? String(match.0)
        }
    }

    private static let entities = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "ndash": "–", "mdash": "—",
        "hellip": "…", "middot": "·", "bull": "•", "euro": "€", "pound": "£", "cent": "¢", "yen": "¥", "deg": "°", "copy": "©", "reg": "®", "trade": "™", "frac12": "½",
        "eacute": "é", "egrave": "è", "ecirc": "ê", "aacute": "á", "agrave": "à", "acirc": "â", "atilde": "ã", "auml": "ä", "aring": "å", "ccedil": "ç", "iacute": "í",
        "ntilde": "ñ", "oacute": "ó", "ocirc": "ô", "otilde": "õ", "ouml": "ö", "oslash": "ø", "uacute": "ú", "uuml": "ü", "szlig": "ß", "Eacute": "É", "Ouml": "Ö", "Uuml": "Ü", "Auml": "Ä",
    ]

    /// Cut after a sentence, or after a word if the first sentence is longer than that.
    func beginning(_ length: Int) -> String {
        guard count > length else { return self }
        let start = prefix(length)
        if let end = start.lastIndex(where: { ".!?".contains($0) }), distance(from: startIndex, to: end) > length / 3 { return String(start[...end]) }
        return (start.lastIndex(of: " ").map { String(start[..<$0]) } ?? String(start)) + "…"
    }
}
