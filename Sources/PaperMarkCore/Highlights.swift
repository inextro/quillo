import PDFKit

/// 페이지에 붙은(또는 붙일) 형광펜 주석 하나.
public struct PlacedHighlight {
    public let page: PDFPage
    public let annotation: PDFAnnotation

    public init(page: PDFPage, annotation: PDFAnnotation) {
        self.page = page
        self.annotation = annotation
    }
}

/// 네모난 형광펜. PDFKit은 형광펜 양 끝을 둥글게 그리고 그 모양을 PDF에도 저장한다.
/// PDF Expert에서 칠한 것과 같게 직접 네모로 그린다. 저장할 때도 이 그림이 주석의 모양(/AP)으로 들어가 다른 앱에서도 네모다.
final class SquareHighlight: PDFAnnotation {
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        context.setBlendMode(.multiply)
        // 다른 앱이 주석에 따로 적은 투명도(/CA)
        if let alpha = value(forAnnotationKey: PDFAnnotationKey(rawValue: "/CA")) as? NSNumber { context.setAlpha(CGFloat(truncating: alpha)) }
        context.setFillColor(color.cgColor)
        context.fill(Highlights.rects(of: self))
        context.restoreGState()
    }
}

/// 파일에서 읽는 형광펜도 SquareHighlight로 만들게 한다. PDFKit은 네모로 저장된 형광펜도 다시 열면 둥글게 그릴 때가 있다.
/// 그래서 예전에 둥글게 저장된 것도 화면에서는 네모로 보인다. 파일에 저장된 모양은 바꾸지 않는다.
/// 쪽을 읽기 전에 문서의 delegate로 넣어야 한다.
public final class SquareHighlightReader: NSObject, PDFDocumentDelegate {
    public static let shared = SquareHighlightReader()

    public func `class`(forAnnotationType annotationType: String) -> AnyClass {
        annotationType.hasSuffix("Highlight") ? SquareHighlight.self : PDFAnnotation.self
    }
}

public enum Highlights {
    public static func isHighlight(_ annotation: PDFAnnotation) -> Bool {
        (annotation.type ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "Highlight"
    }

    /// 선택 영역을 페이지마다 표준 /Highlight 주석 하나로 만든다.
    /// 줄마다 QuadPoints 사각형 하나를 넣어 PDF Expert 등 다른 리더에서도 한 덩어리로 보이게 한다.
    public static func make(from selection: PDFSelection, color: NSColor, author: String? = nil) -> [PlacedHighlight] {
        var pages: [PDFPage] = []
        var rectsByPage: [ObjectIdentifier: [CGRect]] = [:], inkByPage: [ObjectIdentifier: [CGRect]] = [:]
        var glyphsByPage: [ObjectIdentifier: [CGRect]] = [:]
        for line in selection.selectionsByLine() {
            // 그림은 PDFKit이 글자 하나(U+FFFC)로 준다. 그림까지 칠하면 아래 설명글을 덮으므로 글만 칠한다.
            guard (line.string ?? "").contains(where: { $0 != "\u{FFFC}" && !$0.isWhitespace }) else { continue }
            for page in line.pages {
                let key = ObjectIdentifier(page)
                if glyphsByPage[key] == nil { glyphsByPage[key] = (0..<page.numberOfCharacters).map(page.characterBounds(at:)) }
                let r = line.bounds(for: page)
                guard r.width > 0.5, r.height > 0.5 else { continue }
                inkByPage[key, default: []].append(inkRect(of: line, on: page, glyphs: glyphsByPage[key]!))
                if rectsByPage[key] == nil { pages.append(page) }
                rectsByPage[key, default: []].append(r)
            }
        }
        return pages.map { page in
            PlacedHighlight(page: page, annotation: annotation(rects: joinLinePieces(rectsByPage[ObjectIdentifier(page)]!, ink: inkByPage[ObjectIdentifier(page)]!),
                                                                color: color, author: author))
        }
    }

    /// 한 줄에서 칠할 자리. PDFKit의 줄 상자는 글꼴에 따라 글자 크기의 0.9배에서 1.2배 넘게까지 달라서 그대로 칠하면
    /// 위아래 줄이 붙어 보이고, 큰 글머리표가 있으면 여러 줄 높이가 된다. 그래서 세로는 글자들의 보통 상자를 따르고,
    /// 글자 밑선에서 아래로 0.22배, 위로 0.72배까지만 칠한다(줄 상자가 알맞은 논문에서 PDF Expert가 칠하는 자리).
    /// glyphs는 그 쪽 글자들의 실제 모양 상자(characterBounds). 순서가 page.string과 어긋나므로 자리로만 찾는다.
    static func inkRect(of line: PDFSelection, on page: PDFPage, glyphs: [CGRect]) -> CGRect {
        let whole = line.bounds(for: page)
        guard let text = page.string as NSString? else { return whole }
        let indexes = textRanges(of: line, on: page).flatMap { $0.location..<min(NSMaxRange($0), text.length) }
            .filter { !isSpace(text.character(at: $0)) }
        let boxes = indexes.compactMap { page.selection(for: NSRange(location: $0, length: 1))?.bounds(for: page) }
            .filter { $0.height > 0.5 }
        guard let bottom = median(boxes.map(\.minY)), let top = median(boxes.map(\.maxY)), top - bottom > 0.5 else { return whole }
        // 세로로 쓴 글이나 돌아간 글자는 상자가 위아래로 흩어진다. 그런 것은 줄 상자 그대로 칠한다.
        guard boxes.filter({ $0.midY > bottom && $0.midY < top }).count * 10 >= boxes.count * 6 else { return whole }
        var (low, high) = (max(bottom, whole.minY), min(top, whole.maxY))
        if let (base, size) = baseline(of: boxes, glyphs: glyphs) {
            let (inkLow, inkHigh) = (base - 0.22 * size, base + 0.72 * size)
            // 줄 상자가 글자보다 훨씬 작게 나오는 PDF에서는 상자에 맞추지 않는다.
            let fits = high - low >= 0.8 * size
            (low, high) = fits ? (max(low, inkLow), min(high, inkHigh)) : (inkLow, inkHigh)
        }
        return CGRect(x: whole.minX, y: low, width: whole.width, height: high - low)
    }

    /// 글자들의 밑선. 줄 상자는 큰 글머리표나 수식 때문에 위아래 줄까지 덮기도 하므로, 상자 안의 모양들 가운데
    /// 이 글자들과 가로 자리가 가장 많이 들어맞는 높이를 고른다. 열에 넷도 안 맞으면 nil.
    ///
    /// 글자 크기는 폰트 속성(attributedString)으로 읽지 않는다. 읽으면 macOS가 같은 이름의 글꼴을 찾다가 "글꼴 다운로드" 창을
    /// 띄울 수 있다. 대신 같은 밑선에 놓인 키 큰 글자(b, d, 대문자)의 높이가 크기의 0.7배인 것을 쓴다.
    private static func baseline(of boxes: [CGRect], glyphs: [CGRect]) -> (base: CGFloat, size: CGFloat)? {
        guard let first = boxes.first else { return nil }
        let area = boxes.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -1, dy: -1)
        let short = boxes.count < 8
        // 첨자가 있는 짧은 조각의 상자는 아랫줄 글자까지 걸치므로 위아래 가장자리에 있는 모양은 뺀다.
        let inner = short ? area.insetBy(dx: 0, dy: 0.15 * area.height) : area
        let near = glyphs.filter { $0.height > 0.5 && $0.width > 0.1 && inner.contains(CGPoint(x: $0.midX, y: $0.midY)) }
        // 글자마다 가로가 들어맞는 모양들의 아래 끝
        let bottoms = boxes.map { box in
            near.filter { $0.minX > box.minX - 0.6 && $0.maxX < box.maxX + 0.6 && $0.width > 0.3 * box.width }.map(\.minY)
        }
        // 목차의 점선("Behavior Clustering . . . .")은 점이 글자보다 많으므로 작은 모양은 빼고 잰다.
        let heights = near.map(\.height).sorted()
        guard let tallest = heights.isEmpty ? nil : heights[(heights.count - 1) * 97 / 100],
              let height = median(heights.filter { $0 > 0.35 * tallest }) else { return nil }
        let slack = 0.12 * height   // 소문자 높이의 0.12배 = 글자 크기의 0.06배쯤
        func votes(_ base: CGFloat) -> Int { bottoms.filter { $0.contains { abs($0 - base) < slack } }.count }
        let candidates = Set(bottoms.joined().map { ($0 * 2).rounded() / 2 })
        // 짧은 조각("nⁱ")은 첨자와 본문이 비기 쉬우므로, 같은 높이에 놓인 옆 글자가 많은 쪽을 고른다.
        func neighbors(_ base: CGFloat) -> Int {
            glyphs.filter { abs($0.minY - base) < slack && $0.midX > area.minX - 25 * height && $0.midX < area.maxX + 25 * height }.count
        }
        let scored = candidates.map { (base: $0, votes: votes($0)) }, most = scored.map(\.votes).max() ?? 0
        guard let best = scored.filter({ $0.votes * 2 >= most && (short || $0.votes == most) })
            .map({ (base: $0.base, near: neighbors($0.base)) }).max(by: { ($0.near, $0.base) < ($1.near, $1.base) })?.base,
              votes(best) * 5 >= boxes.count * (short ? 1 : 2) else { return nil }
        guard let base = median(bottoms.joined().filter { abs($0 - best) < slack }) else { return nil }
        // 고른 글이 짧으면("we") 키 큰 글자가 없을 수 있어 같은 줄의 옆 글자까지 본다.
        let tops = glyphs.filter { abs($0.minY - base) < slack && $0.height > 0.5 && $0.width > 0.1
            && $0.midX > area.minX - 25 * height && $0.midX < area.maxX + 25 * height && $0.height < 4 * height }
            .map { $0.maxY - base }.filter { $0 > 0.6 * height }.sorted()
        guard !tops.isEmpty else { return nil }
        return (base, tops[tops.count * 17 / 20] / 0.7)
    }

    private static func median(_ values: [CGFloat]) -> CGFloat? {
        values.isEmpty ? nil : values.sorted()[values.count / 2]
    }

    /// 색만 바꾼 새 형광펜. PDFKit은 주석의 색을 바꾸면 모양을 둥글게 다시 그리므로 네모난 것으로 바꿔 끼운다.
    public static func recolored(_ old: PDFAnnotation, to color: NSColor) -> PDFAnnotation {
        let new = annotation(rects: rects(of: old), color: color, author: old.userName)
        for key in ["/NM", "/CreationDate", "/Subj", "/RC"].map(PDFAnnotationKey.init(rawValue:)) {
            if let value = old.value(forAnnotationKey: key) { new.setValue(value, forAnnotationKey: key) }
        }
        new.contents = old.contents
        new.popup = old.popup
        return new
    }

    /// PDFKit의 selectionsByLine()은 한 줄을 여러 조각으로 나눠 돌려주기도 한다: "From Figure ", "3, ", "we".
    /// 조각 사이의 단어 간격은 어느 조각에도 들지 않아서 그대로 칠하면 형광펜이 단어 사이에서 끊긴다.
    /// 그래서 같은 줄에서 글자 1.5개 너비 안으로 이어지는 앞뒤 조각을 한 사각형으로 합친다. 단 사이 여백처럼 넓은 틈은 둔다.
    ///
    /// 첨자가 든 조각("j,d ∈Ni")은 아래로 길어 다음 줄과 절반 넘게 겹치기도 한다. 그래서 지금까지 합친 사각형이 아니라
    /// 바로 앞 조각과 견주고, 높이가 거의 같거나 앞 조각의 오른쪽 끝 근처에서 이어질 때만 같은 줄로 본다(위아래로 쌓인 첨자는 글자 하나쯤 되돌아간다).
    /// 합친 높이는 가장 넓은 조각(본문)을 따른다. 높이가 2.5배 넘게 다르면(옆에 세로로 찍힌 arXiv 표시) 잇지 않는다.
    ///
    /// ink는 조각마다 실제로 칠할 자리(inkRect). 같은 줄인지는 PDFKit 상자로 가리고, 칠할 높이는 가장 넓은 조각의 ink를 쓴다.
    /// "nⁱ", "j,d ∈ N" 같은 짧은 조각은 혼자서는 줄의 밑선을 알기 어렵기 때문이다.
    public static func joinLinePieces(_ pieces: [CGRect], ink: [CGRect]? = nil) -> [CGRect] {
        var lines: [[CGRect]] = [], inks: [[CGRect]] = []
        for (index, r) in pieces.enumerated() {
            if let last = lines.last?.last, max(last.height, r.height) < 2.5 * min(last.height, r.height), touches(last, r, slack: 1.5 * max(last.height, r.height)),
               r.minX > min(last.midX, last.maxX - min(r.height, last.height)) || abs(r.midY - last.midY) < 0.25 * min(r.height, last.height) {
                lines[lines.count - 1].append(r)
                inks[inks.count - 1].append(ink?[index] ?? r)
            } else {
                lines.append([r])
                inks.append([ink?[index] ?? r])
            }
        }
        return trimmingOverlaps(zip(lines, inks).map { line, ink in
            let whole = line.dropFirst().reduce(line[0]) { $0.union($1) }
            let body = ink.max { $0.width < $1.width }!
            return CGRect(x: whole.minX, y: body.minY, width: whole.width, height: body.height)
        })
    }

    /// 한 주석 안에서도 사각형이 겹친 자리는 두 번 칠해져 진하게 보인다. 많이 겹친 사각형은 겹친 만큼 잘라 내고,
    /// 다른 사각형에 거의 들어간 것은 뺀다. 이웃한 줄끼리 1~2pt 겹치는 것은 눈에 띄지 않아 그대로 둔다.
    static func trimmingOverlaps(_ rects: [CGRect]) -> [CGRect] {
        func rect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect { CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) }
        var out: [CGRect] = []
        next: for var r in rects {
            var i = 0
            while i < out.count {
                let o = out[i], both = o.intersection(r)
                guard !both.isNull, both.width > 1, both.height > 0.25 * min(o.height, r.height) else { i += 1; continue }
                let area = both.width * both.height
                if area >= 0.7 * r.width * r.height { continue next }
                if area >= 0.7 * o.width * o.height { out.remove(at: i); continue }
                // 줄 가운데 낀 키 큰 조각(문장 속 그림, 큰 기호)은 빼고 줄을 남긴다. 옆으로 자르면 줄의 반쪽이 사라진다.
                if both.width >= 0.7 * r.width, o.width > 2 * r.width, r.height > o.height, both.height > 0.8 * o.height { continue next }
                if both.width >= 0.7 * o.width, r.width > 2 * o.width, o.height > r.height, both.height > 0.8 * r.height { out.remove(at: i); continue }
                if abs(o.midY - r.midY) > 0.4 * min(o.height, r.height) {
                    // 위아래 줄: 폭이 비슷하면 가운데서 나누고, 한쪽이 훨씬 좁으면(첨자) 좁은 쪽만 자른다.
                    let upper = o.midY > r.midY ? o : r, lower = o.midY > r.midY ? r : o
                    let cut = upper.width * 3 < lower.width ? both.maxY : lower.width * 3 < upper.width ? both.minY : both.midY
                    let top = rect(upper.minX, cut, upper.maxX, upper.maxY), bottom = rect(lower.minX, lower.minY, lower.maxX, cut)
                    (out[i], r) = o.midY > r.midY ? (top, bottom) : (bottom, top)
                } else if r.maxX > o.maxX {
                    r = rect(o.maxX, r.minY, r.maxX, r.maxY)
                } else {
                    r = rect(r.minX, r.minY, o.minX, r.maxY)
                }
                guard r.width > 0.5, r.height > 0.5 else { continue next }
                i += 1
            }
            out.append(r)
        }
        // 줄 간격이 좁거나 첨자가 있어 맞닿은 위아래 줄은 사이를 조금 벌린다.
        for i in out.indices { for j in out.indices where j > i {
            let (up, down) = out[i].midY > out[j].midY ? (i, j) : (j, i)
            let (a, b) = (out[up], out[down]), space = 0.08 * min(a.height, b.height), lack = space - (a.minY - b.maxY)
            guard lack > 0.01, a.midY - b.midY > 0.4 * min(a.height, b.height), min(a.maxX, b.maxX) - max(a.minX, b.minX) > 1 else { continue }
            guard lack < 0.4 * min(a.height, b.height) else { continue }
            out[up] = rect(a.minX, a.minY + lack / 2, a.maxX, a.maxY)
            out[down] = rect(b.minX, b.minY, b.maxX, b.maxY - lack / 2)
        } }
        return out
    }

    /// 선택 양 끝이 단어 중간이면 단어 끝까지 넓히고, 앞뒤 공백은 뺀다.
    /// 단어는 글자·숫자(와 아포스트로피)가 이어진 덩어리라서 문장부호에서는 넓히지 않는다.
    /// 그래서 "results.In"처럼 마침표 뒤 공백이 빠진 오타가 있어도 "results"까지만 잡힌다.
    /// 글자 크기가 확 바뀌는 곳도 경계로 본다. 그래서 "replay²¹⁻²³"처럼 인용 번호 위첨자가 붙어 있어도 "replay"까지만 잡힌다.
    /// PDFKit이 띄어쓰기를 놓쳐 여러 단어를 붙여 읽은 곳은 글자 사이 틈에서 멈춘다(WordGaps).
    /// 괄호는 짝을 맞춘다. "(word"를 잡으면 바로 뒤의 ")"까지 넓힌다.
    public static func snappedToWords(_ selection: PDFSelection) -> PDFSelection {
        guard let document = selection.pages.first?.document,
              let first = selection.pages.first, let last = selection.pages.last,
              let firstRange = textRanges(of: selection, on: first).first,
              let lastRange = textRanges(of: selection, on: last).last,
              let firstText = first.string as NSString?, let lastText = last.string as NSString? else { return selection }
        var start = firstRange.location
        var end = lastRange.location + lastRange.length   // 끝은 포함하지 않는 위치
        let sameRun = first === last
        // 앞뒤 공백 빼기
        while start < firstText.length, isSpace(firstText.character(at: start)), !(sameRun && start >= end) { start += 1 }
        while end > 0, isSpace(lastText.character(at: end - 1)), !(sameRun && end <= start) { end -= 1 }
        guard !(sameRun && start >= end) else { return selection }
        // 단어 중간이면 넓히기
        while start > 0, isWord(firstText, at: start - 1, on: first), isWord(firstText, at: start, on: first),
              sameSize(on: first, start - 1, start), !WordGaps.isMissingSpace(before: start, on: first) { start -= 1 }
        while end < lastText.length, isWord(lastText, at: end - 1, on: last), isWord(lastText, at: end, on: last),
              sameSize(on: last, end - 1, end), !WordGaps.isMissingSpace(before: end, on: last) { end += 1 }
        guard let snapped = document.selection(from: first, atCharacterIndex: start, to: last, atCharacterIndex: end - 1)
        else { return selection }
        // 짝이 안 맞는 괄호가 있으면 바로 옆의 짝 괄호까지 넓힌다: "(word" → "(word)"
        let (open, close) = unmatchedBrackets(in: snapped.string ?? "")
        var (newStart, newEnd) = (start, end)
        for opener in open.reversed() {
            guard newEnd < lastText.length, lastText.character(at: newEnd) == brackets[opener] else { break }
            newEnd += 1
        }
        for closer in close {
            guard newStart > 0, brackets[firstText.character(at: newStart - 1)] == closer else { break }
            newStart -= 1
        }
        guard (newStart, newEnd) != (start, end) else { return snapped }
        return document.selection(from: first, atCharacterIndex: newStart, to: last, atCharacterIndex: newEnd - 1) ?? snapped
    }

    /// 더블클릭으로 PDFKit이 잡은 단어를 다시 고른다. PDFKit은 "‘t-SNE’"에서 "-SNE’"처럼 문장부호를 섞어 잡으므로
    /// 선택 안의 첫 글자에서 단어를 새로 찾는다. 더블클릭한 채 끌어 여러 단어를 잡았거나 글자가 없으면 nil.
    /// PDFKit이 띄어쓰기를 놓쳐 여러 단어를 한 덩어리로 잡았으면 그중 누른 자리(point, 쪽 좌표)의 단어를 고른다.
    public static func doubleClickedWord(_ selection: PDFSelection, at point: CGPoint? = nil) -> PDFSelection? {
        guard selection.pages.count == 1, let page = selection.pages.first, let text = page.string as NSString?,
              let range = textRanges(of: selection, on: page).first,
              !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isWhitespace),
              let index = (range.location..<NSMaxRange(range)).first(where: { isAlphanumeric(text.character(at: $0)) })
        else { return nil }
        if let point, let clicked = letter(nearest: point, in: range, of: text, on: page), clicked > index,
           (index + 1...clicked).contains(where: { WordGaps.isMissingSpace(before: $0, on: page) }) {
            return word(at: clicked, on: page)
        }
        return word(at: index, on: page)
    }

    /// range 안에서 point에 가로로 가장 가까운 글자. PDFPage.characterIndex(at:)는 page.string의 순서와 어긋나서 쓰지 않는다.
    private static func letter(nearest point: CGPoint, in range: NSRange, of text: NSString, on page: PDFPage) -> Int? {
        func distance(_ index: Int) -> CGFloat {
            guard let box = page.selection(for: NSRange(location: index, length: 1))?.bounds(for: page), box.width > 0 else { return .infinity }
            return max(box.minX - point.x, point.x - box.maxX, 0)
        }
        return (range.location..<min(NSMaxRange(range), text.length)).filter { isAlphanumeric(text.character(at: $0)) }
            .map { (index: $0, distance: distance($0)) }.min { $0.distance < $1.distance }?.index
    }

    /// index의 글자가 속한 단어. 글자·숫자와 그 사이에 낀 아포스트로피·하이픈을 한 단어로 본다:
    /// "don't", "t-SNE". 위첨자는 넣지 않는다.
    public static func word(at index: Int, on page: PDFPage) -> PDFSelection? {
        guard let text = page.string as NSString?, index >= 0, index < text.length,
              isWord(text, at: index, on: page, joiners: wordJoiners) else { return nil }
        var start = index, end = index + 1
        while start > 0, isWord(text, at: start - 1, on: page, joiners: wordJoiners),
              sameSize(on: page, start - 1, start), !WordGaps.isMissingSpace(before: start, on: page) { start -= 1 }
        while end < text.length, isWord(text, at: end, on: page, joiners: wordJoiners),
              sameSize(on: page, end - 1, end), !WordGaps.isMissingSpace(before: end, on: page) { end += 1 }
        return page.selection(for: NSRange(location: start, length: end - start))
    }

    static let apostrophes: Set<unichar> = [0x27, 0x2019]   // ' ’
    static let wordJoiners = apostrophes.union([0x2D, 0x2010])   // - ‐

    /// 여는 괄호 → 닫는 괄호
    static let brackets: [unichar: unichar] = [0x28: 0x29, 0x5B: 0x5D, 0x7B: 0x7D, 0x201C: 0x201D]   // () [] {} “”

    /// 짝이 없는 여는 괄호(바깥 → 안쪽 순)와 닫는 괄호(안쪽 → 바깥 순).
    static func unmatchedBrackets(in text: String) -> (open: [unichar], close: [unichar]) {
        var open: [unichar] = [], close: [unichar] = []
        for c in text.utf16 {
            if brackets[c] != nil {
                open.append(c)
            } else if brackets.values.contains(c) {
                if let last = open.last, brackets[last] == c { open.removeLast() } else { close.append(c) }
            }
        }
        return (open, close)
    }

    static func textRanges(of selection: PDFSelection, on page: PDFPage) -> [NSRange] {
        (0..<selection.numberOfTextRanges(on: page)).map { selection.range(at: $0, on: page) }.filter { $0.length > 0 }
    }

    /// index의 글자가 단어의 일부인가. 아포스트로피(joiners)는 양옆이 같은 크기의 글자일 때만 단어 안으로 본다.
    /// 그래서 "don't"는 한 단어지만 "users'"나 ‘replay’²⁵의 따옴표까지 넓히지는 않는다.
    static func isWord(_ text: NSString, at index: Int, on page: PDFPage, joiners: Set<unichar> = apostrophes) -> Bool {
        let c = text.character(at: index)
        guard joiners.contains(c) else { return isAlphanumeric(c) }
        return index > 0 && index + 1 < text.length
            && isAlphanumeric(text.character(at: index - 1)) && isAlphanumeric(text.character(at: index + 1))
            && sameSize(on: page, index - 1, index + 1)
    }

    static func isAlphanumeric(_ c: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(c) else { return true }   // 서로게이트 쌍의 반쪽은 글자로 본다
        return CharacterSet.alphanumerics.contains(scalar)
    }

    /// 두 글자의 폰트 크기가 비슷한가. 위첨자·아래첨자는 본문보다 작아서 여기서 갈린다.
    static func sameSize(on page: PDFPage, _ a: Int, _ b: Int) -> Bool {
        guard let x = fontSize(on: page, at: a), let y = fontSize(on: page, at: b) else { return true }
        return min(x, y) >= max(x, y) * 0.8
    }

    /// PDF에 적힌 크기를 먼저 쓴다. 폰트 속성을 읽으면 macOS가 "글꼴 다운로드" 창을 띄울 수 있어서, 못 읽을 때만 쓴다.
    static func fontSize(on page: PDFPage, at index: Int) -> CGFloat? {
        if let size = WordGaps.size(at: index, on: page) { return size }
        guard let text = page.selection(for: NSRange(location: index, length: 1))?.attributedString, text.length > 0
        else { return nil }
        return (text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize
    }

    static func isSpace(_ c: unichar) -> Bool {
        Unicode.Scalar(c).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false
    }

    /// 줄 사각형들(페이지 좌표)로 /Highlight 주석 하나를 만든다.
    static func annotation(rects: [CGRect], color: NSColor, author: String?) -> PDFAnnotation {
        let bounds = rects.dropFirst().reduce(rects[0]) { $0.union($1) }
        let annotation = SquareHighlight(bounds: bounds, forType: .highlight, withProperties: nil)
        annotation.color = color
        // PDFKit의 quadrilateralPoints는 주석 bounds 원점 기준 좌표다.
        annotation.quadrilateralPoints = rects.flatMap { r -> [NSValue] in
            [NSPoint(x: r.minX, y: r.maxY), NSPoint(x: r.maxX, y: r.maxY),
             NSPoint(x: r.minX, y: r.minY), NSPoint(x: r.maxX, y: r.minY)]
                .map { NSValue(point: NSPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY)) }
        }
        if let author { annotation.userName = author }
        annotation.modificationDate = Date()
        return annotation
    }

    /// 새 형광펜을 이미 있는 형광펜과 합친다. 겹치거나 같은 줄에서 맞닿는 기존 형광펜은
    /// 지우고, 새 형광펜과 합친 주석 하나(새 색)로 바꾼다. 그래서 겹친 곳도 한 겹으로 칠해진다.
    public static func merge(_ new: [PlacedHighlight], color: NSColor, author: String? = nil)
        -> (added: [PlacedHighlight], removed: [PlacedHighlight]) {
        var added: [PlacedHighlight] = [], removed: [PlacedHighlight] = []
        for h in new {
            var area = rects(of: h.annotation)
            var others = h.page.annotations.filter(isHighlight)
            var absorbed: [PDFAnnotation] = []
            // 합친 영역이 커지면 다른 형광펜과 새로 닿을 수 있어 더 없을 때까지 반복한다.
            while let i = others.firstIndex(where: { other in
                rects(of: other).contains { o in area.contains { touches(o, $0) } }
            }) {
                let other = others.remove(at: i)
                absorbed.append(other)
                area += rects(of: other)
            }
            guard !absorbed.isEmpty else { added.append(h); continue }
            let merged = annotation(rects: joinLines(area), color: color, author: author)
            let notes = absorbed.compactMap(\.contents).filter { !$0.isEmpty }
            if !notes.isEmpty { merged.contents = notes.joined(separator: "\n") }
            removed += absorbed.map { PlacedHighlight(page: h.page, annotation: $0) }
            added.append(PlacedHighlight(page: h.page, annotation: merged))
        }
        return (added, removed)
    }

    /// 같은 줄(세로로 절반 이상 겹침)에 있고 가로로 겹치거나 slack(기본 1pt) 안으로 붙어 있으면 맞닿은 것으로 본다.
    static func touches(_ a: CGRect, _ b: CGRect, slack: CGFloat = 1) -> Bool {
        let vertical = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        guard vertical >= 0.5 * min(a.height, b.height) else { return false }
        return a.minX <= b.maxX + slack && b.minX <= a.maxX + slack
    }

    /// 맞닿은 사각형을 줄마다 하나로 합치고 위에서 아래, 왼쪽에서 오른쪽 순서로 정렬한다.
    static func joinLines(_ rects: [CGRect]) -> [CGRect] {
        var lines: [CGRect] = []
        for r in rects {
            var current = r
            while let i = lines.firstIndex(where: { touches($0, current) }) {
                current = current.union(lines.remove(at: i))
            }
            lines.append(current)
        }
        return lines.sorted { abs($0.midY - $1.midY) > 1 ? $0.midY > $1.midY : $0.minX < $1.minX }
    }

    /// 주석이 실제로 칠한 사각형들(페이지 좌표). QuadPoints가 없으면 bounds 하나.
    public static func rects(of annotation: PDFAnnotation) -> [CGRect] {
        let origin = annotation.bounds.origin
        let points = (annotation.quadrilateralPoints ?? []).map { $0.pointValue }
        guard points.count >= 4, points.count % 4 == 0 else { return [annotation.bounds] }
        return stride(from: 0, to: points.count, by: 4).map { i in
            let quad = points[i..<i + 4]
            let xs = quad.map(\.x), ys = quad.map(\.y)
            return CGRect(x: xs.min()! + origin.x, y: ys.min()! + origin.y,
                          width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        }
    }

    public static func hit(_ annotation: PDFAnnotation, at point: CGPoint) -> Bool {
        rects(of: annotation).contains { $0.insetBy(dx: -1, dy: -1).contains(point) }
    }

    /// 페이지 좌표의 점 위에 있는 형광펜 중 가장 위(나중에 붙은) 것.
    public static func highlight(on page: PDFPage, at point: CGPoint) -> PDFAnnotation? {
        page.annotations.last { isHighlight($0) && hit($0, at: point) }
    }
}

/// 형광펜 말고도 PDF Expert 등에서 만든 사용자 주석(밑줄, 취소선, 펜, 메모, 도형 등)을 다룬다.
public enum Markups {
    /// 주석을 더하거나 지울 수 있는 PDF인가. 만든 쪽이 주석을 막아 둔 PDF에서는 PDFKit이 주석을 더하지도 지우지도 않고 아무 말이 없다.
    public static func canEdit(_ document: PDFDocument?) -> Bool { document?.allowsCommenting ?? true }

    /// 줄 단위 QuadPoints로 칠하는 텍스트 주석.
    public static let textMarkupTypes: Set<String> = ["Highlight", "Underline", "StrikeOut", "Squiggly"]
    /// 사용자가 만든 주석이 아닌 것(링크, 폼 필드, 메모의 팝업 창).
    static let systemTypes: Set<String> = ["Link", "Widget", "Popup"]

    public static func type(of annotation: PDFAnnotation) -> String {
        (annotation.type ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    public static func isUserMarkup(_ annotation: PDFAnnotation) -> Bool {
        !systemTypes.contains(type(of: annotation))
    }

    /// 색을 바꿀 수 있는 주석. 텍스트 상자는 /C가 배경색이라 제외한다.
    public static func isRecolorable(_ annotation: PDFAnnotation) -> Bool {
        isUserMarkup(annotation) && !["FreeText", "Stamp"].contains(type(of: annotation))
    }

    /// 우클릭 메뉴에 쓸 이름.
    public static func displayName(of annotation: PDFAnnotation) -> String {
        switch type(of: annotation) {
        case "Highlight": "Highlight"
        case "Underline": "Underline"
        case "StrikeOut": "Strikethrough"
        case "Squiggly": "Squiggly Underline"
        case "Ink": "Drawing"
        case "Text": "Note"
        case "FreeText": "Text Box"
        case "Square", "Circle", "Line", "Polygon", "PolyLine": "Shape"
        default: "Annotation"
        }
    }

    /// 점이 주석 위에 있는지(페이지 좌표). 텍스트 주석은 줄 사각형, 펜은 실제 선 근처, 나머지는 bounds.
    public static func hit(_ annotation: PDFAnnotation, at point: CGPoint) -> Bool {
        let kind = type(of: annotation)
        if textMarkupTypes.contains(kind) { return Highlights.hit(annotation, at: point) }
        if kind == "Ink", let paths = annotation.paths, !paths.isEmpty {
            // 펜 경로는 주석 bounds 원점 기준 좌표다. 선 두께에 여유를 더해 판정한다.
            let local = CGPoint(x: point.x - annotation.bounds.minX, y: point.y - annotation.bounds.minY)
            let width = max(annotation.border?.lineWidth ?? 1, 1) + 6
            return paths.contains {
                $0.cgPath.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
                    .contains(local)
            }
        }
        return annotation.bounds.insetBy(dx: -1, dy: -1).contains(point)
    }

    /// 점 위에 있는 사용자 주석 중 가장 위(나중에 붙은) 것.
    public static func markup(on page: PDFPage, at point: CGPoint) -> PDFAnnotation? {
        page.annotations.last { isUserMarkup($0) && hit($0, at: point) }
    }

    /// 지울 때 함께 지울 주석들: 주석 자신과, 같은 페이지에 붙은 메모 팝업 창.
    public static func removalSet(for annotation: PDFAnnotation, on page: PDFPage) -> [PlacedHighlight] {
        var result = [PlacedHighlight(page: page, annotation: annotation)]
        if let popup = annotation.popup, page.annotations.contains(where: { $0 === popup }) {
            result.append(PlacedHighlight(page: page, annotation: popup))
        }
        return result
    }
}
