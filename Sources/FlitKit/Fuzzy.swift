import Foundation

public enum Fuzzy {
    /// Higher is better; nil means no match. Letters must appear in order; word starts and runs score more.
    public static func score(_ query: String, _ text: String) -> Int? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let needle = Array(query.folding(options: options, locale: nil).filter { !$0.isWhitespace })
        guard !needle.isEmpty else { return 0 }
        let hay = Array(text.folding(options: options, locale: nil))
        var best: Int?
        for start in hay.indices where hay[start] == needle[0] {
            var total = 0, n = 0, previous = start - 1
            for i in start..<hay.count where n < needle.count && hay[i] == needle[n] {
                let wordStart = i == 0 || !(hay[i - 1].isLetter || hay[i - 1].isNumber)
                total += wordStart ? 12 : 2
                total += i == previous + 1 ? 8 : -min(i - previous, 6)
                previous = i
                n += 1
            }
            if n == needle.count { best = max(best ?? .min, total - min(start, 10)) } else { break }
        }
        return best
    }
}
