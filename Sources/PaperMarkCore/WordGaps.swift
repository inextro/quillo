import PDFKit

/// PDFKit이 놓친 띄어쓰기를 PDF에 적힌 글자 자리로 찾는다.
/// 많은 논문에는 공백 문자가 없고 다음 글자를 조금 떨어뜨려 찍기만 한다. 양쪽을 맞추느라 단어 간격이 좁아진 줄에서
/// PDFKit은 "We implement this by"를 "Weimplementthisby"로 읽는다. PDFKit이 주는 글자 상자에는 이 간격이 글자 폭에
/// 섞여 있어서 쓸 수 없으므로, 쪽의 그리기 명령에서 글자의 자리와 폭을 직접 읽는다.
///
/// 규칙: 그 줄의 보통 글자 간격(중앙값)보다 글자 크기의 0.1배 넘게 더 벌어지면 띄어쓰기다.
/// 중앙값을 빼므로 자간을 일부러 벌린 제목도 끊지 않는다.
/// 폭을 알 수 없는 글꼴, 돌아간 글자, 세로쓰기는 건너뛴다. 그런 곳은 PDFKit이 읽은 그대로 둔다.
public enum WordGaps {
    /// 이어서 찍은 두 글자(쪽 좌표). start는 앞 글자의 왼쪽 끝, end는 뒤 글자의 오른쪽 끝.
    struct Pair {
        let start: CGFloat
        let end: CGFloat
        let baseline: CGFloat
        let size: CGFloat
        let isSpaced: Bool
    }

    private final class Box {
        let pairs: [Pair]   // start 순서
        let hasSpace: Bool
        let glyphs: [Glyph]   // x 순서
        init(_ pairs: [Pair], glyphs: [Glyph]) {
            self.pairs = pairs
            self.glyphs = glyphs
            hasSpace = pairs.contains(where: \.isSpaced)
        }
    }

    private static let cache = NSMapTable<PDFPage, Box>.weakToStrongObjects()
    private static let lock = NSLock()

    /// index 바로 앞에 PDFKit이 놓친 띄어쓰기가 있는가.
    public static func isMissingSpace(before index: Int, on page: PDFPage) -> Bool {
        guard index > 0 else { return false }
        let box = box(for: page)
        guard box.hasSpace,
              let a = page.selection(for: NSRange(location: index - 1, length: 1))?.bounds(for: page),
              let b = page.selection(for: NSRange(location: index, length: 1))?.bounds(for: page),
              a.height > 0, b.height > 0, a.midX < b.midX else { return false }
        // PDFKit은 틈을 양옆 글자 폭에 나눠 넣으므로 자리가 조금 어긋난다.
        let slack = 0.25 * max(a.height, b.height)
        let pairs = box.pairs
        var low = 0, high = pairs.count
        while low < high {
            let mid = (low + high) / 2
            if pairs[mid].start < a.minX - slack { low = mid + 1 } else { high = mid }
        }
        // 수식이 섞인 줄의 글자 상자는 옆줄까지 덮는다. 옆줄의 틈을 이 줄 것으로 보지 않도록,
        // 상자 안에서 두 글자와 자리가 맞는 쌍이 모두 떨어져 있을 때만 띄어쓰기로 본다. 엇갈리면 PDFKit이 읽은 대로 둔다.
        var found = false
        while low < pairs.count, pairs[low].start < a.minX + slack {
            let pair = pairs[low]
            low += 1
            guard abs(pair.start - a.minX) < 0.2 * pair.size, abs(pair.end - b.maxX) < 0.2 * pair.size,
                  pair.baseline > min(a.minY, b.minY) - 1, pair.baseline < max(a.maxY, b.maxY) else { continue }
            guard pair.isSpaced else { return false }
            found = true
        }
        return found
    }

    /// 글자 크기. 글꼴 정보를 읽지 않으므로 macOS의 "글꼴 다운로드" 창이 뜨지 않는다.
    /// 자리를 읽지 못했거나 상자가 옆줄까지 덮어 크기가 다른 글자가 함께 걸리면 nil.
    static func size(at index: Int, on page: PDFPage) -> CGFloat? {
        guard let a = page.selection(for: NSRange(location: index, length: 1))?.bounds(for: page), a.width > 0, a.height > 0 else { return nil }
        let glyphs = box(for: page).glyphs, slack = 0.25 * a.height
        var low = 0, high = glyphs.count
        while low < high {
            let mid = (low + high) / 2
            if glyphs[mid].x < a.minX - slack { low = mid + 1 } else { high = mid }
        }
        var found: CGFloat?
        while low < glyphs.count, glyphs[low].x < a.minX + slack {
            let glyph = glyphs[low]
            low += 1
            guard abs(glyph.x - a.minX) < 0.2 * glyph.size, abs(glyph.x + glyph.width - a.maxX) < 0.2 * glyph.size,
                  glyph.baseline > a.minY - 1, glyph.baseline < a.maxY else { continue }
            if let found, abs(found - glyph.size) > 0.05 * found { return nil }
            found = glyph.size
        }
        return found
    }

    /// 놓친 띄어쓰기를 넣을 만한 두 글자인가. 수식 기호 사이에는 넣지 않는다.
    static func canSeparate(_ a: unichar, _ b: unichar) -> Bool {
        let closing: Set<unichar> = [0x2C, 0x2E, 0x3B, 0x3A, 0x3F, 0x21, 0x29, 0x5D, 0x201D, 0x2019]   // , . ; : ? ! ) ] ” ’
        let opening: Set<unichar> = [0x28, 0x5B, 0x201C, 0x2018]   // ( [ “ ‘
        return (Highlights.isAlphanumeric(a) || closing.contains(a)) && (Highlights.isAlphanumeric(b) || opening.contains(b))
    }

    /// 선택한 글에 PDFKit이 놓친 띄어쓰기를 채운다(복사, Claude에 붙이는 고른 글). 줄바꿈 등 나머지는 selection.string 그대로다.
    public static func text(of selection: PDFSelection) -> String {
        let whole = selection.string ?? ""
        let source = whole as NSString
        // selection.string은 쪽 글의 조각을 이어 붙인 것이라 자리가 다르다. 빈칸을 뺀 글자를 차례로 맞춰 가며 넣을 자리를 찾는다.
        var breaks: [Int] = []
        var at = 0
        for page in selection.pages {
            guard let text = page.string as NSString? else { continue }
            for r in 0..<selection.numberOfTextRanges(on: page) {
                let range = selection.range(at: r, on: page)
                for i in range.location..<min(NSMaxRange(range), text.length) where !isBlank(text.character(at: i)) {
                    let before = at
                    while at < source.length, isBlank(source.character(at: at)) { at += 1 }
                    guard at < source.length, source.character(at: at) == text.character(at: i) else { return whole }
                    if i > range.location, at == before, canSeparate(text.character(at: i - 1), text.character(at: i)),
                       isMissingSpace(before: i, on: page) { breaks.append(at) }
                    at += 1
                }
            }
        }
        guard !breaks.isEmpty else { return whole }
        let result = NSMutableString(string: whole)
        for index in breaks.reversed() { result.insert(" ", at: index) }
        return result as String
    }

    private static func isBlank(_ c: unichar) -> Bool {
        UnicodeScalar(c).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
    }

    private static func box(for page: PDFPage) -> Box {
        lock.lock()
        defer { lock.unlock() }
        if let box = cache.object(forKey: page) { return box }
        let lines = page.pageRef.map(GlyphReader.lines(of:)) ?? []
        let box = Box(lines.flatMap(pairs(in:)).sorted { $0.start < $1.start }, glyphs: lines.joined().sorted { $0.x < $1.x })
        cache.setObject(box, forKey: page)
        return box
    }

    /// 이어서 찍은 글자 하나. 폭에는 자간(Tc·Tw)을 넣지 않는다.
    struct Glyph {
        let x: CGFloat
        let baseline: CGFloat
        let width: CGFloat
        let size: CGFloat
    }

    static func pairs(in line: [Glyph]) -> [Pair] {
        let next = zip(line, line.dropFirst())
        let spaces = next.map { ($1.x - $0.x - $0.width) / $0.size }
        // 글자가 몇 개 없으면 보통 간격을 재기 어려우므로 0으로 본다.
        let usual: CGFloat = spaces.count >= 8 ? median(spaces) : 0
        return zip(next, spaces).map { pair, space in
            Pair(start: pair.0.x, end: pair.1.x + pair.1.width, baseline: pair.0.baseline, size: pair.0.size, isSpaced: space - usual > 0.1)
        }
    }

    private static func median(_ values: [CGFloat]) -> CGFloat {
        let sorted = values.sorted(), half = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[half] : (sorted[half - 1] + sorted[half]) / 2
    }
}

/// 쪽의 그리기 명령을 따라가며 글자의 자리와 폭을 모은다. 무슨 글자인지는 읽지 않는다.
private final class GlyphReader {
    private struct TextState {
        var ctm: CGAffineTransform
        var font: Font?
        var size: CGFloat = 0
        var charSpace: CGFloat = 0
        var wordSpace: CGFloat = 0
        var scale: CGFloat = 1
        var leading: CGFloat = 0
        var rise: CGFloat = 0
    }

    private final class Font {
        let widths: [Int: CGFloat]
        let fallback: CGFloat?   // 폭이 안 적힌 글자. nil이면 모르는 것으로 본다.
        let twoBytes: Bool

        init(widths: [Int: CGFloat], fallback: CGFloat?, twoBytes: Bool) {
            (self.widths, self.fallback, self.twoBytes) = (widths, fallback, twoBytes)
        }
    }

    private var state = TextState(ctm: .identity)
    private var stack: [TextState] = []
    private var matrix = CGAffineTransform.identity
    private var lineMatrix = CGAffineTransform.identity
    private var lost = false   // 폭을 모르는 글자 뒤로는 자리를 믿을 수 없다. 자리를 새로 잡을 때까지 건너뛴다.
    private var depth = 0
    private var fonts: [CGPDFDictionaryRef: Font?] = [:]
    private var line: [WordGaps.Glyph] = []
    private var lines: [[WordGaps.Glyph]] = []

    static func lines(of page: CGPDFPage) -> [[WordGaps.Glyph]] {
        let reader = GlyphReader()
        reader.scan(CGPDFContentStreamCreateWithPage(page))
        reader.endLine()
        return reader.lines
    }

    private func scan(_ stream: CGPDFContentStreamRef) {
        let scanner = CGPDFScannerCreate(stream, Self.operators, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
        CGPDFContentStreamRelease(stream)
    }

    // MARK: 글자

    private func show(_ string: CGPDFStringRef) {
        guard let font = state.font, let bytes = CGPDFStringGetBytePtr(string) else { lost = true; return }
        let count = CGPDFStringGetLength(string), step = font.twoBytes ? 2 : 1
        var i = 0
        while i + step <= count {
            let code = font.twoBytes ? Int(bytes[i]) << 8 | Int(bytes[i + 1]) : Int(bytes[i])
            i += step
            guard !lost, let width = font.widths[code] ?? font.fallback else { lost = true; endLine(); return }
            add(width: width)
            let space = state.charSpace + (!font.twoBytes && code == 32 ? state.wordSpace : 0)
            advance((width * state.size + space) * state.scale)
        }
    }

    private func add(width: CGFloat) {
        let place = matrix.concatenating(state.ctm)
        // 똑바로 선 글자만 본다.
        guard place.a > 0, place.d > 0, abs(place.b) < 0.001 * place.a, abs(place.c) < 0.5 * place.d else { endLine(); return }
        let origin = CGPoint(x: 0, y: state.rise).applying(place)
        let glyph = WordGaps.Glyph(x: origin.x, baseline: origin.y, width: width * state.size * state.scale * place.a, size: abs(state.size) * place.d)
        guard glyph.size > 0.1 else { endLine(); return }
        if let last = line.last {
            let space = (glyph.x - last.x - last.width) / last.size
            if abs(glyph.baseline - last.baseline) >= 0.5 || abs(glyph.size - last.size) >= 0.2 * last.size || space > 3 || space < -1 { endLine() }
        }
        line.append(glyph)
    }

    private func endLine() {
        if !line.isEmpty { lines.append(line) }
        line = []
    }

    private func advance(_ x: CGFloat) { matrix = CGAffineTransform(translationX: x, y: 0).concatenating(matrix) }

    private func moveLine(_ x: CGFloat, _ y: CGFloat) {
        lineMatrix = CGAffineTransform(translationX: x, y: y).concatenating(lineMatrix)
        matrix = lineMatrix
        lost = false
    }

    // MARK: 글꼴

    private func font(_ dictionary: CGPDFDictionaryRef) -> Font? {
        if let known = fonts[dictionary] { return known }
        let font = Self.readFont(dictionary)
        fonts[dictionary] = .some(font)
        return font
    }

    private static func readFont(_ font: CGPDFDictionaryRef) -> Font? {
        let type = name(font, "Subtype")
        if type == "Type0" {
            // 글자 번호가 곧 폭 표의 번호인 가로쓰기 글꼴만 읽는다. 다른 인코딩은 번호를 바꾸는 표가 필요하다.
            var descendants: CGPDFArrayRef?, child: CGPDFDictionaryRef?
            guard name(font, "Encoding") == "Identity-H", CGPDFDictionaryGetArray(font, "DescendantFonts", &descendants), let descendants,
                  CGPDFArrayGetDictionary(descendants, 0, &child), let child else { return nil }
            var widths: [Int: CGFloat] = [:], table: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(child, "W", &table), let table {
                var i = 0
                let count = CGPDFArrayGetCount(table)
                while i + 1 < count {
                    guard let first = number(table, i).map({ Int($0) }) else { break }
                    var list: CGPDFArrayRef?
                    if CGPDFArrayGetArray(table, i + 1, &list), let list {
                        for k in 0..<CGPDFArrayGetCount(list) { widths[first + k] = number(list, k).map { $0 / 1000 } }
                        i += 2
                    } else {
                        guard i + 2 < count, let last = number(table, i + 1).map({ Int($0) }), let width = number(table, i + 2),
                              first <= last, last <= 0xFFFF else { break }
                        for code in first...last { widths[code] = width / 1000 }
                        i += 3
                    }
                }
            }
            return Font(widths: widths, fallback: (number(child, "DW") ?? 1000) / 1000, twoBytes: true)
        }
        var table: CGPDFArrayRef?
        guard let first = number(font, "FirstChar").map({ Int($0) }), CGPDFDictionaryGetArray(font, "Widths", &table), let table else { return nil }
        var unit: CGFloat = 0.001, matrix: CGPDFArrayRef?, descriptor: CGPDFDictionaryRef?
        if type == "Type3" {
            guard CGPDFDictionaryGetArray(font, "FontMatrix", &matrix), let matrix, let a = number(matrix, 0) else { return nil }
            unit = a
        }
        var widths: [Int: CGFloat] = [:]
        for k in 0..<CGPDFArrayGetCount(table) { widths[first + k] = number(table, k).map { $0 * unit } }
        let missing = CGPDFDictionaryGetDictionary(font, "FontDescriptor", &descriptor) ? descriptor.flatMap { number($0, "MissingWidth") } : nil
        return Font(widths: widths, fallback: missing.map { $0 * unit }, twoBytes: false)
    }

    private static func name(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        return CGPDFDictionaryGetName(dictionary, key, &value) ? value.map { String(cString: $0) } : nil
    }

    private static func number(_ dictionary: CGPDFDictionaryRef, _ key: String) -> CGFloat? {
        var value: CGPDFReal = 0
        return CGPDFDictionaryGetNumber(dictionary, key, &value) ? value : nil
    }

    private static func number(_ array: CGPDFArrayRef, _ index: Int) -> CGFloat? {
        var value: CGPDFReal = 0
        return CGPDFArrayGetNumber(array, index, &value) ? value : nil
    }

    // MARK: 명령

    private static func reader(_ info: UnsafeMutableRawPointer?) -> GlyphReader {
        Unmanaged<GlyphReader>.fromOpaque(info!).takeUnretainedValue()
    }

    /// 뒤에서부터 꺼낸 숫자 count개를 적힌 순서로 돌려준다.
    private static func numbers(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGFloat]? {
        var values: [CGFloat] = []
        for _ in 0..<count {
            var value: CGPDFReal = 0
            guard CGPDFScannerPopNumber(scanner, &value) else { return nil }
            values.append(value)
        }
        return values.reversed()
    }

    private static func transform(_ scanner: CGPDFScannerRef) -> CGAffineTransform? {
        numbers(scanner, 6).map { CGAffineTransform(a: $0[0], b: $0[1], c: $0[2], d: $0[3], tx: $0[4], ty: $0[5]) }
    }

    private static let operators: CGPDFOperatorTableRef = {
        let table = CGPDFOperatorTableCreate()!
        func on(_ name: String, _ callback: @escaping CGPDFOperatorCallback) { CGPDFOperatorTableSetCallback(table, name, callback) }
        on("q") { _, info in let r = reader(info); r.stack.append(r.state) }
        on("Q") { _, info in let r = reader(info); if let old = r.stack.popLast() { r.state = old } }
        on("cm") { s, info in let r = reader(info); if let m = transform(s) { r.state.ctm = m.concatenating(r.state.ctm) } }
        on("BT") { _, info in let r = reader(info); r.matrix = .identity; r.lineMatrix = .identity; r.lost = false }
        on("Tc") { s, info in if let n = numbers(s, 1) { reader(info).state.charSpace = n[0] } }
        on("Tw") { s, info in if let n = numbers(s, 1) { reader(info).state.wordSpace = n[0] } }
        on("Tz") { s, info in if let n = numbers(s, 1) { reader(info).state.scale = n[0] / 100 } }
        on("TL") { s, info in if let n = numbers(s, 1) { reader(info).state.leading = n[0] } }
        on("Ts") { s, info in if let n = numbers(s, 1) { reader(info).state.rise = n[0] } }
        on("Tf") { s, info in
            let r = reader(info)
            var name: UnsafePointer<CChar>?, dictionary: CGPDFDictionaryRef?
            guard let n = numbers(s, 1), CGPDFScannerPopName(s, &name), let name else { return }
            r.state.size = n[0]
            r.state.font = nil
            if let object = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(s), "Font", name),
               CGPDFObjectGetValue(object, .dictionary, &dictionary), let dictionary { r.state.font = r.font(dictionary) }
        }
        on("Td") { s, info in if let n = numbers(s, 2) { reader(info).moveLine(n[0], n[1]) } }
        on("TD") { s, info in if let n = numbers(s, 2) { let r = reader(info); r.state.leading = -n[1]; r.moveLine(n[0], n[1]) } }
        on("Tm") { s, info in if let m = transform(s) { let r = reader(info); r.matrix = m; r.lineMatrix = m; r.lost = false } }
        on("T*") { _, info in let r = reader(info); r.moveLine(0, -r.state.leading) }
        on("Tj") { s, info in var text: CGPDFStringRef?; if CGPDFScannerPopString(s, &text), let text { reader(info).show(text) } }
        on("'") { s, info in
            let r = reader(info)
            var text: CGPDFStringRef?
            r.moveLine(0, -r.state.leading)
            if CGPDFScannerPopString(s, &text), let text { r.show(text) }
        }
        on("\"") { s, info in
            let r = reader(info)
            var text: CGPDFStringRef?
            guard CGPDFScannerPopString(s, &text), let text, let n = numbers(s, 2) else { return }
            (r.state.wordSpace, r.state.charSpace) = (n[0], n[1])
            r.moveLine(0, -r.state.leading)
            r.show(text)
        }
        on("TJ") { s, info in
            let r = reader(info)
            var array: CGPDFArrayRef?
            guard CGPDFScannerPopArray(s, &array), let array else { return }
            for i in 0..<CGPDFArrayGetCount(array) {
                var text: CGPDFStringRef?
                if CGPDFArrayGetString(array, i, &text), let text {
                    r.show(text)
                } else if let n = number(array, i) {
                    r.advance(-n / 1000 * r.state.size * r.state.scale)
                }
            }
        }
        on("Do") { s, info in
            // 그림처럼 넣은 쪽 조각(Form XObject) 안의 글자
            let r = reader(info)
            var name: UnsafePointer<CChar>?, stream: CGPDFStreamRef?, matrix: CGPDFArrayRef?, resources: CGPDFDictionaryRef?
            let parent = CGPDFScannerGetContentStream(s)
            guard r.depth < 8, CGPDFScannerPopName(s, &name), let name, let object = CGPDFContentStreamGetResource(parent, "XObject", name),
                  CGPDFObjectGetValue(object, .stream, &stream), let stream, let dictionary = CGPDFStreamGetDictionary(stream),
                  GlyphReader.name(dictionary, "Subtype") == "Form" else { return }
            let saved = (r.state, r.stack, r.matrix, r.lineMatrix, r.lost)
            if CGPDFDictionaryGetArray(dictionary, "Matrix", &matrix), let matrix {
                let m = (0..<6).map { number(matrix, $0) ?? 0 }
                r.state.ctm = CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5]).concatenating(r.state.ctm)
            }
            r.depth += 1
            r.stack = []
            // 자원을 따로 적지 않은 조각은 바깥 것을 쓴다(parent).
            if CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources {
                r.scan(CGPDFContentStreamCreateWithStream(stream, resources, parent))
            }
            r.depth -= 1
            r.endLine()
            (r.state, r.stack, r.matrix, r.lineMatrix, r.lost) = saved
        }
        return table
    }()
}
