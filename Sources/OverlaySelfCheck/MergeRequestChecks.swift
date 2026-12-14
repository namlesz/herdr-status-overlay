import Foundation
import OverlayCore

func checkMergeRequestMonitor() {
    // 1. Config loading, clamping, and command resolution
    do {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mr-cfg-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        check(MergeRequestConfig.load(stateDirectory: dir, environment: [:]) == .disabled,
              "absent gitlab-mr.json keeps MR watcher disabled")

        let disabled = Data(#"{"enabled":false,"machine":"win","scriptPath":"C:/mr.ps1"}"#.utf8)
        check(MergeRequestConfig.parse(disabled) == .disabled,
              "enabled:false explicitly disables MR watcher")

        let badMachine = Data(#"{"machine":"win/sub","scriptPath":"C:/mr.ps1"}"#.utf8)
        if case .invalid = MergeRequestConfig.parse(badMachine) {
            check(true, "machine name with slash is rejected")
        } else {
            check(false, "machine name with slash is rejected")
        }

        let psConfigData = Data(#"""
        {
          "machine": "work-win",
          "scriptPath": "C:/Users/adam/herdr/gitlab-mr-check.ps1",
          "gitlabUrl": "https://gitlab.corp.local",
          "pollIntervalSeconds": 5,
          "timeoutSeconds": 999,
          "hcBinPath": "/opt/bin/hc"
        }
        """#.utf8)
        if case .configured(let cfg) = MergeRequestConfig.parse(psConfigData) {
            check(cfg.machine == "work-win", "machine parsed")
            check(cfg.pollIntervalSeconds == 30, "poll interval clamped to minimum 30s to avoid GitLab API spam")
            check(cfg.timeoutSeconds == 120, "timeout clamped to max 120s")
            check(cfg.resolvedArguments(environment: [:]) == [
                "/opt/bin/hc", "exec", "--on", "work-win", "--timeout", "120", "--",
                "powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                "C:/Users/adam/herdr/gitlab-mr-check.ps1", "-GitLabUrl", "https://gitlab.corp.local"
            ], "PowerShell scriptPath resolves to hc exec --on <machine> --timeout <N> invocation")
            let childEnv = cfg.resolvedEnvironment(base: ["HERDR_OVERLAY_SOCKET_PATH": "/tmp/custom-core.sock"])
            check(childEnv["HC_SOCKET"] == "/tmp/custom-core.sock",
                  "hc exec environment pins HC_SOCKET to HERDR_OVERLAY_SOCKET_PATH when set")
        } else {
            check(false, "valid PowerShell config parses cleanly")
        }

        let localNode = Data(#"{"scriptPath":"/tmp/gitlab-mr-check.mjs","gitlabUrl":"https://gl.example"}"#.utf8)
        if case .configured(let cfg) = MergeRequestConfig.parse(localNode) {
            check(cfg.machine == nil, "omitted machine allows local command execution")
            check(cfg.resolvedArguments(environment: [:]) == ["/usr/bin/env", "node", "/tmp/gitlab-mr-check.mjs", "--url", "https://gl.example"],
                  "non-absolute local command prefixes /usr/bin/env for posix_spawn")
        } else {
            check(false, "valid local Node config parses cleanly")
        }
    }

    // 2. JSON parsing, sanitization, and sorting
    do {
        let payload = Data(#"""
        {
          "version": 1,
          "merge_requests": [
            {
              "project_id": 10,
              "iid": 201,
              "repo": "web-app",
              "reasons": ["ready_to_merge"],
              "detail": null,
              "updated_at": "2026-12-11T10:00:00Z"
            },
            {
              "project_id": 12,
              "iid": 142,
              "repo": "payments\u0007-api",
              "reasons": ["pipeline_failed", "comment", "future_unknown"],
              "detail": "Jan\nKowalski",
              "updated_at": "2026-12-11T10:05:00Z",
              "comment_tokens": ["t:200:2026-12-11T10:05:00.000Z", "t:100:2026-12-11T10:00:00.000Z", "t:100:2026-12-11T10:00:00.000Z"],
              "pipeline_token": "500:2026-12-11T10:04:00.000Z"
            }
          ]
        }
        """#.utf8)
        let items = try! MergeRequestParser.parse(payload)
        check(items.count == 2, "parsed both attention MRs")
        check(items[0].iid == 142 && items[0].isBlocking, "blocking MR sorted ahead of ready-to-merge")
        check(items[0].repo == "payments -api", "repo name sanitized against control chars")
        check(items[0].reasons == [.comment, .pipelineFailed], "reasons sorted by priority and unknown reasons ignored")
        check(items[0].actionText == "comment (Jan Kowalski) · pipeline failed", "action text combines detail and reasons")
        check(items[0].commentTokens == ["t:100:2026-12-11T10:00:00.000Z", "t:200:2026-12-11T10:05:00.000Z"],
              "comment_tokens deduplicated and sorted")
        check(items[0].pipelineToken == "500:2026-12-11T10:04:00.000Z", "pipeline_token parsed cleanly")
        check(items[1].iid == 201 && items[1].isReadyToMerge && items[1].actionText == "ready to merge",
              "ready-to-merge MR parsed cleanly")

        do {
            _ = try MergeRequestParser.parse(Data(count: MergeRequestParser.maxBytes + 1))
            check(false, "oversized MR payload rejected")
        } catch let error as MergeRequestParseError {
            check(error == .oversized, "oversized MR payload rejected")
        } catch {
            check(false, "oversized MR payload rejected")
        }

        do {
            _ = try MergeRequestParser.parse(Data(#"{"version":2,"merge_requests":[]}"#.utf8))
            check(false, "unsupported version rejected")
        } catch let error as MergeRequestParseError {
            check(error == .unsupportedVersion, "unsupported version rejected")
        } catch {
            check(false, "unsupported version rejected")
        }

        for badJSON in [
            #"{"version":"2","merge_requests":[]}"#,
            #"{"version":1,"merge_requests":[{"iid":1.5,"repo":"r","reasons":["comment"]}]}"#,
            #"{"version":1,"merge_requests":[{"project_id":2.5,"iid":10,"repo":"r","reasons":["comment"]}]}"#,
            #"{"version":1,"merge_requests":[{"iid":10,"repo":"r","reasons":["comment"],"comment_tokens":"not-an-array"}]}"#,
            #"{"version":1,"merge_requests":[{"iid":10,"repo":"r","reasons":["pipeline_failed"],"pipeline_token":123}]}"#
        ] {
            do {
                _ = try MergeRequestParser.parse(Data(badJSON.utf8))
                check(false, "invalid version/fractional ID rejected: \(badJSON)")
            } catch let error as MergeRequestParseError {
                check(error == .malformed, "invalid version/fractional ID rejected as malformed")
            } catch {
                check(false, "invalid version/fractional ID rejected as malformed")
            }
        }
    }

    // 3. Tracker deduplication, dismissal, auto-restore on update, and persistence
    do {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mr-state-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stateFile = dir.appendingPathComponent("gitlab-mr-state.json")

        let mr1 = MergeRequestAttention(id: "12!142", iid: 142, repo: "payments-api",
                                        reasons: [.comment], detail: "Jan", updatedAt: "2026-12-11T10:00:00Z")
        let mr2 = MergeRequestAttention(id: "10!201", iid: 201, repo: "web-app",
                                        reasons: [.readyToMerge], detail: nil, updatedAt: "2026-12-11T10:01:00Z")
        var tracker = MergeRequestTracker()
        let firstAlerts = tracker.apply([mr1, mr2])
        check(firstAlerts.map(\.iid) == [142, 201], "initial appearance triggers notifications for blocking and ready MRs")
        check(tracker.apply([mr1, mr2]).isEmpty, "unchanged poll does not repeat notifications")

        check(tracker.dismiss(id: "12!142", fingerprint: "stale-fp") == false,
              "dismissing with a stale fingerprint does not hide a newer MR revision")
        check(tracker.dismiss(id: "12!142", fingerprint: mr1.fingerprint),
              "dismissing active MR with matching fingerprint succeeds")
        check(tracker.visibleItems.map(\.iid) == [201] && tracker.dismissedCount == 1,
              "dismissed MR hidden from visible list")
        check(tracker.apply([mr1, mr2]).isEmpty && tracker.visibleItems.map(\.iid) == [201],
              "unchanged poll keeps dismissed MR hidden")

        // Persist and reload across simulated restart
        MergeRequestTracker.savePersisted(tracker.persistedState, to: stateFile)
        var reloaded = MergeRequestTracker(persisted: MergeRequestTracker.loadPersisted(from: stateFile))
        check(reloaded.apply([mr1, mr2]).isEmpty && reloaded.visibleItems.map(\.iid) == [201],
              "reloaded tracker preserves dismissals and prevents duplicate notifications")

        // MR gets a new update -> auto-restored and notifies again!
        let mr1Updated = MergeRequestAttention(id: "12!142", iid: 142, repo: "payments-api",
                                               reasons: [.comment, .pipelineFailed], detail: "Anna",
                                               updatedAt: "2026-12-11T10:10:00Z")
        let nextAlerts = reloaded.apply([mr1Updated, mr2])
        check(nextAlerts.map(\.iid) == [142] && reloaded.visibleItems.map(\.iid) == [142, 201] && reloaded.dismissedCount == 0,
              "updated MR auto-restores from dismissal and fires a fresh notification")

        // Clear dismissed restores without re-notifying
        _ = reloaded.dismiss(id: "10!201")
        check(reloaded.clearDismissed() && reloaded.visibleItems.count == 2 && reloaded.apply([mr1Updated, mr2]).isEmpty,
              "clearing dismissed MRs restores visibility without re-firing old notifications")

        // Legacy string-based state file degrades gracefully instead of crashing
        let legacyStateFile = dir.appendingPathComponent("legacy-mr-state.json")
        try! Data(#"{"dismissed":{"12!142":"t1|comment|Jan"},"notified":{"12!142":"t1|comment|Jan"}}"#.utf8)
            .write(to: legacyStateFile)
        let loadedLegacy = MergeRequestTracker.loadPersisted(from: legacyStateFile)
        check(loadedLegacy == .init(), "legacy state file format falls back cleanly to empty state")
    }

    // 3b. Signal-level deduplication for multi-reason MRs, partial fixes, unrelated edits, and comment edits
    do {
        var tracker = MergeRequestTracker()
        let baseMR = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed, .conflict],
            detail: "Anna",
            updatedAt: "2026-12-11T10:00:00Z",
            commentTokens: ["t:100:2026-12-11T09:50:00.000Z", "t:200:2026-12-11T10:00:00.000Z"],
            pipelineToken: "900:2026-12-11T09:58:00.000Z"
        )
        let first = tracker.apply([baseMR])
        check(first.count == 1 && first[0].iid == 500, "multi-reason MR produces a single initial alert")
        check(tracker.dismiss(id: "12!500", fingerprint: baseMR.fingerprint), "dismisses multi-reason MR")

        // Unrelated MR metadata update (e.g. description/label edit bumps updated_at) must not re-alert or un-dismiss.
        let metadataOnlyUpdate = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed, .conflict],
            detail: "Anna",
            updatedAt: "2026-12-11T10:02:00Z",
            commentTokens: ["t:100:2026-12-11T09:50:00.000Z", "t:200:2026-12-11T10:00:00.000Z"],
            pipelineToken: "900:2026-12-11T09:58:00.000Z"
        )
        check(tracker.apply([metadataOnlyUpdate]).isEmpty && tracker.visibleItems.isEmpty && tracker.dismissedCount == 1,
              "unrelated MR updated_at change neither re-notifies nor restores dismissed MR")

        // Resolving one of two comment threads (closing newer Anna thread, leaving older Jan thread) stays quiet.
        let resolvedOneThread = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed, .conflict],
            detail: "Jan",
            updatedAt: "2026-12-11T10:04:00Z",
            commentTokens: ["t:100:2026-12-11T09:50:00.000Z"],
            pipelineToken: "900:2026-12-11T09:58:00.000Z"
        )
        check(tracker.apply([resolvedOneThread]).isEmpty && tracker.visibleItems.isEmpty && tracker.dismissedCount == 1,
              "resolving one of multiple comment threads neither re-notifies nor un-dismisses")

        // Fixing conflict while comment + pipeline failure remain stays quiet (subset of seen signals).
        let fixedConflict = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed],
            detail: "Jan",
            updatedAt: "2026-12-11T10:06:00Z",
            commentTokens: ["t:100:2026-12-11T09:50:00.000Z"],
            pipelineToken: "900:2026-12-11T09:58:00.000Z"
        )
        check(tracker.apply([fixedConflict]).isEmpty && tracker.visibleItems.isEmpty && tracker.dismissedCount == 1,
              "fixing one of multiple reasons neither re-notifies nor un-dismisses")

        // Editing an existing old comment (note 100 updated_at advances) MUST auto-restore and notify!
        let editedOldComment = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed],
            detail: "Jan",
            updatedAt: "2026-12-11T10:08:00Z",
            commentTokens: ["t:100:2026-12-11T10:08:00.000Z"],
            pipelineToken: "900:2026-12-11T09:58:00.000Z"
        )
        let editAlert = tracker.apply([editedOldComment])
        check(editAlert.map(\.iid) == [500] && tracker.visibleItems.map(\.iid) == [500] && tracker.dismissedCount == 0,
              "editing an existing active comment auto-restores and fires a fresh notification")

        // Dismiss again, then conflict returns after having been resolved -> MUST notify!
        check(tracker.dismiss(id: "12!500", fingerprint: editedOldComment.fingerprint), "dismisses after comment edit")
        let conflictReturned = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed, .conflict],
            detail: "Jan",
            updatedAt: "2026-12-11T10:10:00Z",
            commentTokens: ["t:100:2026-12-11T10:08:00.000Z"],
            pipelineToken: "900:2026-12-11T09:58:00.000Z"
        )
        let conflictAlert = tracker.apply([conflictReturned])
        check(conflictAlert.map(\.iid) == [500] && tracker.visibleItems.map(\.iid) == [500],
              "returning conflict after resolution auto-restores and notifies")

        // Dismiss again, then same pipeline job retried and failed (new pipeline_token timestamp) -> MUST notify!
        check(tracker.dismiss(id: "12!500", fingerprint: conflictReturned.fingerprint), "dismisses after returning conflict")
        let retriedPipelineFailed = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed, .conflict],
            detail: "Jan",
            updatedAt: "2026-12-11T10:12:00Z",
            commentTokens: ["t:100:2026-12-11T10:08:00.000Z"],
            pipelineToken: "900:2026-12-11T10:12:00.000Z"
        )
        let pipeAlert = tracker.apply([retriedPipelineFailed])
        check(pipeAlert.map(\.iid) == [500] && tracker.visibleItems.map(\.iid) == [500],
              "new or retried pipeline failure auto-restores and notifies")

        // Re-opening previously resolved thread 200 -> MUST notify!
        check(tracker.dismiss(id: "12!500", fingerprint: retriedPipelineFailed.fingerprint), "dismisses after pipeline failure")
        let reopenedThread = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed, .conflict],
            detail: "Anna",
            updatedAt: "2026-12-11T10:14:00Z",
            commentTokens: ["t:100:2026-12-11T10:08:00.000Z", "t:200:2026-12-11T10:00:00.000Z"],
            pipelineToken: "900:2026-12-11T10:12:00.000Z"
        )
        check(tracker.apply([reopenedThread]).map(\.iid) == [500] && tracker.visibleItems.map(\.iid) == [500],
              "re-opening a previously resolved thread auto-restores and notifies")

        // Without dismissal: fixing reasons one by one never duplicates notifications until a new reason arrives (ready_to_merge).
        let onlyConflict = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.conflict],
            updatedAt: "2026-12-11T10:16:00Z"
        )
        check(tracker.apply([onlyConflict]).isEmpty, "reducing active reasons without dismissal never repeats notifications")
        let nowReady = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.readyToMerge],
            updatedAt: "2026-12-11T10:18:00Z"
        )
        check(tracker.apply([nowReady]).map(\.iid) == [500], "transitioning to ready_to_merge fires a fresh notification")
    }

    // A merge is a terminal event, independent of ready-to-merge notifications.
    do {
        let data = Data(#"{"version":1,"merge_requests":[{"project_id":2,"iid":88,"repo":"ui","reasons":["merged"]}]}"#.utf8)
        let items = try MergeRequestParser.parse(data)
        var tracker = MergeRequestTracker(notifyOnReady: false)
        let ready = MergeRequestAttention(id: "2!88", iid: 88, repo: "ui", reasons: [.readyToMerge], updatedAt: "t")
        _ = tracker.apply([ready])
        _ = tracker.dismiss(id: ready.id)
        let notes = MergeRequestNotification.make(for: tracker.apply(items))
        check(notes.first?.title == "Merge Request !88 merged", "merge supersedes dismissed ready signal")
        check(tracker.apply(items).isEmpty, "merge replay does not notify twice")
        let state = try JSONEncoder().encode(tracker.persistedState)
        var restored = MergeRequestTracker(persisted: try JSONDecoder().decode(MergeRequestTracker.PersistedState.self, from: state))
        check(restored.apply([]).isEmpty && restored.visibleItems == items, "merged row survives restart and empty polls")
        let snapshot = MergeRequestSnapshot(state: .ok, items: restored.visibleItems)
        check(snapshot.totalCount == 1 && snapshot.blockingCount == 0 && snapshot.readyCount == 0,
              "merged row counts toward attention without being blocking or ready")
        _ = restored.dismiss(id: ready.id)
        check(restored.apply(items).isEmpty && restored.visibleItems.isEmpty, "dismissed merge stays hidden on replay")
        check(MergeRequestTracker(persisted: restored.persistedState).visibleItems.isEmpty, "dismissed merge stays hidden after restart")
    } catch {
        check(false, "merge transition: \(error)")
    }

    // 4. Notification formatting and injection-safe osascript argv
    do {
        let commentMR = MergeRequestAttention(id: "1!77", iid: 77, repo: "core\"svc",
                                              reasons: [.comment], detail: "O'Connor", updatedAt: "t1")
        let readyMR = MergeRequestAttention(id: "2!88", iid: 88, repo: "ui",
                                            reasons: [.readyToMerge], detail: nil, updatedAt: "t2")
        let notes = MergeRequestNotification.make(for: [commentMR, readyMR])
        check(notes.count == 2, "up to 3 MRs produce individual notifications with MR numbers")
        check(notes[0].title == "Merge Request !77 needs attention" && notes[0].subtitle == "core\"svc"
              && notes[0].body == "comment (O'Connor)", "blocking notification carries MR number, repo, and reason")
        check(notes[1].title == "Merge Request !88 ready to merge" && notes[1].body == "ready to merge",
              "ready notification uses ready-to-merge wording")
        let argv = notes[0].osascriptArguments()
        check(argv.first == "/usr/bin/osascript" && argv.suffix(3) == [notes[0].body, notes[0].title, notes[0].subtitle],
              "osascript passes user text strictly via argv without interpolating into AppleScript source")

        let many = (1...5).map {
            MergeRequestAttention(id: "1!\($0)", iid: $0, repo: "repo", reasons: [.comment], updatedAt: "t")
        }
        let grouped = MergeRequestNotification.make(for: many)
        check(grouped.count == 1 && grouped[0].title == "5 Merge Requests need attention"
              && grouped[0].subtitle == "!1, !2, !3, !4…",
              "more than 3 simultaneous alerts collapse into one summary notification")
    }

    // 5. Poller lifecycle with fake command runner (no live Herdr/SSH)
    do {
        let cfg = MergeRequestConfig(
            machine: "work-win",
            command: ["fake-mr-check"],
            pollIntervalSeconds: 60,
            timeoutSeconds: 5,
            notificationsEnabled: true,
            notifyOnReady: true,
            hcBinPath: "/fake/hc"
        )
        let lock = NSLock()
        var invocations: [[String]] = []
        var snapshots: [MergeRequestSnapshot] = []
        var deliveredNotifications: [[MergeRequestNotification]] = []
        let gotPoll = DispatchSemaphore(value: 0)
        let gotNotify = DispatchSemaphore(value: 0)

        let poller = MergeRequestPoller(config: cfg, runCommand: { argv in
            lock.lock()
            invocations.append(argv)
            lock.unlock()
            let json = #"{"version":1,"merge_requests":[{"project_id":5,"iid":305,"repo":"billing","reasons":["comment"],"detail":"Ala","updated_at":"2026-12-11T12:00:00Z"}]}"#
            return .exited(0, stdout: Data(json.utf8), stderrBytes: 0)
        })
        poller.onChange = { snap in
            lock.lock()
            snapshots.append(snap)
            let isOK = snap.state == .ok && snap.totalCount == 1
            lock.unlock()
            if isOK { gotPoll.signal() }
        }
        poller.onNotify = { notes in
            lock.lock()
            deliveredNotifications.append(notes)
            lock.unlock()
            gotNotify.signal()
        }

        poller.start()
        usleep(80_000)
        lock.lock()
        let beforeConnect = invocations.count
        lock.unlock()
        check(beforeConnect == 0 && poller.snapshot().state == .waitingForMachine("work-win"),
              "poller waits silently while configured remote machine is disconnected")

        poller.updateMachineAvailability(MachineAvailability(known: ["work-win"], connected: ["work-win"]))
        check(gotPoll.wait(timeout: .now() + 2) == .success, "poller polls immediately once target machine connects")
        check(gotNotify.wait(timeout: .now() + 2) == .success, "poller emits native notification payload on new MR")

        lock.lock()
        let firstArgv = invocations.first
        let firstNotify = deliveredNotifications.first?.first
        lock.unlock()
        check(firstArgv == ["/fake/hc", "exec", "--on", "work-win", "--timeout", "5", "--", "fake-mr-check"],
              "poller invokes hc exec --on <machine> --timeout <N> -- <command>")
        check(firstNotify?.title == "Merge Request !305 needs attention" && firstNotify?.subtitle == "billing",
              "notification payload matches parsed MR")

        let itemFP = poller.snapshot().items.first?.fingerprint
        // Disconnect before dismissal must NOT republish offline rows under waitingForMachine.
        poller.updateMachineAvailability(MachineAvailability(known: ["work-win"], connected: []))
        check(poller.snapshot().state == .waitingForMachine("work-win") && poller.snapshot().totalCount == 0,
              "disconnecting remote machine returns snapshot to waitingForMachine")
        poller.dismiss(id: "5!305", fingerprint: itemFP)
        check(poller.snapshot().state == .waitingForMachine("work-win") && poller.snapshot().totalCount == 0,
              "dismissing after disconnect never republishes offline MR rows")

        // Reconnect, wait for poll, then dismiss cleanly while connected.
        poller.updateMachineAvailability(MachineAvailability(known: ["work-win"], connected: ["work-win"]))
        check(gotPoll.wait(timeout: .now() + 2) == .success, "reconnect triggers immediate poll")
        poller.dismiss(id: "5!305", fingerprint: poller.snapshot().items.first?.fingerprint)
        check(poller.snapshot().totalCount == 0 && poller.snapshot().dismissedCount == 1,
              "poller dismiss updates snapshot immediately")

        poller.stop()
        check(poller.drain(timeout: 2), "poller drains cleanly on stop")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mr-offline-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let merged = MergeRequestAttention(id: "5!306", iid: 306, repo: "billing", reasons: [.merged], updatedAt: "t")
        var tracker = MergeRequestTracker()
        _ = tracker.apply([merged])
        MergeRequestTracker.savePersisted(tracker.persistedState, to: file)
        let offline = MergeRequestPoller(config: cfg, stateFile: file)
        check(offline.snapshot().items == [merged], "persisted merge is visible before connecting")
        offline.updateMachineAvailability(MachineAvailability(known: ["work-win"], connected: ["work-win"]))
        offline.updateMachineAvailability(nil)
        check(offline.snapshot().items == [merged], "disconnect keeps merged row and badge")
        offline.dismiss(id: merged.id, fingerprint: merged.fingerprint)
        check(offline.snapshot().items.isEmpty && offline.snapshot().state == .waitingForMachine("work-win"),
              "merged row can be dismissed while offline")
        check(MergeRequestPoller(config: cfg, stateFile: file).snapshot().items.isEmpty,
              "offline dismissal survives restart")
    }
}
