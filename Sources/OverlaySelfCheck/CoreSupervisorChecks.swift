import Darwin
import Foundation
import OverlayCore

func checkCoreSupervisor() {
    let lock = NSLock()
    var core: pid_t? = 1001
    var children: [(pid: pid_t, process: Process)] = []
    let supervisor = CoreSupervisor(pollInterval: 0.02)
    let finished = DispatchSemaphore(value: 0)
    let quit = DispatchSemaphore(value: 0)
    let polledAfterQuit = DispatchSemaphore(value: 0)
    var observePolls = false
    DispatchQueue.global().async {
        supervisor.run(corePID: {
            lock.lock(); defer { lock.unlock() }
            if observePolls { polledAfterQuit.signal() }
            return core
        }, launch: { pid in
            let process = Process()
            lock.lock(); defer { lock.unlock() }
            if children.isEmpty {
                process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
                process.terminationHandler = { _ in quit.signal() }
            } else {
                process.executableURL = URL(fileURLWithPath: "/bin/sleep")
                process.arguments = ["30"]
            }
            children.append((pid, process))
            return process
        })
        finished.signal()
    }
    func waitForChildren(_ count: Int) -> Bool {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            lock.lock(); let reached = children.count >= count; lock.unlock()
            if reached { return true }; usleep(10_000)
        }
        return false
    }
    guard waitForChildren(1) else { check(false, "supervisor launches once for an observed core"); supervisor.stop(); _ = finished.wait(timeout: .now() + 2); return }
    check(true, "supervisor launches once for an observed core")
    check(quit.wait(timeout: .now() + 2) == .success, "fake helper exited cleanly")
    lock.lock(); observePolls = true; lock.unlock()
    // A second poll means the supervisor finished handling the earlier poll for the old PID.
    let firstPoll = polledAfterQuit.wait(timeout: .now() + 2)
    let secondPoll = polledAfterQuit.wait(timeout: .now() + 2)
    check(firstPoll == .success && secondPoll == .success, "supervisor observed the same core after clean exit")
    lock.lock(); let once = children.map(\.pid) == [1001]; core = 1002; lock.unlock()
    check(once, "manual child quit does not restart for the same core PID")
    check(waitForChildren(2), "new core PID allows one new helper")
    lock.lock(); let launchedPIDs = children.map(\.pid); lock.unlock()
    check(launchedPIDs == [1001, 1002], "clean exit only allows launch for the new core PID")
    supervisor.stop()
    check(finished.wait(timeout: .now() + 2) == .success, "supervisor stop waits for its owned child cleanup")
    lock.lock(); let stopped = children.allSatisfy { !$0.process.isRunning }; lock.unlock()
    check(stopped, "supervisor termination leaves no helper child")

    let ready = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-child-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: ready) }
    let retrying = CoreSupervisor(pollInterval: 0.02)
    let retried = DispatchSemaphore(value: 0)
    var attempts = 0
    var stubborn: Process?
    DispatchQueue.global().async {
        retrying.run(corePID: { 1003 }, launch: { _ in
            attempts += 1
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            switch attempts {
            case 1: process.arguments = ["-c", "exit 2"]
            case 2: process.arguments = ["-c", "exit 1"]
            case 3: process.arguments = ["-c", "kill -KILL $$"]
            default:
                process.arguments = ["-c", "trap '' TERM; echo ready > \"$1\"; while :; do sleep 0.1; done", "fake-helper", ready.path]
                stubborn = process
            }
            return process
        })
        retried.signal()
    }
    let readinessDeadline = Date().addingTimeInterval(3)
    while !FileManager.default.fileExists(atPath: ready.path) && Date() < readinessDeadline { usleep(10_000) }
    check(FileManager.default.fileExists(atPath: ready.path), "startup failure, nonzero exit, and signal death all retry for the same core PID")
    let stoppingAt = Date()
    retrying.stop()
    let reaped = retried.wait(timeout: .now() + 2) == .success
    if !reaped, let process = stubborn, process.isRunning { kill(process.processIdentifier, SIGKILL) }
    check(reaped && Date().timeIntervalSince(stoppingAt) < 2, "supervisor escalates an unresponsive helper within its stop deadline")
    check(reaped && stubborn?.isRunning == false && stubborn?.terminationStatus == SIGKILL,
          "supervisor reaps only its owned TERM-ignoring helper")
}
