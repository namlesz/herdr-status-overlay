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
              "comment_authors": {
                "t:200:2026-12-11T10:05:00.000Z": "Jan\nKowalski",
                "t:100:2026-12-11T10:00:00.000Z": "Anna",
                "t:999:2026-12-11T09:00:00.000Z": "IgnoredUnknownToken"
              },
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
        check(items[0].commentAuthors == [
            "t:100:2026-12-11T10:00:00.000Z": "Anna",
            "t:200:2026-12-11T10:05:00.000Z": "Jan Kowalski"
        ], "comment_authors sanitized and restricted to active comment_tokens")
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
            #"{"version":1,"merge_requests":[{"iid":10,"repo":"r","reasons":["comment"],"comment_authors":"not-an-object"}]}"#,
            #"{"version":1,"merge_requests":[{"iid":10,"repo":"r","reasons":["comment"],"comment_authors":{"t:1:x":123}}]}"#,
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
        tracker.apply([mr1, mr2])
        check(tracker.visibleItems.map(\.iid) == [142, 201], "blocking and ready MRs appear together")

        check(tracker.dismiss(id: "12!142", fingerprint: "stale-fp") == false,
              "dismissing with a stale fingerprint does not hide a newer MR revision")
        check(tracker.dismiss(id: "12!142", fingerprint: mr1.fingerprint),
              "dismissing active MR with matching fingerprint succeeds")
        check(tracker.visibleItems.map(\.iid) == [201] && tracker.dismissedCount == 1,
              "dismissed MR hidden from visible list")
        tracker.apply([mr1, mr2])
        check(tracker.visibleItems.map(\.iid) == [201],
              "unchanged poll keeps dismissed MR hidden")

        // Persist and reload across simulated restart
        MergeRequestTracker.savePersisted(tracker.persistedState, to: stateFile)
        var reloaded = MergeRequestTracker(persisted: MergeRequestTracker.loadPersisted(from: stateFile))
        reloaded.apply([mr1, mr2])
        check(reloaded.visibleItems.map(\.iid) == [201],
              "reloaded tracker preserves dismissals")

        let mr1Updated = MergeRequestAttention(id: "12!142", iid: 142, repo: "payments-api",
                                               reasons: [.comment, .pipelineFailed], detail: "Anna",
                                               updatedAt: "2026-12-11T10:10:00Z")
        reloaded.apply([mr1Updated, mr2])
        check(reloaded.visibleItems.map(\.iid) == [142, 201] && reloaded.dismissedCount == 0,
              "updated MR auto-restores from dismissal")

        _ = reloaded.dismiss(id: "10!201")
        check(reloaded.clearDismissed() && reloaded.visibleItems.count == 2,
              "clearing dismissed MRs restores visibility")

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
        tracker.apply([baseMR])
        check(tracker.visibleItems == [baseMR], "multi-reason MR has one row")
        check(tracker.dismiss(id: "12!500", fingerprint: baseMR.fingerprint), "dismisses multi-reason MR")

        let metadataOnlyUpdate = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed, .conflict],
            detail: "Anna",
            updatedAt: "2026-12-11T10:02:00Z",
            commentTokens: ["t:100:2026-12-11T09:50:00.000Z", "t:200:2026-12-11T10:00:00.000Z"],
            pipelineToken: "900:2026-12-11T09:58:00.000Z"
        )
        tracker.apply([metadataOnlyUpdate])
        check(tracker.visibleItems.isEmpty && tracker.dismissedCount == 1,
              "unrelated MR updated_at change keeps MR dismissed")

        // Resolving one of two comment threads (closing newer Anna thread, leaving older Jan thread) stays quiet.
        let resolvedOneThread = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed, .conflict],
            detail: "Jan",
            updatedAt: "2026-12-11T10:04:00Z",
            commentTokens: ["t:100:2026-12-11T09:50:00.000Z"],
            pipelineToken: "900:2026-12-11T09:58:00.000Z"
        )
        tracker.apply([resolvedOneThread])
        check(tracker.visibleItems.isEmpty && tracker.dismissedCount == 1,
              "resolving one of multiple comment threads keeps MR dismissed")

        // Fixing conflict while comment + pipeline failure remain stays quiet (subset of seen signals).
        let fixedConflict = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed],
            detail: "Jan",
            updatedAt: "2026-12-11T10:06:00Z",
            commentTokens: ["t:100:2026-12-11T09:50:00.000Z"],
            pipelineToken: "900:2026-12-11T09:58:00.000Z"
        )
        tracker.apply([fixedConflict])
        check(tracker.visibleItems.isEmpty && tracker.dismissedCount == 1,
              "fixing one of multiple reasons keeps MR dismissed")

        let editedOldComment = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed],
            detail: "Jan",
            updatedAt: "2026-12-11T10:08:00Z",
            commentTokens: ["t:100:2026-12-11T10:08:00.000Z"],
            pipelineToken: "900:2026-12-11T09:58:00.000Z"
        )
        tracker.apply([editedOldComment])
        check(tracker.visibleItems.map(\.iid) == [500] && tracker.dismissedCount == 0,
              "editing an existing active comment auto-restores")
        check(tracker.visibleItems.first?.reasons == [.comment]
              && tracker.visibleItems.first?.actionText == "comment (Jan)",
              "only the newly edited comment is shown while dismissed pipeline failure stays hidden")

        check(tracker.dismiss(id: "12!500", fingerprint: tracker.visibleItems.first?.fingerprint),
              "dismissing using visible row fingerprint dismisses all active signals")
        let conflictReturned = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed, .conflict],
            detail: "Jan",
            updatedAt: "2026-12-11T10:10:00Z",
            commentTokens: ["t:100:2026-12-11T10:08:00.000Z"],
            pipelineToken: "900:2026-12-11T09:58:00.000Z"
        )
        tracker.apply([conflictReturned])
        check(tracker.visibleItems.map(\.iid) == [500]
              && tracker.visibleItems.first?.reasons == [.conflict]
              && tracker.visibleItems.first?.actionText == "conflict"
              && tracker.visibleItems.first?.primaryReason == .conflict,
              "returning conflict after resolution shows only conflict, not dismissed comment or pipeline")

        check(tracker.dismiss(id: "12!500", fingerprint: tracker.visibleItems.first?.fingerprint),
              "dismisses after returning conflict")
        let retriedPipelineFailed = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed, .conflict],
            detail: "Jan",
            updatedAt: "2026-12-11T10:12:00Z",
            commentTokens: ["t:100:2026-12-11T10:08:00.000Z"],
            pipelineToken: "900:2026-12-11T10:12:00.000Z"
        )
        tracker.apply([retriedPipelineFailed])
        check(tracker.visibleItems.map(\.iid) == [500]
              && tracker.visibleItems.first?.reasons == [.pipelineFailed]
              && tracker.visibleItems.first?.actionText == "pipeline failed",
              "new or retried pipeline failure shows only pipeline failed")

        check(tracker.dismiss(id: "12!500", fingerprint: retriedPipelineFailed.fingerprint),
              "dismisses after pipeline failure")
        let reopenedThread = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.comment, .pipelineFailed, .conflict],
            detail: "Jan",
            updatedAt: "2026-12-11T10:14:00Z",
            commentTokens: ["t:100:2026-12-11T10:08:00.000Z", "t:200:2026-12-11T10:00:00.000Z"],
            commentAuthors: [
                "t:100:2026-12-11T10:08:00.000Z": "Jan",
                "t:200:2026-12-11T10:00:00.000Z": "Anna"
            ],
            pipelineToken: "900:2026-12-11T10:12:00.000Z"
        )
        tracker.apply([reopenedThread])
        check(tracker.visibleItems.map(\.iid) == [500]
              && tracker.visibleItems.first?.reasons == [.comment]
              && tracker.visibleItems.first?.commentTokens == ["t:200:2026-12-11T10:00:00.000Z"]
              && tracker.visibleItems.first?.actionText == "comment (Anna)",
              "re-opening an older resolved thread shows only that thread and resolves its own author")

        let onlyConflict = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.conflict],
            updatedAt: "2026-12-11T10:16:00Z"
        )
        tracker.apply([onlyConflict])
        check(tracker.visibleItems.isEmpty && tracker.dismissedCount == 1,
              "resolving the new thread keeps already-dismissed conflict hidden")
        let nowReady = MergeRequestAttention(
            id: "12!500", iid: 500, repo: "checkout",
            reasons: [.readyToMerge],
            updatedAt: "2026-12-11T10:18:00Z"
        )
        tracker.apply([nowReady])
        check(tracker.visibleItems == [nowReady], "visible row reflects nowReady")
    }

    // 3c. Partial dismissal workflow: comment dismissed -> conflict appears -> only conflict shown, persisted, sorted
    do {
        var tracker = MergeRequestTracker()
        let initialComment = MergeRequestAttention(
            id: "20!77", iid: 77, repo: "orders",
            reasons: [.comment],
            detail: "Kasia",
            updatedAt: "2026-12-16T09:00:00Z",
            commentTokens: ["t:501:2026-12-16T09:00:00.000Z"],
            commentAuthors: ["t:501:2026-12-16T09:00:00.000Z": "Kasia"]
        )
        tracker.apply([initialComment])
        check(tracker.dismiss(id: "20!77", fingerprint: initialComment.fingerprint), "dismisses initial comment")

        let commentPlusConflict = MergeRequestAttention(
            id: "20!77", iid: 77, repo: "orders",
            reasons: [.comment, .conflict],
            detail: "Kasia",
            updatedAt: "2026-12-16T09:10:00Z",
            commentTokens: ["t:501:2026-12-16T09:00:00.000Z"],
            commentAuthors: ["t:501:2026-12-16T09:00:00.000Z": "Kasia"]
        )
        let otherPipelineMR = MergeRequestAttention(
            id: "20!78", iid: 78, repo: "orders",
            reasons: [.pipelineFailed],
            updatedAt: "2026-12-16T09:10:00Z",
            pipelineToken: "801:2026-12-16T09:10:00.000Z"
        )
        tracker.apply([commentPlusConflict, otherPipelineMR])
        check(tracker.visibleItems.map(\.iid) == [78, 77],
              "visible items re-sort by effective primary reason (pipeline failed ahead of conflict)")
        let visible77 = tracker.visibleItems.last!
        check(visible77.reasons == [.conflict] && visible77.detail == nil && visible77.actionText == "conflict",
              "dismissed comment is omitted when conflict arrives")

        // Persisting and reloading keeps partial dismissal intact.
        let encoded = try! JSONEncoder().encode(tracker.persistedState)
        var reloaded = MergeRequestTracker(persisted: try! JSONDecoder().decode(MergeRequestTracker.PersistedState.self, from: encoded))
        reloaded.apply([commentPlusConflict])
        check(reloaded.visibleItems.count == 1
              && reloaded.visibleItems[0].reasons == [.conflict]
              && reloaded.visibleItems[0].actionText == "conflict",
              "partial dismissal survives persistence round-trip")

        // Stale click with old conflict-only fingerprint is rejected if a new pipeline failure just arrived.
        let staleFP = reloaded.visibleItems[0].fingerprint
        let plusPipeline = MergeRequestAttention(
            id: "20!77", iid: 77, repo: "orders",
            reasons: [.comment, .pipelineFailed, .conflict],
            detail: "Kasia",
            updatedAt: "2026-12-16T09:12:00Z",
            commentTokens: ["t:501:2026-12-16T09:00:00.000Z"],
            commentAuthors: ["t:501:2026-12-16T09:00:00.000Z": "Kasia"],
            pipelineToken: "802:2026-12-16T09:12:00.000Z"
        )
        reloaded.apply([plusPipeline])
        check(reloaded.dismiss(id: "20!77", fingerprint: staleFP) == false,
              "stale visible fingerprint does not swallow a newly arrived signal")
        check(reloaded.visibleItems[0].reasons == [.pipelineFailed, .conflict]
              && reloaded.visibleItems[0].actionText == "pipeline failed · conflict",
              "shows both new signals while still hiding dismissed comment")

        // Clicking with current visible fingerprint dismisses everything currently active.
        check(reloaded.dismiss(id: "20!77", fingerprint: reloaded.visibleItems[0].fingerprint),
              "dismissing with current visible fingerprint hides MR")
        reloaded.apply([plusPipeline])
        check(reloaded.visibleItems.isEmpty && reloaded.dismissedCount == 1,
              "MR stays fully hidden on subsequent unchanged polls")
    }

    // A merge is a terminal event.
    do {
        let data = Data(#"{"version":1,"merge_requests":[{"project_id":2,"iid":88,"repo":"ui","reasons":["merged"]}]}"#.utf8)
        let items = try MergeRequestParser.parse(data)
        var tracker = MergeRequestTracker()
        let ready = MergeRequestAttention(id: "2!88", iid: 88, repo: "ui", reasons: [.readyToMerge], updatedAt: "t")
        tracker.apply([ready])
        _ = tracker.dismiss(id: ready.id)
        tracker.apply(items)
        check(tracker.visibleItems == items, "merge supersedes dismissed ready signal")
        tracker.apply(items)
        check(tracker.visibleItems == items, "merge replay does not duplicate rows")
        let state = try JSONEncoder().encode(tracker.persistedState)
        var restored = MergeRequestTracker(persisted: try JSONDecoder().decode(MergeRequestTracker.PersistedState.self, from: state))
        restored.apply([])
        check(restored.visibleItems == items, "merged row survives restart and empty polls")
        let snapshot = MergeRequestSnapshot(state: .ok, items: restored.visibleItems)
        check(snapshot.totalCount == 1 && snapshot.blockingCount == 0 && snapshot.readyCount == 0,
              "merged row counts toward attention without being blocking or ready")
        _ = restored.dismiss(id: ready.id)
        restored.apply(items)
        check(restored.visibleItems.isEmpty, "dismissed merge stays hidden on replay")
        check(MergeRequestTracker(persisted: restored.persistedState).visibleItems.isEmpty, "dismissed merge stays hidden after restart")
    } catch {
        check(false, "merge transition: \(error)")
    }

    // 4. Only copy links from the configured GitLab.
    do {
        let configData = Data(#"{"machine":"win","scriptPath":"check.ps1","gitlabUrl":"https://git.test:8443","notificationsEnabled":true,"notifyOnReady":true,"hcBinPath":"/fake/hc"}"#.utf8)
        guard case .configured(let config) = MergeRequestConfig.parse(configData) else {
            check(false, "old config still loads")
            return
        }
        let url = "https://git.test:8443/team/sub/repo/-/merge_requests/88"
        let data = Data(#"{"merge_requests":[{"iid":88,"repo":"repo","web_url":"\#(url)","reasons":["merged"]}]}"#.utf8)
        let item = try MergeRequestParser.parse(data)[0]
        check(config.validatedURL(for: item) == url, "preserves the exact MR link for copying")
        for bad in [nil, "http://git.test:8443/team/repo/-/merge_requests/88",
                    "https://git.test.evil:8443/team/repo/-/merge_requests/88",
                    "https://git.test/team/repo/-/merge_requests/88", url + "1", url + "?x",
                    url.replacingOccurrences(of: "team", with: ".."),
                    url.replacingOccurrences(of: "team", with: "';exit; '")] {
            let unsafe = MergeRequestAttention(id: "1!88", iid: 88, repo: "repo", reasons: [.comment],
                                               updatedAt: "", webURL: bad)
            check(config.validatedURL(for: unsafe) == nil, "missing or unsafe link rejected")
        }
        let oldState = Data(#"{"dismissed":{"1!88":["comment"]},"notified":{"1!88":["comment"]},"pendingMerges":[{"id":"2!99","iid":99,"repo":"ui","reasons":["merged"],"updatedAt":"t","commentTokens":[]}]}"#.utf8)
        let saved = try JSONDecoder().decode(MergeRequestTracker.PersistedState.self, from: oldState)
        check(saved.dismissed["1!88"] == ["comment"]
              && MergeRequestTracker(persisted: saved).visibleItems.map(\.iid) == [99],
              "keeps dismissals and pending merges from previous releases")
    } catch {
        check(false, "MR open: \(error)")
    }

    // 5. Poller lifecycle with fake command runner (no live Herdr/SSH)
    do {
        let cfg = MergeRequestConfig(
            machine: "work-win",
            command: ["fake-mr-check"],
            pollIntervalSeconds: 60,
            timeoutSeconds: 5,
            hcBinPath: "/fake/hc"
        )
        let lock = NSLock()
        var invocations: [[String]] = []
        var snapshots: [MergeRequestSnapshot] = []
        let gotPoll = DispatchSemaphore(value: 0)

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

        poller.start()
        usleep(80_000)
        lock.lock()
        let beforeConnect = invocations.count
        lock.unlock()
        check(beforeConnect == 0 && poller.snapshot().state == .waitingForMachine("work-win"),
              "poller waits silently while configured remote machine is disconnected")

        poller.updateMachineAvailability(MachineAvailability(known: ["work-win"], connected: ["work-win"]))
        check(gotPoll.wait(timeout: .now() + 2) == .success, "poller polls immediately once target machine connects")

        lock.lock()
        let firstArgv = invocations.first
        lock.unlock()
        check(firstArgv == ["/fake/hc", "exec", "--on", "work-win", "--timeout", "5", "--", "fake-mr-check"],
              "poller invokes hc exec --on <machine> --timeout <N> -- <command>")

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
        tracker.apply([merged])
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
