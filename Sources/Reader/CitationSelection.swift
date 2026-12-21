import PDFKit
import PaperMarkCore

/// Claude 답의 숨은 근거를 PDF 선택(파란 선택)으로 만든다.
/// 글에서 근거와 그 문장을 찾는 건 CitationAnchor가 하고, 여기서는 PDF 위의 위치를 본다:
/// - 근거가 있는 줄과 이어진 글 덩어리 안의 줄만 남긴다. 쪽 번호·머리글·바닥글처럼 본문에서 떨어진 줄은 뺀다.
/// - 문장이 쪽 끝에서 안 끝나면 다음 쪽 첫 문장 끝까지 이어서 고른다.
public enum CitationSelection {
    /// 근거를 그 쪽에서 찾고, 없으면 바로 앞·뒤 쪽에서 찾는다(쪽 경계에 걸친 문장은 Claude가 다음 쪽으로 적기도 한다).
    public static func locate(quote: String, page: Int, in document: PDFDocument, cache: inout [Int: String])
        -> (page: PDFPage, number: Int, core: NSRange, range: NSRange)? {
        for number in [page, page - 1, page + 1] where number >= 1 && number <= document.pageCount {
            if cache[number] == nil { cache[number] = document.page(at: number - 1)?.string ?? "" }
            if let found = CitationAnchor.match(of: quote, in: cache[number] ?? ""),
               let pdfPage = document.page(at: number - 1) { return (pdfPage, number, found.core, found.range) }
        }
        return nil
    }

    /// 근거의 선택과 그 선택이 시작하는 쪽. 못 찾으면 nil.
    public static func make(quote: String, page: Int, in document: PDFDocument) -> (selection: PDFSelection, page: PDFPage)? {
        var cache: [Int: String] = [:]
        guard let found = locate(quote: quote, page: page, in: document, cache: &cache),
              let whole = found.page.selection(for: found.range) else { return nil }
        let lines = Line.of(whole, on: found.page)
        guard !lines.isEmpty else { return nil }
        // 근거가 시작하는 줄을 중심으로 이어진 줄만 남긴다.
        let core = found.page.selection(for: found.core).flatMap { Line.of($0, on: found.page).first }
        let center = core.flatMap { c in lines.indices.max { lines[$0].overlap(c) < lines[$1].overlap(c) } } ?? 0
        // 줄 높이·간격·단 너비는 쪽 전체 줄에서 잰다(고른 줄 몇 개로는 단 너비가 틀어진다).
        let pageText = (cache[found.number] ?? "") as NSString
        let allLines = found.page.selection(for: NSRange(location: 0, length: pageText.length)).map { Line.of($0, on: found.page) }
        let layout = Layout(allLines ?? lines)
        var low = center, high = center
        while low > 0, layout.continues(lines[low - 1], lines[low]) { low -= 1 }
        while high < lines.count - 1, layout.continues(lines[high], lines[high + 1]) { high += 1 }
        let selection = PDFSelection(document: document)
        for line in lines[low...high] { selection.add(line.selection) }

        // 남긴 본문이 문장 끝 없이 이 쪽 본문의 끝에서 끊겼으면(문장이 다음 쪽으로 이어짐) 다음 쪽에서 잇는다.
        // 글 순서로는 쪽 번호·캡션이 뒤에 붙어 있을 수 있어, 남긴 줄의 끝으로 본다.
        let kept = selection.string ?? ""
        // 같은 단에서 바로 아래(줄 간격 두 배 안)에 글 줄이 더 있으면(목록·다음 문단) 이 쪽 본문이 끝난 게 아니다.
        let last = lines[high].bounds
        let moreBelow = (allLines ?? []).contains { other in
            let b = other.bounds
            return b.maxY <= last.minY + 1 && Layout.overlapRatio(last, b) >= 0.5 && last.minY - b.minY <= layout.pitch * 2
        }
        if !moreBelow, CitationAnchor.runsOffPage(NSRange(location: 0, length: (kept as NSString).length), in: kept),
           let next = continuation(after: found.number, in: document, layout: layout) {
            selection.add(next)
        }
        return (selection, found.page)
    }

    /// 다음 쪽에서 문장이 이어지는 부분. 확실할 때만 잇는다(틀린 글을 고르느니 덜 고른다):
    /// 그 쪽 글의 맨 앞 줄(머리글·쪽 번호처럼 떨어진 한 줄짜리는 두 줄까지 건너뜀)이 본문 단 너비로 단 왼쪽 끝에서
    /// 대문자가 아닌 글자로 시작하고(번호 붙은 절 제목 제외), 첫 문장 끝까지 본문 줄로 이어질 때.
    /// 맨 앞에 그림·표가 먼저 나오면 잇지 않는다.
    static func continuation(after number: Int, in document: PDFDocument, layout: Layout) -> PDFSelection? {
        guard number < document.pageCount, let page = document.page(at: number), let text = page.string else { return nil }
        let ns = text as NSString
        var textLines: [(range: NSRange, line: Line)] = []
        var i = 0
        while i < min(ns.length, 12000) {
            let r = ns.lineRange(for: NSRange(location: i, length: 0))
            i = r.upperBound
            var body = r
            while body.length > 0, let c = UnicodeScalar(ns.character(at: body.upperBound - 1)),
                  CharacterSet.whitespacesAndNewlines.contains(c) { body.length -= 1 }
            guard body.length > 0, let sel = page.selection(for: body), var line = Line.of(sel, on: page).first else { continue }
            line = Line(selection: sel, bounds: sel.bounds(for: page))   // 글 줄 전체의 자리(그림 글자 덩어리는 크다)
            textLines.append((body, line))
        }
        // 본문 단의 왼쪽 끝: 단 너비만 한 줄들이 많이 시작하는 x.
        var edgeCounts: [Int: Int] = [:]
        for t in textLines where t.line.bounds.width >= layout.columnWidth * 0.8 {
            edgeCounts[Int((t.line.bounds.minX / 4).rounded()), default: 0] += 1
        }
        let edges = edgeCounts.filter { $0.value >= 3 }.map { CGFloat($0.key) * 4 }
        func atColumnEdge(_ line: Line) -> Bool { edges.contains { abs($0 - line.bounds.minX) <= max(6, layout.height * 0.6) } }
        func firstLetter(_ range: NSRange) -> Character? { ns.substring(with: range).first { $0.isLetter || $0.isNumber } }

        // 맨 앞의 떨어진 줄(다음 줄과 안 이어짐)이 머리글·쪽 번호 꼴이면(대문자로 시작하거나 단 왼쪽 끝이 아님) 건너뛴다.
        var k = 0
        // 그림처럼 여러 줄 높이의 덩어리는 건너뛰지 않는다(그 뒤는 캡션일 수 있어 잇지 않는 편이 안전하다).
        // 건너뛸 줄이 그림·표 캡션의 시작이면 잇지 않는다(그 뒤 줄은 캡션의 이어짐이다).
        while k < min(2, textLines.count - 1), textLines[k].line.bounds.height <= layout.height * 2,
              !layout.continues(textLines[k].line, textLines[k + 1].line),
              firstLetter(textLines[k].range)?.isUppercase ?? true || !atColumnEdge(textLines[k].line) {
            if ns.substring(with: textLines[k].range).range(of: #"^[\s\x{0}]*(Figure|Fig\.|Table|Tab\.|Algorithm|Listing)\s*\d"#,
                                                         options: .regularExpression) != nil { return nil }
            k += 1
        }
        guard k < textLines.count else { return nil }
        let candidate = textLines[k]
        let start = ns.substring(with: candidate.range)
        // 번호 붙은 절 제목("6.2 Effectiveness")과 참고문헌 항목("[21] …")은 이어진 문장이 아니다.
        if start.range(of: #"^\s*(\d+(\.\d+)*\.?\s+\p{Lu}|\[)"#, options: .regularExpression) != nil { return nil }
        // 이어지는 줄은 본문 단 너비여야 한다(표·그림 속 짧은 글자를 고르지 않게).
        guard candidate.line.bounds.width >= layout.columnWidth * 0.6,
              atColumnEdge(candidate.line), let first = firstLetter(candidate.range), !first.isUppercase,
              let end = CitationAnchor.firstSentenceEnd(in: ns.substring(from: candidate.range.location)),
              let sel = page.selection(for: NSRange(location: candidate.range.location, length: end)) else { return nil }
        let lines = Line.of(sel, on: page)
        guard !lines.isEmpty, zip(lines, lines.dropFirst()).allSatisfy({ layout.continues($0, $1) }),
              lines.dropLast().allSatisfy({ $0.bounds.width >= layout.columnWidth * 0.6 }) else { return nil }
        return sel
    }

    /// 선택의 한 줄과 그 쪽 위의 자리.
    struct Line {
        let selection: PDFSelection
        let bounds: CGRect

        /// 선택을 줄로 나눈다. PDF 안에서 한 줄이 여러 조각(수식·띄어쓰기 때문)으로 나뉘어 있으면 같은 높이의 조각을 한 줄로 합친다.
        static func of(_ selection: PDFSelection, on page: PDFPage) -> [Line] {
            var result: [Line] = []
            for piece in selection.selectionsByLine() {
                guard !(piece.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let b = piece.bounds(for: page)
                if let last = result.last {
                    let a = last.bounds
                    let vOverlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
                    if vOverlap >= 0.5 * min(a.height, b.height), b.minX >= a.minX {
                        let merged = PDFSelection(document: page.document!)
                        merged.add(last.selection); merged.add(piece)
                        result[result.count - 1] = Line(selection: merged, bounds: a.union(b))
                        continue
                    }
                }
                result.append(Line(selection: piece, bounds: b))
            }
            return result
        }

        func overlap(_ other: Line) -> CGFloat {
            let r = bounds.intersection(other.bounds)
            return r.isNull ? 0 : r.width * r.height
        }
    }

    /// 이 논문의 본문 줄 모양: 줄 높이, 줄 간격(윗줄과 아랫줄 바닥의 거리), 단 너비. 모두 찾은 문장 주변 줄의 가운데 값이라
    /// 논문마다 글자 크기·여백이 달라도 맞춰진다.
    struct Layout {
        let height: CGFloat
        let pitch: CGFloat
        let columnWidth: CGFloat

        init(_ lines: [Line]) {
            func median(_ xs: [CGFloat], _ fallback: CGFloat) -> CGFloat {
                let s = xs.sorted(); return s.isEmpty ? fallback : s[s.count / 2]
            }
            let h = median(lines.map(\.bounds.height), 12)
            height = h
            let steps = zip(lines, lines.dropFirst()).compactMap { a, b -> CGFloat? in
                let d = a.bounds.minY - b.bounds.minY
                return Self.overlapRatio(a.bounds, b.bounds) >= 0.5 && d > h * 0.3 && d < h * 2 ? d : nil
            }
            pitch = median(steps, h * 1.2)
            columnWidth = median(lines.map(\.bounds.width), 200)
        }

        static func overlapRatio(_ a: CGRect, _ b: CGRect) -> CGFloat {
            let o = min(a.maxX, b.maxX) - max(a.minX, b.minX)
            return o / max(1, min(a.width, b.width))
        }

        /// b가 a에 이어진 본문 줄인가.
        /// - 같은 줄의 다음 조각(수식 등으로 한 줄이 나뉨): 높이가 겹치고 오른쪽에 있음.
        /// - 바로 아랫줄: 가로로 절반 이상 겹치고, 줄 간격이 이 논문의 평소 간격 안팎(1.4배 이하).
        /// - 다음 단 맨 위: 오른쪽 단으로 넘어가며 위로 올라감(두 단 논문에서 문장이 단을 넘을 때).
        /// 쪽 번호·머리글·바닥글은 본문과 가로로 덜 겹치거나 더 떨어져 있어 여기서 끊긴다.
        func continues(_ a: Line, _ b: Line) -> Bool {
            let ra = a.bounds, rb = b.bounds
            let vOverlap = min(ra.maxY, rb.maxY) - max(ra.minY, rb.minY)
            if vOverlap >= 0.5 * min(ra.height, rb.height), rb.minX >= ra.minX { return true }
            // 줄 간격: 아래끝끼리나 위끝끼리 중 하나가 평소 간격이면 된다(수식이 든 줄은 위나 아래로 키가 커진다).
            func normal(_ d: CGFloat) -> Bool { d > pitch * 0.5 && d <= pitch * 1.4 }
            // 본문보다 확 작은 줄(각주)은 이어진 본문이 아니다. 수식이 든 줄은 더 클 수 있어 작은 쪽만 본다.
            let bodySize = rb.height >= height * 0.75
            if bodySize, Self.overlapRatio(ra, rb) >= 0.5, normal(ra.minY - rb.minY) || normal(ra.maxY - rb.maxY) { return true }
            // 다음 단 맨 위: a가 본문 단 너비의 줄이고, b가 a보다 오른쪽에서 위로 올라간 자리.
            if ra.width >= columnWidth * 0.6, rb.minX >= ra.maxX - ra.width * 0.1, rb.minY > ra.maxY { return true }
            return false
        }
    }
}
