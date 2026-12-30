import Foundation

/// 서지 정보를 어디서 어떻게 채울지. PaperLibrary 설정 창에서 고른다.
public struct LookupOptions: Equatable {
    /// 페이지 메타태그와 CrossRef·arXiv가 다르면 CrossRef·arXiv를 쓴다.
    public var preferOnline = true
    /// arXiv 논문인데 arXiv에 출판본 DOI가 적혀 있으면 출판본 정보를 쓴다.
    public var usePublishedVersion = true
    /// 제목을 첫 글자만 대문자로 바꾼다(지금 라이브러리 제목들의 표기).
    public var sentenceCase = true

    public init(preferOnline: Bool = true, usePublishedVersion: Bool = true, sentenceCase: Bool = true) {
        self.preferOnline = preferOnline
        self.usePublishedVersion = usePublishedVersion
        self.sentenceCase = sentenceCase
    }
}

/// DOI는 CrossRef에서, arXiv 번호는 arXiv API에서 서지 정보를 받아 온다.
public enum MetadataLookup {
    /// CrossRef는 느릴 때 6~13초 걸린다. Chrome 확장은 응답을 30초까지만 기다리므로 arXiv와 CrossRef를
    /// 이어서 물어도 그 안에 끝나게 잡는다.
    private static let arxivTimeout: TimeInterval = 8
    private static let crossrefTimeout: TimeInterval = 20

    private static let arxivSession = session(timeout: arxivTimeout)
    private static let crossrefSession = session(timeout: crossrefTimeout)

    /// pmcheck가 네트워크 없이 느린 응답과 오류를 흉내 낼 때만 넣는다. 첫 조회 전에 정해야 한다.
    nonisolated(unsafe) public static var protocolClasses: [AnyClass] = []

    private static func session(timeout: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.httpAdditionalHeaders = ["User-Agent": "PaperLibrary/0.1"]
        configuration.protocolClasses = protocolClasses + (configuration.protocolClasses ?? [])
        return URLSession(configuration: configuration)
    }

    /// 답은 왔지만 쓸 수 없는 상태(요청 제한, 서버 오류).
    private struct StatusError: LocalizedError {
        var status: Int
        var errorDescription: String? {
            status == 429 ? "too many requests. Try again in a few minutes." : "the server answered \(status)."
        }
    }

    /// 없으면 nil. 그 밖의 실패는 "없음"과 구별되게 던진다. arXiv는 형식이 틀린 번호에 400으로 답한다.
    private static func data(from url: URL, in session: URLSession, missing: Set<Int> = [404]) async throws -> Data? {
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if missing.contains(status) { return nil }
        guard status == 200 else { throw StatusError(status: status) }
        return data
    }

    /// 없는 DOI면 nil.
    public static func crossref(doi: String) async throws -> PaperMetadata? {
        let path = doi.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? doi
        guard let url = URL(string: "https://api.crossref.org/works/\(path)") else { return nil }
        return try await data(from: url, in: crossrefSession).flatMap(PaperMetadata.crossref)
    }

    public static func arxiv(id: String) async throws -> (metadata: PaperMetadata, publishedDOI: String?)? {
        guard let url = URL(string: "https://export.arxiv.org/api/query?id_list=\(id)") else { return nil }
        return try await data(from: url, in: arxivSession, missing: [400, 404]).flatMap(PaperMetadata.arxiv)
    }

    /// 제목과 첫 저자로 CrossRef에서 출판본(학회·저널 논문)을 찾는다. 대소문자·문장부호를 빼고 제목이 같은 것만 고른다.
    public static func publishedVersion(of preprint: PaperMetadata) async throws -> PaperMetadata? {
        guard !preprint.title.isEmpty, var components = URLComponents(string: "https://api.crossref.org/works") else { return nil }
        let family = preprint.creators.first?.family
        components.queryItems = [URLQueryItem(name: "query.bibliographic", value: preprint.title), URLQueryItem(name: "rows", value: "5")]
            + (family.map { [URLQueryItem(name: "query.author", value: $0)] } ?? [])
        guard let url = components.url else { return nil }
        guard let data = try await data(from: url, in: crossrefSession),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let works = (root["message"] as? [String: Any])?["items"] as? [[String: Any]] else { return nil }
        let title = PaperMetadata.titleKey(preprint.title)
        for work in works {
            guard let m = PaperMetadata.crossref(try JSONSerialization.data(withJSONObject: ["message": work])),
                  ["conferencePaper", "journalArticle"].contains(m.type), PaperMetadata.titleKey(m.title) == title,
                  family == nil || m.creators.first?.family.lowercased() == family?.lowercased() else { continue }
            return m
        }
        return nil
    }

    /// 페이지에서 읽은 정보를 CrossRef·arXiv로 채운다. 찾지 못하거나 실패하면 페이지 정보만 쓰고 그 사정을 warnings에 적는다.
    public static func complete(_ page: PaperMetadata, options: LookupOptions) async -> (PaperMetadata, warnings: [String]) {
        var warnings: [String] = []
        var online: PaperMetadata?
        if let id = page.arxivID, page.doi == nil || page.doi!.hasPrefix("10.48550/") {
            do {
                if let (preprint, published) = try await arxiv(id: id) {
                    online = preprint
                    // 출판본: arXiv에 적힌 DOI가 있으면 그것으로, 없으면 제목과 첫 저자로 CrossRef에서 찾는다.
                    if options.usePublishedVersion {
                        do {
                            let version = if let published { try await crossref(doi: published) }
                                          else { try await publishedVersion(of: preprint) }
                            if let version { online = version.merged(with: preprint, preferOther: false) }
                        } catch {
                            warnings.append("Could not check for a published version, so the arXiv details were used. "
                                            + "CrossRef lookup failed: \(error.localizedDescription)")
                        }
                    }
                } else {
                    warnings.append("arXiv has no paper \(id).")
                }
            } catch {
                warnings.append("arXiv lookup failed: \(error.localizedDescription)")
            }
        } else if let doi = page.doi {
            do {
                online = try await crossref(doi: doi)
                if online == nil { warnings.append("CrossRef has no record for \(doi).") }
            } catch {
                warnings.append("CrossRef lookup failed: \(error.localizedDescription)")
            }
        }
        var result = online.map { page.merged(with: $0, preferOther: options.preferOnline) } ?? page
        if options.sentenceCase { result.title = PaperMetadata.sentenceCase(result.title) }
        return (result, warnings)
    }
}
