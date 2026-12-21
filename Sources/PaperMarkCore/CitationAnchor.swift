import Foundation

/// Claude 패널 답의 쪽 근거. 답에 숨은 `[[Q: …]]`(원문 몇 단어, 또는 Figure 3·Table 2·(5) 같은 이름)를
/// 대화 화면이 `quillo-page:N?q=…` 링크에 담고, 누르면 PDF 쪽 글에서 그 자리를 찾는다.
public enum CitationAnchor {
    /// `quillo-page:4` 또는 `quillo-page:4?q=<근거>`를 쪽 번호와 근거로 나눈다.
    public static func pageLink(_ string: String) -> (page: Int, quote: String?)? {
        guard string.hasPrefix("quillo-page:") else { return nil }
        let parts = string.dropFirst("quillo-page:".count).split(separator: "?", maxSplits: 1)
        guard let first = parts.first, let page = Int(first) else { return nil }
        var quote: String?
        if parts.count == 2, parts[1].hasPrefix("q=") {
            quote = String(parts[1].dropFirst(2)).removingPercentEncoding?.trimmingCharacters(in: .whitespacesAndNewlines)
            if quote?.isEmpty == true { quote = nil }
        }
        return (page, quote)
    }

    /// 쪽 글(PDFPage.string)에서 근거의 범위(UTF-16). 못 찾으면 nil.
    public static func range(of quote: String, in text: String) -> NSRange? { match(of: quote, in: text)?.range }

    /// core: Claude가 적은 단어가 맞은 곳(넓히기 전), range: 문장 처음부터 끝까지로 넓힌 곳.
    /// 문장이 쪽 끝까지 안 끝나면 range는 쪽 글 끝까지다(쪽 번호 같은 줄은 PDF 위치로 따로 거른다).
    public static func match(of quote: String, in text: String) -> (core: NSRange, range: NSRange)? {
        let quote = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.isEmpty, !text.isEmpty else { return nil }
        if let found = findLabel(quote, in: text) { return (found, found) }
        let ns = text as NSString
        let page = squash(text)
        // 여러 문장에 걸친 근거: "첫 문장 앞 몇 단어 … 마지막 문장 끝 몇 단어". 첫 문장 처음부터 마지막 문장 끝까지.
        let parts = quote.replacingOccurrences(of: "...", with: "…").components(separatedBy: "…")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if parts.count >= 2 {
            guard let head = findWords(parts[0], in: page) else { return nil }
            if let tail = findWords(parts[parts.count - 1], in: page, after: head.upperBound),
               tail.upperBound - head.location <= 2000 {
                let start = sentence(around: head, in: ns), end = sentence(around: tail, in: ns)
                return (NSRange(location: head.location, length: tail.upperBound - head.location),
                        NSRange(location: start.location, length: end.upperBound - start.location))
            }
            return (head, sentence(around: head, in: ns))
        }
        return findWords(quote, in: page).map { ($0, sentence(around: $0, in: ns)) }
    }

    /// 넓힌 범위가 문장 끝 없이 쪽 글 끝에 닿았으면 true(문장이 다음 쪽으로 이어진다).
    public static func runsOffPage(_ range: NSRange, in text: String) -> Bool {
        let ns = text as NSString
        guard range.upperBound >= ns.length else { return false }
        var i = ns.length - 1
        while i >= range.location, let c = UnicodeScalar(ns.character(at: i)), CharacterSet.whitespacesAndNewlines.contains(c) { i -= 1 }
        return i >= range.location && !isSentenceEnd(i, in: ns)
    }

    /// 쪽 글에서 첫 문장이 끝나는 곳(마침표 다음 위치). 다음 쪽으로 이어진 문장의 끝을 찾을 때 쓴다.
    public static func firstSentenceEnd(in text: String, limit: Int = 800) -> Int? {
        let ns = text as NSString
        var i = 0
        while i < min(ns.length, limit) {
            if isSentenceEnd(i, in: ns) { return i + 1 }
            i += 1
        }
        return nil
    }

    /// 답에 있는 쪽 인용과 그 숨은 근거들. 대화 화면(chat.html의 anchorRE)과 같은 규칙.
    public static func anchors(in answer: String) -> [(page: Int, quote: String)] {
        guard let re = try? NSRegularExpression(
            pattern: #"\bpp?\.\s?(\d{1,4})(?:\s?[–-]\s?\d{1,4})?\)?\s*\[\[(?:Q:\s*)?([^\]\n]*?)\s*\]\]"#) else { return [] }
        let ns = answer as NSString
        return re.matches(in: answer, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let page = Int(ns.substring(with: m.range(at: 1))) else { return nil }
            return (page, ns.substring(with: m.range(at: 2)))
        }
    }

    // MARK: 원문 단어

    /// 글자·숫자만 남기고(소문자, 발음 기호 없앰, 합자 풀기) 원래 UTF-16 위치를 함께 적는다.
    /// 줄바꿈·하이픈·문장부호를 모두 버리므로 "repre-\nsentation"과 "representation"이 같아진다.
    private static func squash(_ text: String) -> (chars: [Character], start: [Int], end: [Int]) {
        let ns = text as NSString
        var chars: [Character] = [], start: [Int] = [], end: [Int] = []
        var i = 0
        while i < ns.length {
            let r = ns.rangeOfComposedCharacterSequence(at: i)
            let piece = ns.substring(with: r)
            let folded = (ligatures[piece] ?? piece).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            for c in folded where c.isLetter || c.isNumber {
                chars.append(c); start.append(r.location); end.append(r.location + r.length)
            }
            i = r.location + r.length
        }
        // 곱하기 기호: PDF에는 ×나 ⇥(버려진다)로, Claude 답에는 x로 오기 쉽다. 숫자 사이의 x는 버린다(3x3 → 33).
        var k = chars.count - 2
        while k >= 1 {
            if chars[k] == "x", chars[k - 1].isNumber, chars[k + 1].isNumber {
                chars.remove(at: k); start.remove(at: k); end.remove(at: k)
            }
            k -= 1
        }
        return (chars, start, end)
    }

    private static let ligatures: [String: String] = ["\u{FB00}": "ff", "\u{FB01}": "fi", "\u{FB02}": "fl", "\u{FB03}": "ffi", "\u{FB04}": "ffl"]

    private static func words(_ quote: String) -> [String] {
        quote.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// 쪽 글(squash한 것)에서 근거 단어들이 처음 나오는 곳(UTF-16, 넓히기 전). after: 이 UTF-16 위치 뒤에서만 찾는다.
    private static func findWords(_ quote: String, in page: (chars: [Character], start: [Int], end: [Int]),
                                  after: Int = 0) -> NSRange? {
        let all = words(quote)
        let from = page.start.firstIndex { $0 >= after } ?? page.chars.count
        // 전체 → 앞 6단어 → 뒤 6단어 → 앞 4단어. 너무 짧으면(18글자 미만) 엉뚱한 곳에 맞을 수 있어 쓰지 않는다.
        var tries = [all]
        if all.count > 6 { tries += [Array(all.prefix(6)), Array(all.suffix(6))] }
        if all.count > 4 { tries.append(Array(all.prefix(4))) }
        for candidate in tries {
            let needle = squash(candidate.joined(separator: " ")).chars
            guard needle.count >= 18 || (candidate == all && needle.count >= 8) else { continue }
            if let at = firstIndex(of: needle, in: page.chars, from: from) {
                let start = page.start[at], end = page.end[at + needle.count - 1]
                return NSRange(location: start, length: end - start)
            }
        }
        return nil
    }

    // MARK: 문장 넓히기

    /// 찾은 부분을 그 문장의 처음부터 끝까지로 넓힌다. 문장 끝은 . ? ! 뒤에 빈칸·줄바꿈이 오는 곳이고,
    /// 앞으로는 400자, 뒤로는 800자까지만 넓힌다(긴 문장이 다음 쪽으로 이어지면 쪽 끝까지).
    static func sentence(around found: NSRange, in ns: NSString) -> NSRange {
        let limit = 400
        func isEnd(_ i: Int) -> Bool { isSentenceEnd(i, in: ns) }
        var end = found.location + found.length
        let maxEnd = min(ns.length, end + 2 * limit)
        // 찾은 부분이 이미 문장 끝에서 끝나면 그대로.
        if !(end > 0 && isEnd(end - 1)) {
            var i = end
            while i < maxEnd, !isEnd(i) { i += 1 }
            if i < maxEnd { end = i + 1 }
            // 쪽 끝까지 문장이 안 끝나면(다음 쪽으로 이어짐) 쪽 끝까지.
            else if maxEnd == ns.length { end = ns.length }
        }
        // 제목·Abstract 같은 머리 줄을 넘어 올라가지 않는다. 머리 줄: 짧고(45자 이하), 하이픈·쉼표 같은 이어짐 표시로
        // 끝나지 않고, 다음 줄이 대문자로 시작한다. 두 단 논문은 본문 줄도 짧아서 길이만으로는 가를 수 없다.
        func afterShortLine(_ i: Int) -> Bool {
            guard i >= 0, i + 1 < ns.length, let c = UnicodeScalar(ns.character(at: i)), CharacterSet.newlines.contains(c),
                  let next = UnicodeScalar(ns.character(at: i + 1)), CharacterSet.uppercaseLetters.contains(next) else { return false }
            let line = ns.substring(with: ns.lineRange(for: NSRange(location: i, length: 0)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.count <= 45, let last = line.last else { return false }
            return !"-‐,;:(".contains(last)
        }
        var start = found.location
        let minStart = max(0, start - limit)
        var k = start - 1
        while k >= minStart, !isEnd(k), !afterShortLine(k) { k -= 1 }
        if k >= minStart || minStart == 0 {
            start = k + 1
            while start < found.location, let c = UnicodeScalar(ns.character(at: start)),
                  CharacterSet.whitespacesAndNewlines.contains(c) { start += 1 }
        }
        return NSRange(location: start, length: end - start)
    }

    /// i 자리가 문장 끝인가: . ? ! 뒤에 빈칸·줄바꿈(또는 글 끝). e.g. · et al. · Fig. 같은 줄임말과 J. 같은 이니셜은 아니다.
    static func isSentenceEnd(_ i: Int, in ns: NSString) -> Bool {
        guard i >= 0, i < ns.length, let c = UnicodeScalar(ns.character(at: i)), ".?!".unicodeScalars.contains(c) else { return false }
        if i + 1 < ns.length, let next = UnicodeScalar(ns.character(at: i + 1)),
           !CharacterSet.whitespacesAndNewlines.contains(next) { return false }
        guard c == "." else { return true }
        // 마침표 앞 낱말이 줄임말이면 문장 끝이 아니다.
        var j = i - 1
        while j >= 0, let s = UnicodeScalar(ns.character(at: j)), CharacterSet.letters.contains(s) || s == "." { j -= 1 }
        let word = ns.substring(with: NSRange(location: j + 1, length: i - j - 1)).lowercased()
        // J. 같은 이니셜(앞이 빈칸)은 끝이 아니다. Swin-T. 처럼 낱말에 붙은 한 글자는 끝이다.
        let standalone = j < 0 || UnicodeScalar(ns.character(at: j)).map { CharacterSet.whitespacesAndNewlines.contains($0) || $0 == "(" } ?? true
        if word.count == 1, standalone, let first = word.unicodeScalars.first, CharacterSet.letters.contains(first) { return false }
        return !abbreviations.contains(word)
    }

    private static let abbreviations: Set<String> = [
        "e.g", "i.e", "al", "fig", "figs", "eq", "eqs", "sec", "secs", "tab", "vs", "cf", "resp", "approx", "ref", "refs",
        "no", "nos", "vol", "pp", "ch", "app", "appx", "alg", "thm", "def", "prop", "lem", "corr", "dr", "mr", "ms", "st",
    ]

    private static func firstIndex(of needle: [Character], in hay: [Character], from: Int = 0) -> Int? {
        guard !needle.isEmpty, from + needle.count <= hay.count else { return nil }
        outer: for i in from...(hay.count - needle.count) {
            for j in 0..<needle.count where hay[i + j] != needle[j] { continue outer }
            return i
        }
        return nil
    }

    // MARK: 그림·표·수식

    private static func findLabel(_ quote: String, in text: String) -> NSRange? {
        let ns = text as NSString
        let whole = NSRange(location: 0, length: ns.length)
        func match(_ pattern: String, _ s: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
            return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : (s as NSString).substring(with: m.range(at: $0)) }
        }

        // 수식: (5), Eq. (5), Equation 5
        if let m = match(#"^(?:eq(?:uation)?\.?\s*)?\(\s*(\d+)\s*\)$"#, quote) ?? match(#"^eq(?:uation)?\.?\s*(\d+)$"#, quote) {
            guard let re = try? NSRegularExpression(pattern: #"\(\s*"# + m[1] + #"\s*\)"#) else { return nil }
            let hits = re.matches(in: text, range: whole).map(\.range)
            // 수식 번호는 보통 줄 끝에 있다. 본문의 "Eq. (5)"보다 그쪽을 고른다.
            let atLineEnd = hits.first { r in
                let after = ns.substring(from: r.location + r.length)
                return after.prefix { $0 == " " || $0 == "\t" }.count == after.prefix { $0 != "\n" && $0 != "\r" }.count
            }
            guard let hit = atLineEnd ?? hits.first else { return nil }
            return ns.lineRange(for: hit).trimmingNewline(in: ns)
        }

        // 그림·표·알고리즘: Figure 3, Fig. 3, Table 2, Algorithm 1
        guard let m = match(#"^(fig(?:ure)?|tab(?:le)?|alg(?:orithm)?)\.?\s*(\d+[a-z]?)\b"#, quote) else { return nil }
        let kind = m[1].lowercased()
        let names = kind.hasPrefix("fig") ? "Figure|Fig\\." : kind.hasPrefix("tab") ? "Table|Tab\\." : "Algorithm|Alg\\."
        guard let re = try? NSRegularExpression(pattern: #"\b(?:"# + names + #")\s*"# + m[2] + #"\b"#, options: .caseInsensitive)
        else { return nil }
        let hits = re.matches(in: text, range: whole).map(\.range)
        // 캡션은 줄 맨 앞에서 "Figure 3:"나 "Table 2."처럼 시작한다. 본문의 "as shown in Figure 3"보다 그쪽을 고른다.
        func score(_ r: NSRange) -> Int {
            let after = ns.substring(from: r.location + r.length).drop { $0 == " " }
            let punct = after.first.map { ":.|–-".contains($0) } ?? false
            let before = ns.substring(to: r.location).reversed().drop { $0 == " " || $0 == "\t" }
            let lineStart = before.first.map { $0 == "\n" || $0 == "\r" } ?? true
            return (lineStart ? 2 : 0) + (punct ? 1 : 0)
        }
        guard let hit = hits.enumerated().max(by: { (score($0.element), -$0.offset) < (score($1.element), -$1.offset) })?.element
        else { return nil }
        // 캡션 첫 문장까지(최대 300자), 없으면 그 줄 끝까지.
        let rest = ns.substring(with: NSRange(location: hit.location, length: min(300, ns.length - hit.location))) as NSString
        let afterLabel = hit.length + 1
        if afterLabel < rest.length,
           let end = try? NSRegularExpression(pattern: #"[.?!](?=\s|$)"#).firstMatch(
               in: rest as String, range: NSRange(location: afterLabel, length: rest.length - afterLabel)) {
            return NSRange(location: hit.location, length: end.range.location + 1)
        }
        return ns.lineRange(for: hit).trimmingNewline(in: ns)
    }
}

private extension NSRange {
    /// 줄 범위 끝의 줄바꿈을 뺀다.
    func trimmingNewline(in ns: NSString) -> NSRange {
        var r = self
        while r.length > 0, let scalar = UnicodeScalar(ns.character(at: r.location + r.length - 1)),
              CharacterSet.newlines.contains(scalar) { r.length -= 1 }
        return r
    }
}
