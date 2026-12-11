import Foundation

public enum MergeRequestReason: String, Codable, Equatable, Hashable, CaseIterable {
    case comment
    case pipelineFailed = "pipeline_failed"
    case conflict
    case changesRequested = "changes_requested"
    case readyToMerge = "ready_to_merge"

    public var isBlocking: Bool { self != .readyToMerge }

    public var sortRank: Int {
        switch self {
        case .changesRequested: return 0
        case .comment: return 1
        case .pipelineFailed: return 2
        case .conflict: return 3
        case .readyToMerge: return 4
        }
    }

    public var shortLabel: String {
        switch self {
        case .comment: return "comment"
        case .pipelineFailed: return "pipeline failed"
        case .conflict: return "conflict"
        case .changesRequested: return "changes requested"
        case .readyToMerge: return "ready to merge"
        }
    }
}

public struct MergeRequestAttention: Equatable, Hashable {
    public let id: String
    public let iid: Int
    public let repo: String
    public let reasons: [MergeRequestReason]
    public let detail: String?
    public let updatedAt: String

    public init(id: String, iid: Int, repo: String, reasons: [MergeRequestReason],
                detail: String? = nil, updatedAt: String) {
        self.id = id
        self.iid = iid
        self.repo = repo
        self.reasons = reasons
        self.detail = detail
        self.updatedAt = updatedAt
    }

    public var isBlocking: Bool { reasons.contains(where: \.isBlocking) }
    public var isReadyToMerge: Bool { !isBlocking && reasons.contains(.readyToMerge) }

    public var primaryReason: MergeRequestReason {
        reasons.min(by: { $0.sortRank < $1.sortRank }) ?? .comment
    }

    /// Stable fingerprint of the current attention state; changes when the MR updates or gains a new reason.
    public var fingerprint: String {
        let reasonList = reasons.map(\.rawValue).joined(separator: ",")
        return "\(updatedAt)|\(reasonList)|\(detail ?? "")"
    }

    /// Compact single-line summary shown in the expanded overlay row and notification body.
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

public struct MergeRequestNotification: Equatable {
    public let title: String
    public let subtitle: String
    public let body: String

    public init(title: String, subtitle: String, body: String) {
        self.title = title
        self.subtitle = subtitle
        self.body = body
    }

    public static func make(for items: [MergeRequestAttention]) -> [MergeRequestNotification] {
        guard !items.isEmpty else { return [] }
        if items.count <= 3 {
            return items.map { item in
                let title = item.isReadyToMerge
                    ? "Merge Request !\(item.iid) ready to merge"
                    : "Merge Request !\(item.iid) needs attention"
                return MergeRequestNotification(
                    title: Text.label(title),
                    subtitle: Text.label(item.repo),
                    body: Text.label(item.actionText)
                )
            }
        }
        let numbers = items.prefix(4).map { "!\($0.iid)" }.joined(separator: ", ")
            + (items.count > 4 ? "…" : "")
        let summary = items.prefix(3).map { "!\($0.iid) \($0.repo): \($0.primaryReason.shortLabel)" }
            .joined(separator: " · ")
        return [MergeRequestNotification(
            title: Text.label("\(items.count) Merge Requests need attention"),
            subtitle: Text.label(numbers),
            body: Text.label(summary)
        )]
    }

    /// Builds an injection-safe `/usr/bin/osascript` invocation passing all strings via argv.
    public func osascriptArguments() -> [String] {
        [
            "/usr/bin/osascript",
            "-e",
            "on run argv\ndisplay notification (item 1 of argv) with title (item 2 of argv) subtitle (item 3 of argv)\nend run",
            "--",
            body,
            title,
            subtitle,
        ]
    }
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
    public let notificationsEnabled: Bool
    public let notifyOnReady: Bool
    public let hcBinPath: String?

    public init(machine: String?, command: [String],
                pollIntervalSeconds: Int = MergeRequestConfig.defaultPollIntervalSeconds,
                timeoutSeconds: Int = MergeRequestConfig.defaultTimeoutSeconds,
                notificationsEnabled: Bool = true,
                notifyOnReady: Bool = true,
                hcBinPath: String? = nil) {
        self.machine = machine
        self.command = command
        self.pollIntervalSeconds = min(max(pollIntervalSeconds, Self.pollIntervalRange.lowerBound),
                                       Self.pollIntervalRange.upperBound)
        self.timeoutSeconds = min(max(timeoutSeconds, Self.timeoutRange.lowerBound),
                                  Self.timeoutRange.upperBound)
        self.notificationsEnabled = notificationsEnabled
        self.notifyOnReady = notifyOnReady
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
        let notificationsEnabled: Bool?
        let notifyOnReady: Bool?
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
            notificationsEnabled: raw.notificationsEnabled ?? true,
            notifyOnReady: raw.notifyOnReady ?? true,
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
            parsed.append(MergeRequestAttention(
                id: id,
                iid: iid,
                repo: repo,
                reasons: reasons,
                detail: detail,
                updatedAt: updatedAt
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

/// Tracks MR attention items, per-fingerprint dismissals, and notification deduplication.
public struct MergeRequestTracker {
    public struct PersistedState: Codable, Equatable {
        public var dismissed: [String: String]
        public var notified: [String: String]

        public init(dismissed: [String: String] = [:], notified: [String: String] = [:]) {
            self.dismissed = dismissed
            self.notified = notified
        }
    }

    public private(set) var allItems: [MergeRequestAttention] = []
    public private(set) var dismissed: [String: String]
    public private(set) var notified: [String: String]
    private let notifyOnReady: Bool

    public init(persisted: PersistedState = PersistedState(), notifyOnReady: Bool = true) {
        self.dismissed = persisted.dismissed
        self.notified = persisted.notified
        self.notifyOnReady = notifyOnReady
    }

    public var persistedState: PersistedState {
        PersistedState(dismissed: dismissed, notified: notified)
    }

    public var visibleItems: [MergeRequestAttention] {
        allItems.filter { dismissed[$0.id] != $0.fingerprint }
    }

    public var dismissedCount: Int {
        allItems.count - visibleItems.count
    }

    /// Applies a fresh poll result and returns newly-notifiable items (never repeats an unchanged fingerprint).
    @discardableResult
    public mutating func apply(_ items: [MergeRequestAttention]) -> [MergeRequestAttention] {
        let sorted = MergeRequestParser.sort(items)
        allItems = sorted
        let activeIDs = Set(sorted.map(\.id))

        // Prune merged/closed/resolved MRs and auto-restore dismissed MRs whose state changed.
        dismissed = dismissed.filter { id, fp in
            guard activeIDs.contains(id),
                  let current = sorted.first(where: { $0.id == id }) else { return false }
            return current.fingerprint == fp
        }
        notified = notified.filter { activeIDs.contains($0.key) }

        var toNotify: [MergeRequestAttention] = []
        for item in sorted {
            if dismissed[item.id] == item.fingerprint { continue }
            if notified[item.id] == item.fingerprint { continue }
            notified[item.id] = item.fingerprint
            if item.isBlocking || notifyOnReady {
                toNotify.append(item)
            }
        }
        return toNotify
    }

    /// Dismisses an MR until its fingerprint changes on a future poll.
    /// When `fingerprint` is provided, rejects stale dismissals if the MR already advanced to a newer revision.
    @discardableResult
    public mutating func dismiss(id: String, fingerprint: String? = nil) -> Bool {
        guard let item = allItems.first(where: { $0.id == id }) else { return false }
        if let fingerprint, item.fingerprint != fingerprint { return false }
        dismissed[id] = item.fingerprint
        return true
    }

    /// Restores all dismissed MRs without re-triggering notifications for unchanged items.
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
