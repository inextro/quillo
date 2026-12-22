import Foundation
import PaperMarkCore

/// CLI가 지금 별칭(opus, sonnet…)을 어떤 모델로 돌리는지. 질문을 보내지 않으므로 사용량이 들지 않는다.
public enum ClaudeModelList {
    /// `initialize` 제어 요청 한 줄. 답(control_response)에 고를 수 있는 모델이 담겨 온다.
    static let request = #"{"type":"control_request","request_id":"quillo-models","request":{"subtype":"initialize"}}"# + "\n"

    static let arguments = ["-p", "--output-format", "stream-json", "--verbose", "--input-format", "stream-json",
                            "--tools", "", "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#,
                            "--disable-slash-commands", "--setting-sources", "project", "--no-session-persistence"]

    /// 실행하지 못했거나 옛 CLI라 답에 모델이 없으면 nil.
    public static func fetch(of executable: URL, workingDirectory: URL? = nil,
                             environment: [String: String] = ClaudeEnvironment.make()) -> [ClaudeModel: String]? {
        ClaudeLocator.run(executable, arguments, timeout: 10, input: request, workingDirectory: workingDirectory,
                          environment: environment).flatMap(parse)
    }

    public static func parse(_ output: String) -> [ClaudeModel: String]? {
        for line in output.split(separator: "\n") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  obj["type"] as? String == "control_response",
                  let outer = obj["response"] as? [String: Any], let inner = outer["response"] as? [String: Any],
                  let models = inner["models"] as? [[String: Any]] else { continue }
            var ids: [ClaudeModel: String] = [:]
            for m in models {
                guard let value = m["value"] as? String, let model = ClaudeModel(rawValue: value),
                      let id = m["resolvedModel"] as? String, ClaudeModel.displayName(of: id) != nil else { continue }
                ids[model] = id
            }
            return ids.isEmpty ? nil : ids
        }
        return nil
    }
}

/// 새 Claude Code가 나왔는지, 그 안에 새 모델이 있는지.
public struct ClaudeRelease: Equatable, Codable, Sendable {
    public struct Model: Equatable, Codable, Sendable {
        /// "Opus 5.6"
        public var name: String
        /// 이 모델이 들어간 Claude Code 버전.
        public var version: String
        public init(name: String, version: String) { self.name = name; self.version = version }
    }

    public var latest: String
    /// `latest`까지 나온 모델. nil이면 변경 기록을 읽지 못해 새 모델이 있는지 모른다.
    public var models: [Model]?

    public init(latest: String, models: [Model]?) { self.latest = latest; self.models = models }

    /// 설치된 버전에서 업데이트하면 무엇이 달라지는지. 최신이면 nil.
    public struct Notice: Equatable, Sendable {
        public var title: String
        public var detail: String
        public var hasNewModels: Bool
    }

    public func notice(installed: String) -> Notice? {
        guard Updates.isNewer(latest, than: installed) else { return nil }
        let versions = "Claude Code \(installed) → \(latest)"
        guard let models else {
            return Notice(title: "Claude Code update available", detail: versions, hasNewModels: false)
        }
        let new = models.filter { Updates.isNewer($0.version, than: installed) && !Updates.isNewer($0.version, than: latest) }
        // 같은 종류가 여러 번 나왔으면 가장 새것만(변경 기록은 최신이 위).
        var seen = Set<Substring>()
        let names = new.map(\.name).filter { seen.insert($0.split(separator: " ")[0]).inserted }
            .sorted { rank($0) < rank($1) }
        if names.isEmpty {
            return Notice(title: "Claude Code update available", detail: "\(versions)\nNo new models", hasNewModels: false)
        }
        return Notice(title: "New model\(names.count > 1 ? "s" : ""): \(names.joined(separator: ", "))",
                      detail: "\(versions)", hasNewModels: true)
    }

    /// 메뉴와 같은 순서.
    private func rank(_ name: String) -> Int {
        ClaudeModel.allCases.firstIndex { name.hasPrefix($0.title) } ?? ClaudeModel.allCases.count
    }

    /// "2.1.354 (Claude Code)" → "2.1.354"
    public static func number(in version: String) -> String? {
        version.range(of: #"^\d+\.\d+\.\d+"#, options: .regularExpression).map { String(version[$0]) }
    }

    /// 변경 기록에서 모델 출시 줄("- Added Claude Opus 5.6 (`claude-opus-5-6`), now the default…")만 뽑는다.
    public static func models(inChangelog text: String) -> [Model] {
        var out: [Model] = [], version: String?
        for line in text.split(separator: "\n") {
            if line.hasPrefix("## ") { version = number(in: String(line.dropFirst(3))); continue }
            guard let version, line.hasPrefix("- "),
                  let r = line.range(of: #"^- (Added|Introducing) Claude (Opus|Sonnet|Haiku|Fable) \d+(\.\d+)?(?= \(`claude-|:|,)"#,
                                     options: .regularExpression) else { continue }
            out.append(Model(name: line[r].split(separator: " ").suffix(2).joined(separator: " "), version: version))
        }
        return out
    }

    /// 이 설치가 받게 될 배포 채널. Homebrew 기본 cask와 `autoUpdatesChannel: stable`은 며칠 늦은 stable을 받는다.
    public static func channel(executable: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let real = executable.resolvingSymlinksInPath().path
        if real.contains("/Caskroom/") { return real.contains("/claude-code@latest/") ? "latest" : "stable" }
        if let data = try? Data(contentsOf: home.appendingPathComponent(".claude/settings.json")),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           obj["autoUpdatesChannel"] as? String == "stable" { return "stable" }
        return "latest"
    }

    private static let tagsURL = URL(string: "https://registry.npmjs.org/-/package/@anthropic-ai/claude-code/dist-tags")!
    private static let changelogURL = URL(string: "https://raw.githubusercontent.com/anthropics/claude-code/main/CHANGELOG.md")!

    /// 공개된 최신 버전을 본다. 설치된 버전이 최신이면 변경 기록은 받지 않는다. 사용자 정보는 보내지 않는다.
    public static func fetch(channel: String, installed: String) async -> ClaudeRelease? {
        guard let data = await get(tagsURL),
              let tags = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let latest = tags[channel].flatMap(number(in:)) else { return nil }
        guard Updates.isNewer(latest, than: installed) else { return ClaudeRelease(latest: latest, models: nil) }
        let text = await get(changelogURL).flatMap { String(data: $0, encoding: .utf8) }
        // 그 버전 칸이 아직 없으면 새 모델이 없다고 말할 수 없다.
        guard let text, text.contains("## \(latest)\n") else { return ClaudeRelease(latest: latest, models: nil) }
        return ClaudeRelease(latest: latest, models: models(inChangelog: text))
    }

    private static func get(_ url: URL) async -> Data? {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

extension ClaudeLocator {
    /// `claude update`. 끝난 뒤의 버전을 돌려준다. 버전이 그대로면 업데이트되지 않은 것이다.
    public static func update(_ executable: URL, timeout: TimeInterval = 600) -> String? {
        _ = run(executable, ["update"], timeout: timeout)
        return version(of: executable).flatMap(ClaudeRelease.number(in:))
    }
}
