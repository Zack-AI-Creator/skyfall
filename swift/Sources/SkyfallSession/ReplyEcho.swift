import Foundation
import SkyfallCore

// ---------------------------------------------------------------------------
// ReplyEcho — Skyfall's own voice, back through the microphone
//
// With "Speak replies" on, the microphone hears the reply. "Done — opened
// Safari" must not become the next request, nor a spoken question its answer.
// What was heard while a reply played is compared with that reply. On
// headphones anything else is the user talking over it, and counts. Speakers
// can be heard as anything, so there only "stop", "yes" and "no" count.
// ---------------------------------------------------------------------------

struct ReplyEcho {
    /// A room answers a little later than the speaker stops, and the sound
    /// takes a while through the microphone.
    static let tailMs: Double = 400

    private static func isChinese(_ character: Character) -> Bool {
        !character.isASCII && character.unicodeScalars.contains(where: \.properties.isIdeographic)
    }

    private static func isHan(_ word: String) -> Bool {
        word.contains(where: isChinese)
    }

    /// Split Chinese characters apart while keeping Latin words and number
    /// folding intact next to unspaced text.
    static func tokens(_ text: String) -> [String] {
        guard text.contains(where: isChinese) else { return RequestGate.tokens(text) }
        var spaced = ""
        for character in text {
            if isChinese(character) {
                spaced += " \(character) "
            } else {
                spaced.append(character)
            }
        }
        return RequestGate.tokens(spaced)
    }

    /// Group consecutive Han characters together so trailing stop checks keep
    /// unspaced sentence boundaries intact ("他让我在路边停一下" stays one token).
    private static func groupedTokens(_ text: String) -> [String] {
        RequestGate.tokens(text).flatMap { word -> [String] in
            var parts: [String] = []
            for character in word {
                let part = String(character)
                if let last = parts.last, isHan(last) == isHan(part) { parts[parts.count - 1] += part } else { parts.append(part) }
            }
            return parts
        }
    }

    /// Longest phrases first so a negated multi-character stop ("不要暂停") is
    /// skipped as a whole rather than re-matched via a shorter inner stop.
    private static let chineseStopPhrases: [[String]] = {
        let chineseStops = Language.all
            .flatMap { $0.answers.stop }
            .filter { !$0.isEmpty && $0.allSatisfy(isChinese) }
            .map(tokens)
        var seen: Set<[String]> = []
        var combined: [[String]] = []
        for phrase in chineseStops + RequestGate.stopPhrases where !phrase.isEmpty && seen.insert(phrase).inserted {
            combined.append(phrase)
        }
        return combined.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.lexicographicallyPrecedes($1)
        }
    }()

    private static func isNegated(_ heard: [String], at index: Int) -> Bool {
        if index >= 2 {
            let pair = Array(heard[(index - 2)..<index])
            if pair == ["don", "t"] || pair == ["do", "not"] { return true }
            if pair == ["不", "要"] {
                return !(index >= 3 && heard[index - 3] == "要")
            }
        }
        if index >= 1 {
            let prev = heard[index - 1]
            if prev == "不" || prev == "别" || prev == "別" || prev == "not" { return true }
        }
        return false
    }

    private struct Reply {
        var words: [String]
        var startedMs: Double
        var endedMs: Double?
        var aloud: Bool

        /// How much of `spoken` this could be heard in.
        func overlap(_ spoken: ClosedRange<Double>) -> Double? {
            let end = (endedMs ?? .infinity) + ReplyEcho.tailMs
            guard spoken.upperBound >= startedMs, spoken.lowerBound <= end else { return nil }
            return min(spoken.upperBound, end) - max(spoken.lowerBound, startedMs)
        }
    }

    /// The last ones: a piece of a long answer is decoded after the next reply began.
    private var replies: [Reply] = []

    /// `aloud`: through speakers, which the microphone hears.
    mutating func started(_ text: String, atMs now: Double, aloud: Bool = false) {
        ended(atMs: now)
        replies = replies.suffix(3) + [Reply(words: Self.tokens(text), startedMs: now, aloud: aloud)]
    }

    mutating func ended(atMs now: Double) {
        if let last = replies.indices.last, replies[last].endedMs == nil { replies[last].endedMs = now }
    }

    enum Heard: Equatable {
        case user
        case echo
        /// The user said stop while the reply played.
        case stopOverEcho
    }

    func judge(_ text: String, speechBeganMs: Double) -> Heard { judge(text, spoken: speechBeganMs...speechBeganMs) }

    func judge(_ text: String, spoken: ClosedRange<Double>) -> Heard {
        let playing = replies.filter { !$0.words.isEmpty && $0.overlap(spoken) != nil }
        guard !playing.isEmpty, !RequestGate.isStop(text) else { return .user }
        for reply in playing {
            let judged = judge(text, against: reply.words)
            if judged != .user { return judged }
        }
        // The words can come back as any others. Over speakers only what ends a
        // reply or answers it is taken, not a request: Skyfall would follow
        // its own voice.
        let aloud = playing.filter(\.aloud)
        guard !aloud.isEmpty, !RequestGate.isAnswer(text), !RequestGate.isGoAhead(text) else { return .user }
        let heard = Self.tokens(text)
        if aloud.contains(where: { Self.endsInStop(text, heard, $0.words) }) { return .stopOverEcho }
        let covered = aloud.compactMap { $0.overlap(spoken) }.reduce(0, +)
        return covered * 2 >= spoken.upperBound - spoken.lowerBound ? .echo : .user
    }

    private func judge(_ text: String, against words: [String]) -> Heard {
        let heard = Self.tokens(text)
        guard !heard.isEmpty else { return .user }
        if words.contains(where: Self.isHan) || heard.contains(where: Self.isHan) {
            if Self.repeatsInOrder(heard, in: words) { return .echo }
            var negatedEnd = 0
            for index in heard.indices {
                if index < negatedEnd { continue }
                for phrase in Self.chineseStopPhrases where heard[index...].starts(with: phrase) {
                    if Self.isNegated(heard, at: index) {
                        negatedEnd = max(negatedEnd, index + phrase.count)
                        break
                    }
                    var rest = heard
                    rest.removeSubrange(index..<(index + phrase.count))
                    if Self.repeatsInOrder(rest, in: words) { return .stopOverEcho }
                }
            }
            if words.first == Self.done, let judged = judgeConfirmation(text, heard, words) { return judged }
            return .user
        }
        if words.first == Self.done {
            if let judged = judgeConfirmation(text, heard, words) { return judged }
        } else if !RequestGate.isAnswer(text), Self.soundsLikePart(heard, of: words), !Self.endsInStop(text, heard, words) { return .echo }
        if heard.count <= 3 {
            return repeats(heard, words) ? .echo : .user
        }
        // The recognizer gets some of it wrong.
        var left = words
        var others: [String] = []
        for word in heard {
            if let index = left.firstIndex(where: { Self.same($0, word) }) { left.remove(at: index) } else { others.append(word) }
        }
        guard Double(heard.count - others.count) >= 0.7 * Double(heard.count) else { return .user }
        return RequestGate.isStop(others.joined(separator: " ")) ? .stopOverEcho : .echo
    }

    /// ASR can skip parts of a reply. Require the remaining characters in
    /// order, keeping short fragments contiguous. A new character (e.g. 不
    /// in a negation) can change the request and must not be voted away.
    private static func repeatsInOrder(_ heard: [String], in words: [String]) -> Bool {
        guard !heard.isEmpty else { return false }
        if heard.count <= 3 {
            return words.indices.contains { words[$0...].starts(with: heard) }
        }
        var remaining = words[...]
        for token in heard {
            guard let index = remaining.firstIndex(of: token) else { return false }
            remaining = remaining[(index + 1)...]
        }
        return true
    }

    /// "Done — opened Safari" comes back as "Done. Open Safari." or "Then open
    /// Safari": without the ending it is a request, and would be done again.
    /// nil leaves it to the rules for any reply.
    private func judgeConfirmation(_ text: String, _ heard: [String], _ words: [String]) -> Heard? {
        if Self.endsInStop(text, heard, words) { return .stopOverEcho }
        // A recognizer for Chinese writes some of the English in Chinese.
        if heard.contains(where: Self.isHan), !words.contains(where: Self.isHan) { return .echo }
        let verb = words.dropFirst().first ?? Self.done
        if heard.count == 1, verb.count >= 5, heard[0].hasSuffix(verb) { return .echo }
        guard Self.likeDone.contains(heard[0]) else { return nil }
        // "Don't" comes as two words.
        let rest = Array(heard.dropFirst(heard.count > 1 && heard[1] == "t" ? 2 : 1))
        guard let first = rest.first else { return nil }
        return Self.same(first, verb) || repeats(rest, words) ? .echo : nil
    }

    private func repeats(_ heard: [String], _ words: [String]) -> Bool {
        words.indices.contains { start in
            words.count - start >= heard.count && zip(words[start...], heard).allSatisfy(Self.same)
        }
    }

    private static func containsPhrase(_ words: [String], _ phrase: [String]) -> Bool {
        guard !phrase.isEmpty, words.count >= phrase.count else { return false }
        return words.indices.contains { words[$0...].starts(with: phrase) }
    }

    private static func endsInStop(_ text: String, _ heard: [String], _ words: [String]) -> Bool {
        let grouped = groupedTokens(text)
        guard grouped.count > 1, let last = grouped.last, RequestGate.isStop(last) else { return false }
        let lastTokens = tokens(last)
        guard !lastTokens.isEmpty, !containsPhrase(words, lastTokens) else { return false }
        let start = heard.count - lastTokens.count
        return start > 0 && heard[start...].elementsEqual(lastTokens) && !isNegated(heard, at: start)
    }

    /// Whether the letters are somewhere in the reply, with one in four wrong:
    /// "E-mails from Krakow" for "emails from Kraków". Words alone are no
    /// measure, a pause cuts them and a recognizer splits and joins them.
    private static func soundsLikePart(_ heard: [String], of words: [String]) -> Bool {
        func letters(_ words: [String]) -> [Character] {
            Array(words.joined().replacingOccurrences(of: "ł", with: "l").folding(options: .diacriticInsensitive, locale: nil))
        }
        let piece = letters(heard), whole = letters(words)
        guard piece.count >= 5 else { return false }
        // The edit distance to the nearest part: starting anywhere is free.
        var row = [Int](repeating: 0, count: whole.count + 1)
        for (index, letter) in piece.enumerated() {
            var diagonal = row[0]
            row[0] = index + 1
            for place in whole.indices {
                let changed = diagonal + (whole[place] == letter ? 0 : 1)
                diagonal = row[place + 1]
                row[place + 1] = min(changed, row[place] + 1, diagonal + 1)
            }
        }
        return row.min()! * 4 <= piece.count
    }

    private static let done = "done"
    /// What "Done" was heard as.
    private static let likeDone: Set<String> = [
        done, "don", "dont", "then", "than", "den", "dan", "dawn", "down", "double",
    ]

    /// The same word, maybe without its ending: "open" and "opened".
    private static func same(_ one: String, _ other: String) -> Bool {
        if one == other { return true }
        guard min(one.count, other.count) >= 4 else { return false }
        return one.hasPrefix(other) || other.hasPrefix(one)
    }
}
