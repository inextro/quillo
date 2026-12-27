import PDFKit

/// PDF 검색. PDFKit의 검색은 page.string을 그대로 훑어서, 띄어쓰기를 놓쳐 붙여 읽은 줄("treatingthecontext")이나
/// 줄이 바뀌는 자리("unrestricted↵updates")에서는 띄어 쓴 검색어를 찾지 못한다. 그런 곳을 더 찾아 합친다.
public enum PDFSearch {
    private static let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// 문서 순서대로 찾은 곳.
    public static func find(_ query: String, in document: PDFDocument) -> [PDFSelection] {
        let found = document.findString(query, withOptions: options)
        let words = query.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        guard words.count > 1 else { return found }

        struct Hit { let page: Int; let range: NSRange; let selection: PDFSelection }
        var hits: [Hit] = []
        var known: [Int: [NSRange]] = [:]
        for selection in found {
            guard let page = selection.pages.first, selection.numberOfTextRanges(on: page) > 0 else { continue }
            let index = document.index(for: page), range = selection.range(at: 0, on: page)
            hits.append(Hit(page: index, range: range, selection: selection))
            known[index, default: []].append(range)
        }
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index), let text = page.string else { continue }
            for range in ranges(of: words, in: text as NSString, isMissingSpace: { WordGaps.isMissingSpace(before: $0, on: page) })
            where !(known[index] ?? []).contains(where: { NSIntersectionRange($0, range).length > 0 }) {
                guard let selection = page.selection(for: range) else { continue }
                hits.append(Hit(page: index, range: range, selection: selection))
            }
        }
        return hits.sorted { ($0.page, $0.range.location) < ($1.page, $1.range.location) }.map(\.selection)
    }

    /// 낱말들이 차례로 나오는 곳. 낱말 사이는 빈칸·줄바꿈이거나 PDFKit이 놓친 띄어쓰기여야 한다
    /// ("a part"가 "apart"에 맞지 않게).
    static func ranges(of words: [String], in text: NSString, isMissingSpace: (Int) -> Bool) -> [NSRange] {
        guard let first = words.first else { return [] }
        var result: [NSRange] = []
        var from = 0
        while from < text.length {
            let head = text.range(of: first, options: options, range: NSRange(location: from, length: text.length - from))
            guard head.location != NSNotFound, head.length > 0 else { break }
            from = head.location + 1
            var end = NSMaxRange(head)
            var matched = true
            for word in words.dropFirst() {
                var next = end
                while next < text.length, let c = UnicodeScalar(text.character(at: next)),
                      CharacterSet.whitespacesAndNewlines.contains(c) { next += 1 }
                let range = text.range(of: word, options: options.union(.anchored), range: NSRange(location: next, length: text.length - next))
                guard range.location != NSNotFound, range.length > 0, next > end || isMissingSpace(next) else { matched = false; break }
                end = NSMaxRange(range)
            }
            guard matched else { continue }
            result.append(NSRange(location: head.location, length: end - head.location))
            from = end
        }
        return result
    }
}
