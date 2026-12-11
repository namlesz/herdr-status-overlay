import Foundation

/// Periodically polls Merge Request attention status via `hc exec --on <machine>` (or a local command)
/// when the configured remote Herdr machine is connected.
public final class MergeRequestPoller {
    public typealias CommandRunner = ([String]) -> RunOutcome

    private let config: MergeRequestConfig
    private let environment: [String: String]
    private let stateFile: URL?
    private let clock: () -> UInt64
    private let runner: ProcessRunner
    private let runCommand: CommandRunner
    private let queue = DispatchQueue(label: "overlay.mr-poller")
    private let deliveryQueue = DispatchQueue(label: "overlay.mr-delivery")
    private let runGroup = DispatchGroup()
    private let condition = NSCondition()

    private var started = false
    private var stopped = false
    private var refreshRequested = false
    private var connectedMachines: Set<String> = []
    private var tracker: MergeRequestTracker
    private var currentSnapshot: MergeRequestSnapshot
    private var lastPublished: MergeRequestSnapshot?

    /// Invoked when the visible MR snapshot changes.
    public var onChange: ((MergeRequestSnapshot) -> Void)?
    /// Invoked when one or more MRs enter a new attention state.
    public var onNotify: (([MergeRequestNotification]) -> Void)?

    public init(config: MergeRequestConfig,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                stateFile: URL? = nil,
                clock: @escaping () -> UInt64 = MonotonicClock.now,
                runCommand: CommandRunner? = nil) {
        self.config = config
        self.environment = environment
        self.stateFile = stateFile
        self.clock = clock
        var limits = RunLimits()
        // Leave local margin above `hc exec --timeout` so hc can return its remote timeout cleanly.
        limits.timeout = Double(config.timeoutSeconds) + (config.machine == nil ? 0 : 5)
        limits.maxStdout = MergeRequestParser.maxBytes
        let processRunner = ProcessRunner(limits: limits)
        let childEnv = config.resolvedEnvironment(base: environment)
        self.runner = processRunner
        self.runCommand = runCommand ?? { processRunner.run($0, environment: childEnv) }

        let persisted = stateFile.map { MergeRequestTracker.loadPersisted(from: $0) } ?? .init()
        self.tracker = MergeRequestTracker(persisted: persisted, notifyOnReady: config.notifyOnReady)
        let initialState: MergeRequestSnapshot.State = config.machine.map { .waitingForMachine($0) } ?? .checking
        self.currentSnapshot = MergeRequestSnapshot(state: initialState)
    }

    public func snapshot() -> MergeRequestSnapshot {
        condition.lock()
        defer { condition.unlock() }
        return currentSnapshot
    }

    public func start() {
        condition.lock()
        guard !started, !stopped else { condition.unlock(); return }
        started = true
        enqueuePublishLocked(currentSnapshot)
        condition.unlock()
        runGroup.enter()
        queue.async { [weak self] in
            guard let self else { return }
            defer { self.runGroup.leave() }
            self.loop()
        }
    }

    public func stop() {
        condition.lock()
        stopped = true
        condition.broadcast()
        condition.unlock()
        runner.cancel()
    }

    @discardableResult
    public func drain(timeout: Double) -> Bool {
        runGroup.wait(timeout: .now() + timeout) == .success
    }

    public func refreshNow() {
        condition.lock()
        refreshRequested = true
        condition.broadcast()
        condition.unlock()
    }

    public func wake() {
        refreshNow()
    }

    public func updateMachineAvailability(_ availability: MachineAvailability?) {
        let nextConnected = availability?.connected ?? []
        condition.lock()
        let wasReady = isTargetReadyLocked()
        connectedMachines = nextConnected
        let isReady = isTargetReadyLocked()
        if let machine = config.machine, !isReady {
            let next = MergeRequestSnapshot(state: .waitingForMachine(machine), items: [],
                                            dismissedCount: 0, lastCheckedAt: currentSnapshot.lastCheckedAt)
            currentSnapshot = next
            enqueuePublishLocked(next)
        } else if !wasReady && isReady {
            refreshRequested = true
        }
        condition.broadcast()
        condition.unlock()
    }

    public func dismiss(id: String, fingerprint: String? = nil) {
        condition.lock()
        if isTargetReadyLocked(), tracker.dismiss(id: id, fingerprint: fingerprint) {
            persistLocked()
            let next = MergeRequestSnapshot(
                state: currentSnapshot.state,
                items: tracker.visibleItems,
                dismissedCount: tracker.dismissedCount,
                lastCheckedAt: currentSnapshot.lastCheckedAt
            )
            currentSnapshot = next
            enqueuePublishLocked(next)
        }
        condition.unlock()
    }

    public func clearDismissed() {
        condition.lock()
        if isTargetReadyLocked(), tracker.clearDismissed() {
            persistLocked()
            let next = MergeRequestSnapshot(
                state: currentSnapshot.state,
                items: tracker.visibleItems,
                dismissedCount: tracker.dismissedCount,
                lastCheckedAt: currentSnapshot.lastCheckedAt
            )
            currentSnapshot = next
            enqueuePublishLocked(next)
        }
        condition.unlock()
    }

    private func isTargetReadyLocked() -> Bool {
        guard let machine = config.machine else { return true }
        return connectedMachines.contains(machine)
    }

    private func persistLocked() {
        guard let stateFile else { return }
        MergeRequestTracker.savePersisted(tracker.persistedState, to: stateFile)
    }

    private func loop() {
        while true {
            condition.lock()
            while !stopped && !isTargetReadyLocked() {
                condition.wait()
            }
            if stopped {
                condition.unlock()
                return
            }
            refreshRequested = false
            let arguments = config.resolvedArguments(environment: environment)
            condition.unlock()

            pollOnce(arguments: arguments)

            condition.lock()
            if stopped {
                condition.unlock()
                return
            }
            if !refreshRequested {
                let deadline = Date(timeIntervalSinceNow: Double(config.pollIntervalSeconds))
                while !stopped && !refreshRequested && isTargetReadyLocked() {
                    if !condition.wait(until: deadline) { break }
                }
            }
            condition.unlock()
        }
    }

    private func pollOnce(arguments: [String]) {
        guard !arguments.isEmpty else {
            updateError("No MR check command configured")
            return
        }
        let outcome = runCommand(arguments)
        let now = clock()

        condition.lock()
        if stopped {
            condition.unlock()
            return
        }
        if !isTargetReadyLocked(), let machine = config.machine {
            let waiting = MergeRequestSnapshot(state: .waitingForMachine(machine), items: [],
                                               dismissedCount: 0, lastCheckedAt: currentSnapshot.lastCheckedAt)
            currentSnapshot = waiting
            enqueuePublishLocked(waiting)
            condition.unlock()
            return
        }

        switch outcome {
        case .exited(0, let stdout, _):
            do {
                let items = try MergeRequestParser.parse(stdout)
                let newAlerts = tracker.apply(items)
                persistLocked()
                let next = MergeRequestSnapshot(
                    state: .ok,
                    items: tracker.visibleItems,
                    dismissedCount: tracker.dismissedCount,
                    lastCheckedAt: now
                )
                currentSnapshot = next
                enqueuePublishLocked(next)
                let notify = config.notificationsEnabled ? MergeRequestNotification.make(for: newAlerts) : []
                if !notify.isEmpty, let notifyHandler = onNotify {
                    deliveryQueue.async { notifyHandler(notify) }
                }
                condition.unlock()
            } catch MergeRequestParseError.oversized {
                let next = errorSnapshot("MR response exceeded size limit")
                enqueuePublishLocked(next)
                condition.unlock()
            } catch MergeRequestParseError.unsupportedVersion {
                let next = errorSnapshot("Unsupported MR script output version")
                enqueuePublishLocked(next)
                condition.unlock()
            } catch {
                let next = errorSnapshot("Malformed MR check output")
                enqueuePublishLocked(next)
                condition.unlock()
            }
        case .exited(let code, _, _):
            let next = errorSnapshot("MR check exited with status \(code)")
            enqueuePublishLocked(next)
            condition.unlock()
        case .signaled(let sig):
            let next = errorSnapshot("MR check terminated by signal \(sig)")
            enqueuePublishLocked(next)
            condition.unlock()
        case .timedOut:
            let next = errorSnapshot("MR check timed out")
            enqueuePublishLocked(next)
            condition.unlock()
        case .oversized:
            let next = errorSnapshot("MR check output too large")
            enqueuePublishLocked(next)
            condition.unlock()
        case .spawnFailed(let err):
            let next = errorSnapshot("Could not launch MR check (errno \(err))")
            enqueuePublishLocked(next)
            condition.unlock()
        case .cancelled:
            condition.unlock()
        }
    }

    private func errorSnapshot(_ message: String) -> MergeRequestSnapshot {
        let next = MergeRequestSnapshot(
            state: .error(message),
            items: tracker.visibleItems,
            dismissedCount: tracker.dismissedCount,
            lastCheckedAt: currentSnapshot.lastCheckedAt
        )
        currentSnapshot = next
        return next
    }

    private func updateError(_ message: String) {
        condition.lock()
        let next = errorSnapshot(message)
        enqueuePublishLocked(next)
        condition.unlock()
    }

    /// Serializes publication in exact commit order while avoiding invoking handlers under `condition`.
    private func enqueuePublishLocked(_ snapshot: MergeRequestSnapshot) {
        guard snapshot != lastPublished else { return }
        lastPublished = snapshot
        guard let handler = onChange else { return }
        deliveryQueue.async { handler(snapshot) }
    }
}
