//
//  DictationText.swift
//  boringNotch
//
//  Turns what was heard into what was meant: no "um", the user's own words spelled their way, "new line" as a new line,
//  "at 330" as a time.
//

import Foundation

enum DictationText {
    /// - Parameter isKnown: Whether a word is in the dictionary. Only words that aren't are taken for one of `words` misheard.
    static func clean(_ heard: String, language: String, leavesOutFillers: Bool, words: [String], isKnown: (String) -> Bool) -> String {
        var text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        if leavesOutFillers { text = withoutFillers(text, language: language) }
        text = withOwnWords(text, words: words, isKnown: isKnown)
        if language == "en" { text = withTimes(withLineBreaks(text)) }
        return text
    }

    // MARK: - Fillers

    /// Only sounds that mean nothing else in that language: "um" is a word in German, "er" in many.
    private static let fillers = [
        "en": "u+m+|u+h+|u+h+m+|e+r+m+|h+m+|m+h+m+", "de": "ä+h+|ä+h+m+|ö+h+m*|h+m+", "fr": "e+u+h+|h+e+u+", "nl": "e+h+m*|u+h+m*", "sv": "ö+h+m*|e+h+m*",
        "es": "e+h+m+|m+m+", "it": "e+h+m+|m+m+", "pt": "h+u+m+|e+h+m+",
    ]

    static func withoutFillers(_ text: String, language: String) -> String {
        guard let sounds = fillers[language],
              let search = try? NSRegularExpression(pattern: "(^|[.!?…]\\s+|[,;:]?\\s+)(?:\(sounds))(?![\\p{L}\\p{N}'’-])([,;:]|[.!?…]+)?", options: .caseInsensitive)
        else { return text }
        var result = text
        // One after the other, as two in a row share the space between them.
        while let match = search.firstMatch(in: result, range: NSRange(result.startIndex..., in: result)),
              let whole = Range(match.range, in: result), let before = Range(match.range(at: 1), in: result) {
            let lead = result[before], end = Range(match.range(at: 2), in: result).map { String(result[$0]) } ?? ""
            let startsSentence = whole.lowerBound == result.startIndex || lead.contains { ".!?…".contains($0) }
            let rest = result[whole.upperBound...].drop(while: \.isWhitespace)
            if startsSentence {
                let start = String(result[..<whole.lowerBound]) + (lead.isEmpty ? "" : lead.trimmingCharacters(in: .whitespaces) + " ")
                result = start + rest.prefix(1).uppercased() + rest.dropFirst()
            } else {
                let closing = end.contains { ".!?…".contains($0) } ? end : ""
                result = String(result[..<whole.lowerBound]) + closing + (rest.isEmpty ? "" : " " + rest)
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - The user's own words

    static func withOwnWords(_ text: String, words: [String], isKnown: (String) -> Bool) -> String {
        var result = text
        for word in words.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where word.count > 1 {
            result = spelled(word, in: result)
            if word.count > 3, !word.contains(" ") { result = corrected(word, in: result, isKnown: isKnown) }
        }
        return result
    }

    /// "swift ui" and "Swift Ui" become "SwiftUI".
    private static func spelled(_ word: String, in text: String) -> String {
        let letters = word.filter { !$0.isWhitespace }.map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard let search = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])" + letters.joined(separator: " ?") + "(?![\\p{L}\\p{N}])", options: .caseInsensitive) else { return text }
        return search.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: NSRegularExpression.escapedTemplate(for: word))
    }

    /// "Quen" becomes "Qwen", because the first isn't a word and sounds like the second. "Queen" stays.
    private static func corrected(_ word: String, in text: String, isKnown: (String) -> Bool) -> String {
        guard let search = try? NSRegularExpression(pattern: "[\\p{L}\\p{N}]+") else { return text }
        var result = text
        for match in search.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let heard = String(result[range])
            guard heard != word, heard.count > 2 else { continue }
            // A capital in the middle of a sentence: it was heard as a name, so the dictionary has no say in how it's written.
            let before = result[..<range.lowerBound].last { !$0.isWhitespace }
            let isName = heard.first?.isUppercase == true && before.map { !".!?…:\n".contains($0) } == true
            let isSameName = isName && withoutSilent(heard) == withoutSilent(word)
            guard isSameName || (sound(heard) == sound(word) || isClose(heard, word)) && !isKnown(heard) else { continue }
            result.replaceSubrange(range, with: word)
        }
        return result
    }

    /// "Anne" as "an", "Sarah" as "sara".
    private static func withoutSilent(_ word: String) -> String {
        var letters = word.lowercased().reduce(into: "") { if $0.last != $1 { $0.append($1) } }
        if let last = letters.last, "eh".contains(last), letters.count > 2 { letters.removeLast() }
        return letters
    }

    private static func isClose(_ heard: String, _ word: String) -> Bool {
        guard sound(heard).first == sound(word).first else { return false }
        return distance(Array(heard.lowercased()), Array(word.lowercased())) <= (word.count > 6 ? 2 : 1)
    }

    /// Roughly how it's said: letters that sound alike become one, and vowels after the first are left out.
    private static func sound(_ word: String) -> String {
        var last: Character?
        var result = ""
        for (index, letter) in word.lowercased().folding(options: .diacriticInsensitive, locale: nil).enumerated() {
            let one: Character? = switch letter {
            case "c", "k", "q": "k"
            case "z", "s": "s"
            case "v", "f": "f"
            case "w", "u", "a", "e", "i", "o", "y", "h": index == 0 ? letter : nil
            default: letter
            }
            if let one, one != last { result.append(one) }
            last = one ?? last
        }
        return result
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var corner = row[0]
            row[0] = i
            for j in 1...b.count {
                let change = a[i - 1] == b[j - 1] ? corner : min(corner, row[j], row[j - 1]) + 1
                (corner, row[j]) = (row[j], change)
            }
        }
        return row[b.count]
    }

    // MARK: - Times

    /// "at 330?" becomes "at 3:30?". Not "at 330 miles an hour", and not "at 500", which nobody says for a time.
    private static func withTimes(_ text: String) -> String {
        text.replacingOccurrences(
            of: "\\b(at|until|till) (1[0-2]|[1-9])(05|[1-5][05])(?=[.,;?!]|$| (?:on|today|tomorrow|tonight|and|or|in the|this|[ap]\\.?m)\\b)",
            with: "$1 $2:$3", options: [.regularExpression, .caseInsensitive])
    }

    // MARK: - Line breaks

    /// Only where it stands by itself: "a new line of shoes" stays as it is.
    private static func withLineBreaks(_ text: String) -> String {
        guard let search = try? NSRegularExpression(pattern: "(^|[,.;:!?…])\\s*(?:[Nn]ew|[Nn]ext) ([Ll]ine|[Pp]aragraph)(?:[,.;:!?…]+\\s*|\\s+(?=\\p{Lu})|$)") else { return text }
        var result = text
        for match in search.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: result), let before = Range(match.range(at: 1), in: result), let kind = Range(match.range(at: 2), in: result) else { continue }
            let lead = result[before] == "" ? "" : String(result[before])
            let breaks = result[kind].lowercased() == "line" ? "\n" : "\n\n"
            let rest = result[whole.upperBound...]
            result = String(result[..<whole.lowerBound]) + lead + breaks + rest.prefix(1).uppercased() + rest.dropFirst()
        }
        return result
    }
}
