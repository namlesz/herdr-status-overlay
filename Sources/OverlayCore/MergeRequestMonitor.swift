import Foundation

public enum MergeRequestReason: String, Codable, Equatable, Hashable, CaseIterable {
    case comment
    case pipelineFailed = "pipeline_failed"
    case conflict
    case changesRequested = "changes_requested"
    case readyToMerge = "ready_to_merge"
    case merged

    public var isBlocking: Bool { self != .readyToMerge && self != .merged }

    public var sortRank: Int {
        switch self {
        case .changesRequested: return 0
        case .comment: return 1
        case .pipelineFailed: return 2
        case .conflict: return 3
        case .readyToMerge: return 4
        case .merged: return 5
        }
    }

    public var shortLabel: String {
        switch self {
        case .comment: return "comment"
        case .pipelineFailed: return "pipeline failed"
        case .conflict: return "conflict"
        case .changesRequested: return "changes requested"
        case .readyToMerge: return "ready to merge"
        case .merged: return "Merged"
        }
    }
}

public struct MergeRequestAttention: Codable, Equatable, Hashable {
    public let id: String
    public let iid: Int
    public let repo: String
    public let reasons: [MergeRequestReason]
    public let detail: String?
    public let updatedAt: String
    public let commentTokens: [String]
    public let commentAuthors: [String: String]?
    public let pipelineToken: String?
    public let webURL: String?

    public init(id: String, iid: Int, repo: String, reasons: [MergeRequestReason],
                detail: String? = nil, updatedAt: String,
                commentTokens: [String] = [], commentAuthors: [String: String]? = nil,
                pipelineToken: String? = nil, webURL: String? = nil) {
        self.webURL = webURL
        self.id = id
        self.iid = iid
        self.repo = repo
        self.reasons = reasons
        self.detail = detail
        self.updatedAt = updatedAt
        self.commentTokens = commentTokens
        self.commentAuthors = commentAuthors
        self.pipelineToken = pipelineToken
    }

    public var isBlocking: Bool { reasons.contains(where: \.isBlocking) }
    public var isReadyToMerge: Bool { !isBlocking && reasons.contains(.readyToMerge) }
    public var isMerged: Bool { reasons == [.merged] }

    public var primaryReason: MergeRequestReason {
        reasons.min(by: { $0.sortRank < $1.sortRank }) ?? .comment
    }

    /// Unrelated edits and partial fixes must not restore a dismissed MR.
    public var attentionSignals: Set<String> {
        var signals = Set<String>()
        for reason in reasons {
            for signal in self.signals(for: reason) {
                signals.insert(signal)
            }
        }
        return signals
    }

    /// Returns a copy containing only reasons/signals that have not been dismissed, or nil if all are dismissed.
    public func filtering(excluding dismissedSignals: Set<String>) -> MergeRequestAttention? {
        guard !dismissedSignals.isEmpty else { return self }

        var visibleReasons: [MergeRequestReason] = []
        var visibleCommentTokens: [String] = []
        var visiblePipelineToken: String?

        for reason in reasons {
            switch reason {
            case .changesRequested, .conflict, .readyToMerge, .merged:
                if !dismissedSignals.contains(reason.rawValue) {
                    visibleReasons.append(reason)
                }
            case .pipelineFailed:
                let signal = Self.pipelineSignal(for: pipelineToken)
                if !dismissedSignals.contains(signal) {
                    visibleReasons.append(.pipelineFailed)
                    visiblePipelineToken = pipelineToken
                }
            case .comment:
                let activeTokens = commentTokens.filter { !$0.isEmpty }
                if !activeTokens.isEmpty {
                    let unseen = activeTokens.filter { !dismissedSignals.contains("comment:\($0)") }
                    if !unseen.isEmpty {
                        visibleReasons.append(.comment)
                        visibleCommentTokens = unseen
                    }
                } else {
                    let legacySignal = "comment:\(updatedAt)|\(detail ?? "")"
                    if !dismissedSignals.contains(legacySignal) {
                        visibleReasons.append(.comment)
                    }
                }
            }
        }

        guard !visibleReasons.isEmpty else { return nil }

        let visibleDetail: String?
        let visibleCommentAuthors: [String: String]?
        if visibleReasons.contains(.comment) {
            if !visibleCommentTokens.isEmpty {
                visibleDetail = resolvedCommentDetail(for: visibleCommentTokens)
                if let commentAuthors {
                    let tokenSet = Set(visibleCommentTokens)
                    let subset = commentAuthors.filter { tokenSet.contains($0.key) }
                    visibleCommentAuthors = subset.isEmpty ? nil : subset
                } else {
                    visibleCommentAuthors = nil
                }
            } else {
                visibleDetail = detail
                visibleCommentAuthors = nil
            }
        } else {
            visibleDetail = nil
            visibleCommentAuthors = nil
        }

        return MergeRequestAttention(
            id: id,
            iid: iid,
            repo: repo,
            reasons: visibleReasons,
            detail: visibleDetail,
            updatedAt: updatedAt,
            commentTokens: visibleCommentTokens,
            commentAuthors: visibleCommentAuthors,
            pipelineToken: visiblePipelineToken,
            webURL: webURL
        )
    }

    private func signals(for reason: MergeRequestReason) -> [String] {
        switch reason {
        case .changesRequested, .conflict, .readyToMerge, .merged:
            return [reason.rawValue]
        case .pipelineFailed:
            return [Self.pipelineSignal(for: pipelineToken)]
        case .comment:
            let activeTokens = commentTokens.filter { !$0.isEmpty }
            if !activeTokens.isEmpty {
                return activeTokens.map { "comment:\($0)" }
            }
            // Legacy fallback when a checker omits structured comment_tokens.
            return ["comment:\(updatedAt)|\(detail ?? "")"]
        }
    }

    private static func pipelineSignal(for pipelineToken: String?) -> String {
        if let pipelineToken, !pipelineToken.isEmpty {
            return "pipeline_failed:\(pipelineToken)"
        }
        return "pipeline_failed"
    }

    private func resolvedCommentDetail(for tokens: [String]) -> String? {
        guard let commentAuthors, !commentAuthors.isEmpty else { return detail }
        var bestAuthor: String?
        var bestTimestamp = ""
        var bestToken = ""
        for token in tokens {
            guard let author = commentAuthors[token], !author.isEmpty else { continue }
            let timestamp = Self.commentTokenTimestamp(token)
            if bestAuthor == nil || timestamp > bestTimestamp || (timestamp == bestTimestamp && token > bestToken) {
                bestAuthor = author
                bestTimestamp = timestamp
                bestToken = token
            }
        }
        return bestAuthor ?? detail
    }

    private static func commentTokenTimestamp(_ token: String) -> String {
        guard let first = token.firstIndex(of: ":") else { return "" }
        let afterFirst = token.index(after: first)
        guard afterFirst < token.endIndex,
              let second = token[afterFirst...].firstIndex(of: ":") else { return "" }
        let afterSecond = token.index(after: second)
        return afterSecond < token.endIndex ? String(token[afterSecond...]) : ""
    }

    /// Stable fingerprint of the current attention signals; unaffected by unrelated MR metadata edits.
    public var fingerprint: String {
        attentionSignals.sorted().joined(separator: "\u{1F}")
    }

    /// Compact single-line summary shown in the expanded overlay row.
    public var actionText: String {
        let parts = reasons.map { reason -> String in
            if reason == .comment, let detail, !detail.isEmpty {
                return "comment (\(detail))"
            }
            return reason.shortLabel
        }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        return detail ?? "needs attention"
    }
}

public struct MergeRequestSnapshot: Equatable {
    public enum State: Equatable {
        case disabled
        case waitingForMachine(String)
        case checking
        case ok
        case error(String)
    }

    public let state: State
    public let items: [MergeRequestAttention]
    public let dismissedCount: Int
    public let lastCheckedAt: UInt64?

    public init(state: State, items: [MergeRequestAttention] = [],
                dismissedCount: Int = 0, lastCheckedAt: UInt64? = nil) {
        self.state = state
        self.items = items
        self.dismissedCount = dismissedCount
        self.lastCheckedAt = lastCheckedAt
    }

    public static let disabled = MergeRequestSnapshot(state: .disabled)

    public var isEnabled: Bool { state != .disabled }
    public var isStale: Bool {
        if case .error = state { return true }
        return false
    }
    public var totalCount: Int { items.count }
    public var blockingCount: Int { items.filter(\.isBlocking).count }
    public var readyCount: Int { items.filter(\.isReadyToMerge).count }
}


public struct MergeRequestConfig: Equatable {
    public static let pollIntervalRange = 30...3600
    public static let defaultPollIntervalSeconds = 90
    public static let timeoutRange = 5...120
    public static let defaultTimeoutSeconds = 45

    public enum LoadResult: Equatable {
        case disabled
        case configured(MergeRequestConfig)
        case invalid(String)
    }

    public let machine: String?
    public let command: [String]
    public let pollIntervalSeconds: Int
    public let timeoutSeconds: Int
    public let gitlabURL: String?
    public let hcBinPath: String?

    public init(machine: String?, command: [String],
                pollIntervalSeconds: Int = MergeRequestConfig.defaultPollIntervalSeconds,
                timeoutSeconds: Int = MergeRequestConfig.defaultTimeoutSeconds,
                gitlabURL: String? = nil,
                hcBinPath: String? = nil) {
        self.machine = machine
        self.command = command
        self.pollIntervalSeconds = min(max(pollIntervalSeconds, Self.pollIntervalRange.lowerBound),
                                       Self.pollIntervalRange.upperBound)
        self.timeoutSeconds = min(max(timeoutSeconds, Self.timeoutRange.lowerBound),
                                  Self.timeoutRange.upperBound)
        self.gitlabURL = gitlabURL
        self.hcBinPath = hcBinPath
    }

    private struct RawConfig: Decodable {
        let enabled: Bool?
        let machine: String?
        let scriptPath: String?
        let gitlabUrl: String?
        let command: [String]?
        let pollIntervalSeconds: Int?
        let timeoutSeconds: Int?
        let hcBinPath: String?
    }

    public static func configFileURL(stateDirectory: URL,
                                     environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment["HERDR_OVERLAY_MR_CONFIG_PATH"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return stateDirectory.appendingPathComponent("gitlab-mr.json")
    }

    public static func load(stateDirectory: URL,
                            environment: [String: String] = ProcessInfo.processInfo.environment) -> LoadResult {
        let url = configFileURL(stateDirectory: stateDirectory, environment: environment)
        guard FileManager.default.fileExists(atPath: url.path) else { return .disabled }
        guard let data = try? Data(contentsOf: url) else {
            return .invalid("Could not read \(url.lastPathComponent)")
        }
        return parse(data)
    }

    public static func parse(_ data: Data) -> LoadResult {
        guard let raw = try? JSONDecoder().decode(RawConfig.self, from: data) else {
            return .invalid("Malformed gitlab-mr.json")
        }
        if raw.enabled == false { return .disabled }

        let machine = raw.machine?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedMachine: String?
        if let machine, !machine.isEmpty {
            guard Text.isIdentifier(machine), !machine.contains("/"), !machine.hasPrefix("-") else {
                return .invalid("Invalid Herdr machine name")
            }
            resolvedMachine = machine
        } else {
            resolvedMachine = nil
        }

        let resolvedCommand: [String]
        if let explicit = raw.command, !explicit.isEmpty {
            guard explicit.allSatisfy({ !$0.isEmpty }) else {
                return .invalid("Command contains an empty argument")
            }
            resolvedCommand = explicit
        } else if let script = raw.scriptPath?.trimmingCharacters(in: .whitespacesAndNewlines), !script.isEmpty {
            let url = raw.gitlabUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
            let urlArg = (url?.isEmpty == false) ? url : nil
            let lower = script.lowercased()
            if lower.hasSuffix(".ps1") {
                var args = ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script]
                if let urlArg { args += ["-GitLabUrl", urlArg] }
                resolvedCommand = args
            } else if lower.hasSuffix(".mjs") || lower.hasSuffix(".js") {
                var args = ["node", script]
                if let urlArg { args += ["--url", urlArg] }
                resolvedCommand = args
            } else if lower.hasSuffix(".py") {
                var args = ["python", script]
                if let urlArg { args += ["--url", urlArg] }
                resolvedCommand = args
            } else {
                var args = [script]
                if let urlArg { args += ["--url", urlArg] }
                resolvedCommand = args
            }
        } else {
            return .invalid("Set scriptPath or command in gitlab-mr.json")
        }

        let hcPath = raw.hcBinPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        return .configured(MergeRequestConfig(
            machine: resolvedMachine,
            command: resolvedCommand,
            pollIntervalSeconds: raw.pollIntervalSeconds ?? Self.defaultPollIntervalSeconds,
            timeoutSeconds: raw.timeoutSeconds ?? Self.defaultTimeoutSeconds,
            gitlabURL: raw.gitlabUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
            hcBinPath: (hcPath?.isEmpty == false) ? hcPath : nil
        ))
    }

    /// Builds the exact `posix_spawn`-ready argv (absolute binary path) for `ProcessRunner`.
    public func resolvedArguments(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        if let machine {
            let hc = Self.resolveHCPath(override: hcBinPath, environment: environment)
            return hc + ["exec", "--on", machine, "--timeout", String(timeoutSeconds), "--"] + command
        }
        guard let first = command.first else { return [] }
        if first.hasPrefix("/") { return command }
        return ["/usr/bin/env"] + command
    }

    /// Validate again at use time: merged rows can also come from the persisted state.
    public func validatedURL(for item: MergeRequestAttention) -> String? {
        guard let gitlabURL, let url = item.webURL, item.iid > 0,
              let base = URLComponents(string: gitlabURL), base.scheme == "https",
              let host = base.host, !host.isEmpty, base.user == nil, base.password == nil,
              base.query == nil, base.fragment == nil else { return nil }
        let prefix = gitlabURL.hasSuffix("/") ? gitlabURL : gitlabURL + "/"
        guard url.hasPrefix(prefix), url.utf8.count <= 2048,
              url.range(of: #"^https://[a-zA-Z0-9.-]+(:[0-9]+)?/[a-zA-Z0-9_./-]+\z"#, options: .regularExpression) != nil
        else { return nil }
        let path = url.dropFirst(prefix.count).components(separatedBy: "/")
        guard path.count >= 5, path.suffix(3) == ["-", "merge_requests", String(item.iid)],
              path.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        return url
    }
    /// Child environment for `hc exec`, pinning `HC_SOCKET` to the observed overlay socket override when set.
    public func resolvedEnvironment(base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = base
        if machine != nil,
           let socketOverride = base["HERDR_OVERLAY_SOCKET_PATH"], !socketOverride.isEmpty {
            env["HC_SOCKET"] = socketOverride
        }
        return env
    }

    private static func resolveHCPath(override: String?, environment: [String: String]) -> [String] {
        if let override, !override.isEmpty {
            return override.hasPrefix("/") ? [override] : ["/usr/bin/env", override]
        }
        if let envBin = environment["HERDR_HC_BIN_PATH"], !envBin.isEmpty {
            return envBin.hasPrefix("/") ? [envBin] : ["/usr/bin/env", envBin]
        }
        let home = environment["HOME"] ?? NSHomeDirectory()
        let candidates = (environment["PATH"] ?? "").split(separator: ":").map { String($0) + "/hc" }
            + [URL(fileURLWithPath: home).appendingPathComponent(".local/bin/hc").path]
        if let executable = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return [executable]
        }
        return ["/usr/bin/env", "hc"]
    }
}

public enum MergeRequestParseError: Error, Equatable {
    case oversized, malformed, unsupportedVersion
}

public enum MergeRequestParser {
    public static let maxBytes = 256 * 1024
    public static let maxItems = 200

    public static func parse(_ data: Data) throws -> [MergeRequestAttention] {
        guard data.count <= maxBytes else { throw MergeRequestParseError.oversized }
        guard String(data: data, encoding: .utf8) != nil,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MergeRequestParseError.malformed
        }
        if let rawVersion = root["version"] {
            guard let version = exactInt(rawVersion) else { throw MergeRequestParseError.malformed }
            guard version == 1 else { throw MergeRequestParseError.unsupportedVersion }
        }
        guard let list = root["merge_requests"] as? [[String: Any]] else {
            throw MergeRequestParseError.malformed
        }
        guard list.count <= maxItems else { throw MergeRequestParseError.oversized }

        var seen = Set<String>()
        var parsed: [MergeRequestAttention] = []
        for entry in list {
            guard let iid = exactInt(entry["iid"]), iid > 0,
                  let rawRepo = entry["repo"] as? String,
                  let rawReasons = entry["reasons"] as? [String] else {
                throw MergeRequestParseError.malformed
            }
            let repo = Text.label(rawRepo)
            guard !repo.isEmpty else { throw MergeRequestParseError.malformed }

            var reasons: [MergeRequestReason] = []
            for raw in rawReasons {
                if let reason = MergeRequestReason(rawValue: raw), !reasons.contains(reason) {
                    reasons.append(reason)
                }
            }
            guard !reasons.isEmpty else { continue }
            reasons.sort { $0.sortRank < $1.sortRank }

            let id: String
            if let rawProjectID = entry["project_id"], !(rawProjectID is NSNull) {
                guard let projectID = exactInt(rawProjectID), projectID > 0 else {
                    throw MergeRequestParseError.malformed
                }
                id = "\(projectID)!\(iid)"
            } else if let explicitID = entry["id"] as? String, !Text.label(explicitID).isEmpty {
                id = Text.label(explicitID)
            } else {
                id = "\(repo)!\(iid)"
            }
            guard seen.insert(id).inserted else { continue }

            let detail = (entry["detail"] as? String).map(Text.label).flatMap { $0.isEmpty ? nil : $0 }
            let updatedAt = (entry["updated_at"] as? String).map(Text.label) ?? ""

            let commentTokens: [String]
            if let rawCommentTokens = entry["comment_tokens"], !(rawCommentTokens is NSNull) {
                guard let list = rawCommentTokens as? [String] else {
                    throw MergeRequestParseError.malformed
                }
                var unique = Set<String>()
                var sanitized: [String] = []
                for raw in list {
                    let clean = Text.label(raw)
                    if !clean.isEmpty, unique.insert(clean).inserted {
                        sanitized.append(clean)
                    }
                }
                sanitized.sort()
                commentTokens = sanitized
            } else {
                commentTokens = []
            }

            let commentAuthors: [String: String]?
            if let rawCommentAuthors = entry["comment_authors"], !(rawCommentAuthors is NSNull) {
                guard let dict = rawCommentAuthors as? [String: String] else {
                    throw MergeRequestParseError.malformed
                }
                let allowedTokens = Set(commentTokens)
                var sanitized: [String: String] = [:]
                for (rawKey, rawAuthor) in dict {
                    let cleanKey = Text.label(rawKey)
                    let cleanAuthor = Text.label(rawAuthor)
                    if !cleanKey.isEmpty, !cleanAuthor.isEmpty, allowedTokens.contains(cleanKey) {
                        sanitized[cleanKey] = cleanAuthor
                    }
                }
                commentAuthors = sanitized.isEmpty ? nil : sanitized
            } else {
                commentAuthors = nil
            }

            let pipelineToken: String?
            if let rawPipelineToken = entry["pipeline_token"], !(rawPipelineToken is NSNull) {
                guard let str = rawPipelineToken as? String else {
                    throw MergeRequestParseError.malformed
                }
                let clean = Text.label(str)
                pipelineToken = clean.isEmpty ? nil : clean
            } else {
                pipelineToken = nil
            }

            parsed.append(MergeRequestAttention(
                id: id,
                iid: iid,
                repo: repo,
                reasons: reasons,
                detail: detail,
                updatedAt: updatedAt,
                commentTokens: commentTokens,
                commentAuthors: commentAuthors,
                pipelineToken: pipelineToken,
                webURL: entry["web_url"] as? String
            ))
        }
        return sort(parsed)
    }

    public static func sort(_ items: [MergeRequestAttention]) -> [MergeRequestAttention] {
        items.sorted { lhs, rhs in
            if lhs.isBlocking != rhs.isBlocking { return lhs.isBlocking && !rhs.isBlocking }
            if lhs.primaryReason.sortRank != rhs.primaryReason.sortRank {
                return lhs.primaryReason.sortRank < rhs.primaryReason.sortRank
            }
            if lhs.repo != rhs.repo { return lhs.repo.localizedCaseInsensitiveCompare(rhs.repo) == .orderedAscending }
            return lhs.iid < rhs.iid
        }
    }

    private static func exactInt(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              !CFNumberIsFloatType(number) else { return nil }
        let kind = String(cString: number.objCType)
        guard ["q", "Q", "i", "I", "l", "L", "s", "S"].contains(kind) else { return nil }
        return Int(number.int64Value)
    }
}

/// Tracks MR attention items and signal-level dismissals.
public struct MergeRequestTracker {
    public struct PersistedState: Codable, Equatable {
        public var dismissed: [String: [String]]
        var pendingMerges: [MergeRequestAttention]?

        public init(dismissed: [String: [String]] = [:]) {
            self.dismissed = dismissed
        }
    }

    public private(set) var allItems: [MergeRequestAttention] = []
    public private(set) var dismissed: [String: Set<String>]

    public init(persisted: PersistedState = PersistedState()) {
        self.dismissed = persisted.dismissed.mapValues { Set($0) }
        self.allItems = persisted.pendingMerges ?? []
    }

    public var persistedState: PersistedState {
        var state = PersistedState(dismissed: dismissed.mapValues { $0.sorted() })
        state.pendingMerges = visibleItems.filter(\.isMerged)
        return state
    }

    public var visibleItems: [MergeRequestAttention] {
        let filtered = allItems.compactMap { item -> MergeRequestAttention? in
            guard let dismissedSignals = dismissed[item.id], !dismissedSignals.isEmpty else {
                return item
            }
            return item.filtering(excluding: dismissedSignals)
        }
        return MergeRequestParser.sort(filtered)
    }

    public var dismissedCount: Int {
        allItems.count - visibleItems.count
    }

    /// Prune resolved signals so they can restore the row if they return, while retaining
    /// still-active dismissed signals even when new signals appear on the same MR.
    public mutating func apply(_ items: [MergeRequestAttention]) {
        // The checker reports transitions, not a history of merged MRs.
        let incoming = Set(items.map(\.id))
        let pending = visibleItems.filter { $0.isMerged && !incoming.contains($0.id) }
        let sorted = MergeRequestParser.sort(items + pending)
        allItems = sorted
        let activeByID = Dictionary(uniqueKeysWithValues: sorted.map { ($0.id, $0.attentionSignals) })

        var nextDismissed: [String: Set<String>] = [:]
        for (id, dismissedSignals) in dismissed {
            guard let currentSignals = activeByID[id], !currentSignals.isEmpty else { continue }
            let retained = dismissedSignals.intersection(currentSignals)
            if !retained.isEmpty {
                nextDismissed[id] = retained
            }
        }
        dismissed = nextDismissed
    }

    /// Dismisses an MR until a genuinely new signal appears on a future poll.
    /// When `fingerprint` is provided, rejects stale dismissals if the MR already advanced to a newer revision.
    @discardableResult
    public mutating func dismiss(id: String, fingerprint: String? = nil) -> Bool {
        guard let rawItem = allItems.first(where: { $0.id == id }) else { return false }
        let dismissedSignals = dismissed[id] ?? []
        guard let visibleItem = rawItem.filtering(excluding: dismissedSignals) else { return false }
        if let fingerprint,
           visibleItem.fingerprint != fingerprint && rawItem.fingerprint != fingerprint {
            return false
        }
        dismissed[id] = rawItem.attentionSignals
        return true
    }

    @discardableResult
    public mutating func clearDismissed() -> Bool {
        guard !dismissed.isEmpty else { return false }
        dismissed.removeAll()
        return true
    }

    public static func loadPersisted(from url: URL) -> PersistedState {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else {
            return PersistedState()
        }
        return state
    }

    public static func savePersisted(_ state: PersistedState, to url: URL) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
