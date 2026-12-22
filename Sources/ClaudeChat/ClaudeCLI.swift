import Foundation
import PaperMarkCore

/// 이 Mac의 `claude` CLI를 찾는다. GUI 앱에는 셸 PATH가 없으므로 정해진 순서로 찾는다.
public enum ClaudeLocator {
    /// 흔히 설치되는 자리(홈 기준 상대 경로는 `~/`로 시작).
    public static let commonPaths = ["~/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                                     "~/.claude/local/claude"]

    /// 1) 설정에 적힌 경로 2) 흔한 자리 3) 로그인 셸의 `command -v claude`(시간이 걸리므로 마지막).
    public static func find(configured: String? = nil,
                            home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            shellLookup: () -> String? = loginShellLookup) -> URL? {
        func expand(_ path: String) -> String {
            path.hasPrefix("~/") ? home.appendingPathComponent(String(path.dropFirst(2))).path : path
        }
        func usable(_ path: String) -> URL? {
            FileManager.default.isExecutableFile(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        if let configured, !configured.isEmpty, let url = usable(expand(configured)) { return url }
        for path in commonPaths { if let url = usable(expand(path)) { return url } }
        if let found = shellLookup()?.trimmingCharacters(in: .whitespacesAndNewlines), found.hasPrefix("/") {
            return usable(found)
        }
        return nil
    }

    /// `zsh -lc 'command -v claude'`. 앱에서 한 번만 부르고 결과를 기억해 둔다.
    public static func loginShellLookup() -> String? {
        run(URL(fileURLWithPath: "/bin/zsh"), ["-lc", "command -v claude"], timeout: 5)
    }

    /// `claude --version`의 첫 줄(예: "2.1.332 (Claude Code)"). 실행되지 않으면 nil.
    public static func version(of executable: URL) -> String? {
        run(executable, ["--version"], timeout: 10)?
            .split(separator: "\n").first.map(String.init)
    }

    static func run(_ executable: URL, _ arguments: [String], timeout: TimeInterval, input: String? = nil,
                    workingDirectory: URL? = nil, environment: [String: String] = ClaudeEnvironment.make()) -> String? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        if let workingDirectory, FileManager.default.fileExists(atPath: workingDirectory.path) {
            process.currentDirectoryURL = workingDirectory
        }
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        let stdin = input.map { _ in Pipe() }
        if let stdin {
            // 읽기 전에 끝난 프로세스에 써도 SIGPIPE로 앱이 죽지 않게 한다.
            _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            process.standardInput = stdin
        } else {
            process.standardInput = FileHandle.nullDevice
        }
        do { try process.run() } catch { return nil }
        // 출력을 붙든 채 멈춘 프로세스도 제한 시간에 끊는다.
        let kill = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        if let stdin, let input {
            try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? stdin.fileHandleForWriting.close()
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        kill.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
}

/// GUI 앱에서 띄울 때 쓸 환경 변수. PATH에 흔한 자리를 더한다(claude가 다른 도구를 찾을 때 필요).
public enum ClaudeEnvironment {
    public static func make(base: [String: String] = ProcessInfo.processInfo.environment,
                            extra: [String: String] = [:]) -> [String: String] {
        var env = base
        let home = env["HOME"] ?? NSHomeDirectory()
        let wanted = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var parts = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in wanted where !parts.contains(dir) { parts.append(dir) }
        env["PATH"] = parts.joined(separator: ":")
        for (k, v) in extra { env[k] = v }
        return env
    }
}

/// 패널에서 고르는 모델과 effort. CLI에 그대로 넘기는 값이다.
public enum ClaudeModel: String, CaseIterable, Codable, Sendable {
    /// 성능이 좋은 순서. 메뉴도 이 순서로 보인다.
    case fable, opus, sonnet, haiku
    public static let `default`: ClaudeModel = .opus
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// 이 별칭이 가리키던 모델 ID(2026-12 기준). CLI가 알려 준 ID를 아직 모를 때 이름을 보이는 데만 쓴다.
    public var knownID: String {
        switch self {
        case .sonnet: "claude-sonnet-5-6"
        case .opus: "claude-opus-5-6"
        case .haiku: "claude-haiku-5-5"
        case .fable: "claude-fable-5-2"
        }
    }

    /// "claude-sonnet-5-5" → "Sonnet 5.5", "claude-opus-5" → "Opus 5"(뒤의 날짜는 버전이 아니다). 꼴이 다르면 nil.
    public static func displayName(of id: String) -> String? {
        guard let m = id.range(of: #"claude-[a-z]+-\d{1,2}(?!\d)(-\d{1,2}(?!\d))?"#, options: .regularExpression) else { return nil }
        let parts = id[m].split(separator: "-")
        return "\(parts[1].prefix(1).uppercased() + parts[1].dropFirst()) \(parts[2...].joined(separator: "."))"
    }
}

public enum ClaudeEffort: String, CaseIterable, Codable, Sendable {
    case low, medium, high, xhigh, max
    public static let `default`: ClaudeEffort = .medium
    public var title: String { rawValue }
    /// 메뉴·버튼에 보이는 이름.
    public var label: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .xhigh: "Extra High"
        case .max: "Max"
        }
    }
}

/// 한 번의 실행에 넘길 인자를 만든다.
public enum ClaudeCommand {
    /// `--system-prompt-snapshot off`를 아는 버전인지(2.1.267부터). 모르는 옵션을 넘기면 실행이 실패하므로 버전을 모르면 넘기지 않는다.
    public static func supportsFreshSystemPrompt(version: String?) -> Bool {
        guard let number = version.flatMap(ClaudeRelease.number(in:)) else { return false }
        return !Updates.isNewer("2.1.267", than: number)
    }

    public enum Session: Equatable, Sendable {
        /// 새 대화. 세션 ID를 미리 정해 넘긴다.
        case new(String)
        /// 이어 묻기.
        case resume(String)
    }

    public static func arguments(session: Session, model: ClaudeModel?, modelID: String? = nil, effort: ClaudeEffort?,
                                 systemPromptFile: URL, freshSystemPrompt: Bool = false) -> [String] {
        var args = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                    "--input-format", "stream-json",
                    "--tools", "",
                    "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#,
                    "--disable-slash-commands",
                    // 사용자 설정(~/.claude: 전역 CLAUDE.md, 훅)을 읽지 않는다. 논문 읽기에는 Quillo가 준 설명만 쓴다.
                    "--setting-sources", "project",
                    "--system-prompt-file", systemPromptFile.path]
        // Claude Code는 대화의 첫 시스템 프롬프트를 저장해 이어 물을 때도 그대로 쓴다. 끄지 않으면 고친 Instructions가 무시된다(이슈 #1).
        if freshSystemPrompt { args += ["--system-prompt-snapshot", "off"] }
        switch session {
        case .new(let id): args += ["--session-id", id]
        case .resume(let id): args += ["--resume", id]
        }
        // 정확한 ID를 알면 그대로 넘긴다(화면에 보인 모델이 답하게). 모르면 별칭.
        if let name = modelID ?? model?.rawValue { args += ["--model", name] }
        if let effort { args += ["--effort", effort.rawValue] }
        return args
    }
}

/// `claude auth status --json`: 로그인했는지, 어떤 계정·요금제인지. API를 부르지 않아 사용량이 들지 않는다.
public struct ClaudeAuthStatus: Equatable, Sendable {
    public var loggedIn: Bool
    public var email: String?
    public var subscription: String?
    public var organization: String?

    public init(loggedIn: Bool, email: String? = nil, subscription: String? = nil, organization: String? = nil) {
        self.loggedIn = loggedIn
        self.email = email
        self.subscription = subscription
        self.organization = organization
    }

    public static func parse(_ json: String) -> ClaudeAuthStatus? {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let loggedIn = obj["loggedIn"] as? Bool else { return nil }
        return ClaudeAuthStatus(loggedIn: loggedIn, email: obj["email"] as? String,
                                subscription: obj["subscriptionType"] as? String, organization: obj["orgName"] as? String)
    }

    /// "Team", "Max" 같은 보이는 이름.
    public var planName: String? {
        subscription.map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }
}

extension ClaudeLocator {
    /// 로그인 상태. 실행되지 않거나 읽지 못하면 nil.
    public static func authStatus(of executable: URL) -> ClaudeAuthStatus? {
        run(executable, ["auth", "status", "--json"], timeout: 10).flatMap(ClaudeAuthStatus.parse)
    }
}
