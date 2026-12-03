import Foundation
import OverlayCore

/// 240 finished records with a 5000-byte argv (a [String], as Terminal defines it): about 1.2 MB on the wire, above the ordinary 1 MiB line limit.
func archivedHistoryFixture() -> [[String: Any]] {
    (0..<240).map { index -> [String: Any] in
        ["address": "old/\(index)", "state": "finished", "reported": true, "status": NSNull(), "argv": [String(repeating: "a", count: 5000)]]
    }
}

func checkCoreEvents() {
    func terminal(_ address: String, _ state: String = "working", turn: Any? = nil, seen: Any? = nil) -> [String: Any] {
        var value: [String: Any] = ["address": address, "state": "live", "reported": true, "status": ["state": state],
                                    "cwd": "/repo", "title": "task", "labels": ["agent": "true"]]
        if let turn { value["turn"] = turn }
        if let seen { value["labels"] = ["agent": "true", "herdr.seen": seen] }
        return value
    }
    func event(_ seq: Any, _ type: String, _ address: String = "t1", _ data: Any = [String: Any]()) -> [String: Any] {
        ["jsonrpc": "2.0", "method": "event", "params": ["seq": seq, "type": type, "terminal": address, "data": data]]
    }
    func heartbeat(_ seq: Any) -> [String: Any] { ["jsonrpc": "2.0", "method": "heartbeat", "params": ["seq": seq]] }
    func missed(_ seq: Any, _ terminals: [[String: Any]]) -> [String: Any] {
        ["jsonrpc": "2.0", "method": "missed", "params": ["seq": seq, "terminals": terminals]]
    }
    func status(_ state: Any) -> [String: Any] { ["status": state, "records": [String: Any](), "reported": true] }
    func expect(_ condition: Bool, _ name: String, line: Int = #line) { check(condition, name, line: line) }
    do {
        var historical = terminal("t0", "done"); historical["state"] = "finished"
        var reducer = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [terminal("t1"), terminal("host/t2", "idle"), historical]])
        expect(try reducer.currentRecords().map(\.key.paneID) == ["t1", "host/t2"], "event snapshot filters history, keeps local and remote")
        expect(try reducer.apply(event(2, "status", "t1", status(["state": "done"])))?.first?.status == .done, "status replaces root status")
        expect(try reducer.apply(event(3, "status", "t1", status(["state": "idle"])))?.first?.status == .idle, "sequential done and idle are both reduced")
        _ = try reducer.apply(event(4, "turn", "t1", ["turn": 999, "state": "done"]))
        expect(try reducer.currentRecords().first?.status == .idle, "turn's state never replaces root status")
        expect(try reducer.apply(event(5, "title", "t1", ["title": "new"]))?.first?.activity == "new", "title changes activity")
        for (seq, type, data) in [(6, "labels", ["labels": ["agent": "true"]] as [String: Any]),
                                  (7, "size", ["cols": 80, "rows": 24]), (8, "keep", ["keep": true])] {
            _ = try reducer.apply(event(seq, type, "t1", data))
        }
        _ = try reducer.apply(event(9, "foreground", "t1", NSNull()))
        expect(try reducer.currentRecords().first?.status == .idle, "non-display metadata leaves status unchanged")
        _ = try reducer.apply(event(10, "lost", "t1", ["reason": "signaled", "exit_code": NSNull(), "signal": 9, "finished_ms": NSNull()]))
        expect(try reducer.currentRecords().contains { $0.key.paneID == "t1" }, "kept lost terminal stays live")
        _ = try reducer.apply(event(11, "finished", "t1", ["reason": "exited", "exit_code": 0, "signal": NSNull(), "finished_ms": 123]))
        expect(try !reducer.currentRecords().contains { $0.key.paneID == "t1" }, "finished terminal is hidden")
        _ = try reducer.apply(event(12, "created", "t3", terminal("t3")))
        _ = try reducer.apply(event(13, "restarted", "t3", terminal("t3", "blocked")))
        expect(try reducer.currentRecords().first { $0.key.paneID == "t3" }?.status == .blocked, "created and restarted upsert complete records")
        _ = try reducer.apply(event(14, "removed", "t3"))
        expect(try !reducer.currentRecords().contains { $0.key.paneID == "t3" }, "removed drops record")
        _ = try reducer.apply(["jsonrpc": "2.0", "method": "event", "params": ["seq": 15, "type": "doc", "data": ["name": "app", "version": 1]]])
        _ = try reducer.apply(heartbeat(15))
        check(reducer.sequence == 15, "actual heartbeat method accepts unchanged sequence")
        _ = try reducer.apply(missed(15, [terminal("host/t4")]))
        expect(try reducer.currentRecords().map(\.key.paneID) == ["host/t4"], "actual missed method replaces snapshot at equal sequence")
        _ = try reducer.apply(event(15, "removed", "host/t4"))
        _ = try reducer.apply(missed(14, []))
        expect(try reducer.currentRecords().count == 1, "events at or below snapshot and older missed are ignored")
        _ = try reducer.apply(event(16, "status", "host/t4", status(NSNull())))
        expect(try reducer.currentRecords().isEmpty, "cleared root status is omitted")
    } catch { check(false, "valid wire notifications reduce: \(error)") }

    do {
        let address = "host/t7"
        let subagent = ["subagents/run": ["state": "working", "app": "pi-subagents"]]
        let active = subagent.merging(["overlay/pi-background": ["state": "working"]]) { first, _ in first }
        var remote = terminal(address, "working")
        remote["status"] = ["state": "working", "app": "pi"]
        remote["records"] = active
        var reducer = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [remote]])
        var store = Store(sources: [.local])
        store.succeed("local", generation: 0, agents: try reducer.currentRecords(), now: 0)

        func update(_ seq: UInt64, _ root: String, _ records: [String: Any]) throws -> [AgentRecord] {
            let frame: [String: Any] = ["status": ["state": root, "app": "pi"], "records": records, "reported": true]
            let agents = try reducer.apply(event(seq, "status", address, frame))!
            store.succeed("local", generation: 0, agents: agents, now: seconds(Double(seq)))
            return agents
        }
        let done = try update(2, "done", active)
        let busy = store.view(now: seconds(2))
        check(done.first?.status == .done && busy[0].rows[0].status == .working, "OSC work changes display, not root status")
        check(busy[0].rows[0].completionEventAt == nil && SectionView.activeCounts(in: busy) == [.working: 1],
              "ongoing background work suppresses completion and counts as one working agent")
        check(MascotMood.select(in: busy, now: seconds(2)) == .working && !SectionView.isQuiet(busy),
              "background work uses the normal animation and prevents auto-hide")
        _ = try update(3, "blocked", [:])
        let blocked = store.view(now: seconds(3))[0].rows[0]
        check(blocked.status == .blocked && blocked.completionEventAt == nil, "root blocked takes precedence even after records clear")
        _ = try update(4, "idle", subagent)
        check(store.view(now: seconds(4))[0].rows[0].status == .working, "a remaining native subagent keeps the same working status")
        _ = try update(5, "idle", ["retained": ["state": "error"], "finished": ["state": "done"], "invalid": false])
        let finished = store.view(now: seconds(5))[0].rows[0]
        check(finished.status == .done && finished.completionEventAt == seconds(5), "deferred completion survives blocked and releases when records clear")

        _ = try update(6, "done", [:])
        _ = try update(7, "idle", active)
        check(store.view(now: seconds(7))[0].rows[0].completionEventAt == nil, "new background work hides an already scheduled celebration")
        _ = try update(8, "idle", [:])
        let resumed = store.view(now: seconds(8))
        check(resumed[0].rows[0].completionEventAt == seconds(6), "ending background work restores the original completion timestamp")
        check(MascotMood.select(in: resumed, now: seconds(9)) != .celebrating, "an already scheduled celebration does not gain extra time")

        _ = try update(9, "done", active)
        store.rebaseline("local")
        _ = try update(10, "done", [:])
        check(store.view(now: seconds(10))[0].rows[0].completionEventAt == nil, "clearing a record after rebaseline does not replay completion")

        var claude = terminal("t8", "idle", turn: 1, seen: "1")
        claude["status"] = ["state": "idle", "app": "claude-code"]
        claude["records"] = ["some-child": ["state": "working"]]
        func renderClaude() throws -> [SectionView] {
            let agents = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [claude]]).currentRecords()
            store.succeed("local", generation: 0, agents: agents, now: seconds(10))
            return store.view(now: seconds(10))
        }
        let claudeBusy = try renderClaude()
        check(claudeBusy[0].rows[0].status == .working && !SectionView.isQuiet(claudeBusy),
              "all apps can use named OSC records")
        claude.removeValue(forKey: "records")
        claude["labels"] = ["herdr.seen": "1", "overlay.pi-jobs": "v1:2:1"]
        let claudeIdle = try renderClaude()
        check(claudeIdle[0].rows[0].status == .idle && SectionView.isQuiet(claudeIdle),
              "clearing active records restores idle; obsolete labels do not count")
    } catch { check(false, "OSC background records reduce: \(error)") }
    for bad in [true as Any, -1, 1.5, "1"] {
        do { _ = try CoreEventReducer(snapshot: ["seq": bad, "terminals": []]); check(false, "invalid sequence rejected") }
        catch { check(true, "invalid sequence rejected") }
    }
    do {
        var reducer = try CoreEventReducer(snapshot: ["seq": NSNumber(value: UInt64.max), "terminals": [terminal("t1")]])
        check(reducer.sequence == UInt64.max, "full uint64 sequence is preserved without a Double conversion")
        _ = try reducer.apply(event(1, "removed"))
        expect(try reducer.currentRecords().count == 1, "large unsigned sequence cannot turn negative and accept stale events")
        _ = try reducer.apply(missed(NSNumber(value: UInt64.max), []))
        expect(try reducer.currentRecords().isEmpty, "uint64 max missed snapshot still resynchronizes")
    } catch { check(false, "unsigned sequence boundary: \(error)") }
    do {
        _ = try CoreEventReducer(snapshot: ["seq": 0, "terminals": [terminal("t1"), terminal("t1")]])
        check(false, "duplicate addresses rejected")
    } catch { check(true, "duplicate addresses rejected") }

    do {
        let records = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [terminal("t1"), terminal("host/t2"), terminal("local/t3"), terminal("unknown/t4")]]).currentRecords()
        var remote = CoreRemoteState()
        check(remote.visible(records).map(\.key.paneID) == ["t1"], "failed initial monitor never blocks local or exposes unverified remote")
        let connected = MachineAvailability(known: ["host", "local"], connected: ["host", "local"])
        remote.update(connected)
        check(remote.visible(records).map(\.key.paneID) == ["t1", "host/t2", "local/t3"], "connected baseline includes a machine named local, excludes unknown prefixes")
        remote.update(nil)
        check(remote.visible(records).map(\.key.paneID) == ["t1"], "monitor failure hides all remote")
        remote.update(connected)
        check(remote.visible(records).count == 3, "monitor recovery preserves healthy stream sync")
        remote.update(MachineAvailability(known: ["host", "local"], connected: ["local"]))
        remote.update(connected)
        check(remote.visible(records).map(\.key.paneID) == ["t1", "local/t3"], "connected alone never revives known stale mirrors or affects other machines")
        remote.didSynchronize(records)
        check(remote.visible(records).count == 3, "missed authorizes synchronized connected mirrors")
        remote.update(MachineAvailability(known: ["host", "local"], connected: ["local"]))
        remote.didSynchronize(records)
        check(remote.visible(records).count == 2, "sync before connectivity poll still withholds disconnected machine")
        remote.update(connected)
        check(remote.visible(records).count == 3, "completed sync is retained when connected poll arrives later")
        remote.update(MachineAvailability(known: ["local"], connected: ["local"]))
        check(remote.visible(records).map(\.key.paneID) == ["t1", "local/t3"], "forgetting a machine never makes its cached addresses local")
    } catch { check(false, "remote readiness: \(error)") }

    do {
        // Empty sync before discovery: the next poll shows the new machine connected, and its agent must not wait for a missed that never comes.
        let records = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [terminal("t1"), terminal("new/t7")]]).currentRecords()
        var remote = CoreRemoteState()
        remote.update(MachineAvailability(known: [], connected: []))
        remote.didSynchronize([])
        remote.update(MachineAvailability(known: ["new"], connected: ["new"]))
        expect(remote.visible(records).map(\.key.paneID) == ["t1", "new/t7"], "machine discovered connected after an empty sync shows its agent")
    } catch { check(false, "newly discovered machine: \(error)") }

    do {
        // Over 1 MiB of finished history: only live records reach the parser; stubs still accept later metadata and removal.
        let history = archivedHistoryFixture()
        let snapshot: [String: Any] = ["seq": 1, "terminals": history + [terminal("t1")]]
        let wireBytes = try JSONSerialization.data(withJSONObject: snapshot).count
        check(wireBytes > AgentListParser.maxBytes, "history fixture exceeds the ordinary 1 MiB line limit")
        var reducer = try CoreEventReducer(snapshot: snapshot)
        _ = try reducer.apply(event(2, "title", "old/0", ["title": "late"]))
        _ = try reducer.apply(event(3, "restarted", "old/1", history[1]))
        _ = try reducer.apply(event(4, "lost", "old/2", ["reason": "signaled", "exit_code": NSNull(), "signal": 9, "finished_ms": NSNull()]))
        _ = try reducer.apply(event(5, "removed", "old/0"))
        expect(try reducer.currentRecords().map(\.key.paneID) == ["t1"], "stub metadata, restart and late lost leave history hidden")
    } catch { check(false, "finished history retention: \(error)") }

    do {
        var item = terminal("budget")
        let envelope = #"{"result":{"terminals":[]}}"#.utf8.count
        let base = try JSONSerialization.data(withJSONObject: item).count
        item["title"] = String(repeating: "x", count: AgentListParser.maxBytes - envelope - base + 4)
        let bytes = try JSONSerialization.data(withJSONObject: ["result": ["terminals": [item]]])
        expect(bytes.count == AgentListParser.maxBytes, "budget fixture is exactly 1 MiB")
        var reducer = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [item]])
        expect(try AgentListParser.parse(bytes).first?.activity == reducer.currentRecords().first?.activity, "exact budget parser and reducer agree")
        _ = try reducer.apply(event(2, "size", "budget", ["cols": 80, "rows": 24]))
        do { _ = try reducer.currentRecords(); check(false, "metadata over budget rejected") }
        catch ParseError.oversized { check(true, "metadata over budget rejected") }
        _ = try reducer.apply(event(3, "size", "budget", [:]))
        expect(try reducer.currentRecords().count == 1, "metadata removal restores budget")
        do { _ = try reducer.apply(event(4, "title", "budget", ["title": (item["title"] as! String) + "x"])); check(false, "one byte over budget rejected") }
        catch ParseError.oversized { check(true, "one byte over budget rejected") }
        _ = try reducer.apply(event(5, "finished", "budget", [:]))
        expect(try reducer.currentRecords().isEmpty, "finished stub releases budget")
    } catch { check(false, "snapshot byte budget: \(error)") }

    for (field, value) in [("reported", 1 as Any), ("status", "bad" as Any), ("title", 7 as Any)] {
        var item = terminal("invalid")
        item[field] = value
        do {
            let data = try JSONSerialization.data(withJSONObject: ["result": ["terminals": [item]]])
            let parserError: ParseError?
            do { _ = try AgentListParser.parse(data); parserError = nil } catch { parserError = error as? ParseError }
            let reducerError: ParseError?
            do { _ = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [item]]).currentRecords(); reducerError = nil }
            catch { reducerError = error as? ParseError }
            expect(parserError == .invalidField(field) && reducerError == parserError, "parser and reducer reject invalid \(field)")
        } catch { check(false, "invalid \(field) fixture: \(error)") }
    }

    do {
        let title = NSMutableString(string: "snapshot title")
        let status = NSMutableDictionary(dictionary: ["state": "working"])
        let metadata = NSMutableArray(array: ["small"])
        var item = terminal("mutable")
        item["title"] = title; item["status"] = status; item["metadata"] = metadata
        var reducer = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [item]])
        title.append(String(repeating: "x", count: AgentListParser.maxBytes))
        status["state"] = "blocked"
        metadata.add(String(repeating: "x", count: AgentListParser.maxBytes))
        for _ in 0..<2 {
            let record = try reducer.currentRecords().first
            expect(record?.activity == "snapshot title" && record?.status == .working, "snapshot freezes nested mutable Foundation values")
        }
        let patchTitle = NSMutableString(string: "patched")
        _ = try reducer.apply(event(2, "title", "mutable", ["title": patchTitle]))
        patchTitle.append(String(repeating: "x", count: AgentListParser.maxBytes))
        expect(try reducer.currentRecords().first?.activity == "patched", "title patch freezes mutable string")
        let labels = NSMutableDictionary(dictionary: ["herdr.seen": "1"])
        let nested = NSMutableArray(array: ["small"])
        labels["extra"] = nested
        _ = try reducer.apply(event(3, "labels", "mutable", ["labels": labels]))
        nested.add(String(repeating: "x", count: AgentListParser.maxBytes))
        labels["herdr.seen"] = "2"
        expect(try reducer.currentRecords().first?.seenTurn == 1, "labels patch freezes mutable dictionary and array")
        let replacementTitle = NSMutableString(string: "restarted")
        let replacementStatus = NSMutableDictionary(dictionary: ["state": "idle"])
        let replacementArray = NSMutableArray(array: ["small"])
        var replacement = terminal("mutable")
        replacement["title"] = replacementTitle; replacement["status"] = replacementStatus; replacement["metadata"] = replacementArray
        _ = try reducer.apply(event(4, "restarted", "mutable", replacement))
        replacementTitle.append(String(repeating: "x", count: AgentListParser.maxBytes))
        replacementStatus["state"] = "blocked"
        replacementArray.add(String(repeating: "x", count: AgentListParser.maxBytes))
        for _ in 0..<2 {
            let record = try reducer.currentRecords().first
            expect(record?.activity == "restarted" && record?.status == .idle, "upsert freezes nested mutable Foundation values")
        }
        _ = try reducer.apply(event(5, "title", "mutable", ["title": "still within budget"]))
        expect(try reducer.currentRecords().first?.activity == "still within budget", "later patch re-encodes frozen metadata within budget")
    } catch { check(false, "mutable input isolation: \(error)") }

    // A malformed lifecycle state is a parser error, not an empty healthy snapshot: only explicit "finished" is skipped.
    for state in [42 as Any, "bogus", NSNull()] {
        var malformed = terminal("t2"); malformed["state"] = state
        do {
            _ = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [terminal("t1"), malformed]]).currentRecords()
            check(false, "malformed terminal state is rejected in snapshots")
        } catch ParseError.invalidField("state") {
            check(true, "malformed terminal state is rejected in snapshots")
        } catch { check(false, "malformed terminal state raises the parser error: \(error)") }
    }

    do {
        var now: UInt64 = 0
        let model = OverlayModel(sources: [.local], clock: { now })
        let records = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [terminal("t1")]]).currentRecords()
        let generation = model.begin("local")
        model.streamUpdate("local", generation: generation, agents: records, baseline: true)
        now = seconds(30)
        model.streamUpdate("local", generation: generation, agents: records, refresh: false)
        now = seconds(46)
        check(model.snapshot()[0].stale, "machine-only updates cannot keep a silent stream fresh")
        model.streamHeartbeat("local", generation: generation)
        check(model.snapshot()[0].stale, "late heartbeat cannot resurrect an expired source")
        model.wake()
        model.streamUpdate("local", generation: generation, agents: records, baseline: true)
        model.streamHeartbeat("local", generation: generation)
        check(model.snapshot()[0].problem == .afterWake, "old stream generation cannot clear wake invalidation")
        let current = model.begin("local")
        now = seconds(47)
        model.streamUpdate("local", generation: current, agents: records, baseline: true)
        model.streamFailure("local", generation: generation, failure: .malformed)
        check(!model.snapshot()[0].stale, "old generation failure cannot invalidate recovered stream")
        var reducer = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [terminal("t1")]])
        now = seconds(48)
        model.streamUpdate("local", generation: current, agents: try reducer.apply(event(2, "status", "t1", status(["state": "done"])))!)
        now = seconds(49)
        model.streamUpdate("local", generation: current, agents: try reducer.apply(event(3, "status", "t1", status(["state": "idle"])))!)
        check(model.snapshot()[0].rows[0].status == .done && model.snapshot()[0].rows[0].completionEventAt == seconds(48), "no-label idle status preserves pending completion and celebration")
        for time in [60.0, 75, 90, 105, 120] { now = seconds(time); model.streamHeartbeat("local", generation: current) }
        check(!model.snapshot()[0].stale && model.snapshot()[0].rows.count == 1, "heartbeats preserve idle cache beyond retention")
        check(model.snapshot()[0].rows[0].status == .done, "heartbeats preserve unacknowledged completion")
        model.streamUpdate("local", generation: current, agents: try CoreEventReducer(snapshot: ["seq": 4, "terminals": [terminal("t1", "done")]]).currentRecords(), baseline: true)
        check(model.snapshot()[0].rows[0].completionEventAt == nil, "missed baseline does not celebrate recovery")
        let labels = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [
            terminal("local/t1", "done", turn: UInt64.max, seen: String(UInt64.max - 1)),
            terminal("host/t2", "done", turn: 8, seen: "8")
        ]]).currentRecords()
        let local = labels[0], remote = labels[1]
        check(local.key.paneID == "local/t1" && local.turn == UInt64.max && local.seenTurn == UInt64.max - 1,
              "exact uint64 turn and local seen label parse")
        check(remote.key.paneID == "host/t2" && remote.turn == 8 && remote.seenTurn == 8,
              "remote seen label parses by stable address")
        let tracker = CompletionTracker()
        check(tracker.display(local) == .done && tracker.display(remote) == .idle,
              "done is pending only when turn exceeds valid seen label")
        var idleUnread = terminal("t3", "idle", turn: 9, seen: "8")
        let unread = try AgentListParser.parse(JSONSerialization.data(withJSONObject: ["result": ["terminals": [idleUnread]]]))[0]
        check(tracker.display(unread) == .done, "idle with a valid unread turn projects done")
        idleUnread["labels"] = ["other": "9"]
        let noReceipt = try AgentListParser.parse(JSONSerialization.data(withJSONObject: ["result": ["terminals": [idleUnread]]]))[0]
        check(noReceipt.seenTurn == nil && tracker.display(noReceipt) == .idle,
              "missing read label and plain idle turn do not imply completion")
        for badSeen: Any in ["", "-1", "1.0", String(UInt64.max) + "0", true] {
            var malformed = terminal("bad", "done", turn: 4)
            malformed["labels"] = ["herdr.seen": badSeen]
            let record = try AgentListParser.parse(JSONSerialization.data(withJSONObject: ["result": ["terminals": [malformed]]]))[0]
            check(record.seenTurn == nil && tracker.display(record) == .done,
                  "invalid seen value never acknowledges raw done")
        }
        let boolTurn = try AgentListParser.parse(JSONSerialization.data(withJSONObject: ["result": ["terminals": [terminal("bool", "done", turn: true, seen: "0")]]]))[0]
        let overflowTurn = try AgentListParser.parse(Data(#"{"result":{"terminals":[{"address":"overflow","state":"live","reported":true,"status":{"state":"done"},"turn":18446744073709551616,"labels":{"herdr.seen":"0"}}]}}"#.utf8))[0]
        check(overflowTurn.turn == nil && tracker.display(overflowTurn) == .done, "overflow turn is not converted through lossy numeric storage")
        check(boolTurn.turn == nil && tracker.display(boolTurn) == .done, "boolean turn is not accepted as an integer")
        let override = try AgentListParser.parse(JSONSerialization.data(withJSONObject: ["result": ["terminals": [
            terminal("work", "working", turn: 9, seen: "0"), terminal("block", "blocked", turn: 9, seen: "0")
        ]]]))
        check(override.map(tracker.display) == [.working, .blocked], "working and blocked override unread labels")

        let seenAhead = try AgentListParser.parse(JSONSerialization.data(withJSONObject: ["result": ["terminals": [terminal("ahead", "done", turn: 4, seen: "5")]]]))[0]
        let turnKey = AgentKey(paneID: "turn-only")
        var turnTracker = CompletionTracker()
        turnTracker.apply(try AgentListParser.parse(JSONSerialization.data(withJSONObject: ["result": ["terminals": [terminal("turn-only", "idle", turn: 1, seen: "1")]]])), now: 1)
        let turnUpdate = try AgentListParser.parse(JSONSerialization.data(withJSONObject: ["result": ["terminals": [terminal("turn-only", "idle", turn: 2, seen: "1")]]]))
        turnTracker.apply(turnUpdate, now: 2)
        check(turnTracker.display(turnUpdate[0]) == .done && turnTracker.completionEventAt(turnKey) == nil,
              "turn-only unread transition does not create a celebration")
        check(tracker.display(seenAhead) == .idle, "seen turn above current turn is an idle projection")
        let unknown = try AgentListParser.parse(JSONSerialization.data(withJSONObject: ["result": ["terminals": [terminal("unknown", "future", turn: 9, seen: "0")]]]))[0]
        check(tracker.display(unknown) == .unknown, "unknown status remains unknown despite unread label")
        var labelNow = seconds(90)
        let labelModel = OverlayModel(sources: [.local], clock: { labelNow })
        let labelGeneration = labelModel.begin("local")
        var labelReducer = try CoreEventReducer(snapshot: ["seq": 1, "terminals": [terminal("t1", "idle", turn: 6, seen: "6")]])
        labelModel.streamUpdate("local", generation: labelGeneration, agents: try labelReducer.currentRecords(), baseline: true)
        let doneStatus = try labelReducer.apply(event(2, "status", "t1", status(["state": "done"])))!
        labelModel.streamUpdate("local", generation: labelGeneration, agents: doneStatus)
        check(labelModel.snapshot()[0].rows[0].status == .idle && labelModel.snapshot()[0].rows[0].completionEventAt == seconds(90),
              "status transition records celebration while turn still equals seen")
        let advancedTurn = try labelReducer.apply(event(3, "turn", "t1", ["turn": 7]))!
        labelModel.streamUpdate("local", generation: labelGeneration, agents: advancedTurn)
        check(labelModel.snapshot()[0].rows[0].status == .done && labelModel.snapshot()[0].rows[0].completionEventAt == seconds(90),
              "turn after status reveals done without losing completion event")
        let readLabels = try labelReducer.apply(event(4, "labels", "t1", ["labels": ["other": "x", "herdr.seen": "7"]]))!
        labelModel.streamUpdate("local", generation: labelGeneration, agents: readLabels)
        check(labelModel.snapshot()[0].rows[0].status == .idle && labelModel.snapshot()[0].rows[0].completionEventAt == seconds(90),
              "whole-map read-label update acknowledges without a new celebration")
        labelModel.streamHeartbeat("local", generation: labelGeneration)
        check(labelModel.snapshot()[0].rows[0].status == .idle, "heartbeat does not resurrect a label-acknowledged done")
        let unreadLabels = try labelReducer.apply(event(5, "labels", "t1", ["labels": ["herdr.seen": "6"]]))!
        labelModel.streamUpdate("local", generation: labelGeneration, agents: unreadLabels)
        check(labelModel.snapshot()[0].rows[0].status == .done && labelModel.snapshot()[0].rows[0].completionEventAt == seconds(90),
              "mark-unread changes current projection without replaying celebration")
        labelModel.streamUpdate("local", generation: labelGeneration,
                                agents: try labelReducer.apply(event(6, "status", "t1", status(["state": "working"])))!)
        labelNow = seconds(91)
        labelModel.streamUpdate("local", generation: labelGeneration,
                                agents: try labelReducer.apply(event(7, "status", "t1", status(["state": "done"])))!)
        labelModel.streamUpdate("local", generation: labelGeneration,
                                agents: try labelReducer.apply(event(8, "turn", "t1", ["turn": 8]))!)
        check(labelModel.snapshot()[0].rows[0].status == .done && labelModel.snapshot()[0].rows[0].completionEventAt == seconds(91),
              "next status completion creates a fresh event")
        labelModel.wake()
        let afterWake = labelModel.begin("local")
        labelModel.streamUpdate("local", generation: afterWake, agents: try labelReducer.currentRecords(), baseline: true)
        check(labelModel.snapshot()[0].rows[0].completionEventAt == nil && labelModel.snapshot()[0].rows[0].status == .done,
              "wake baseline preserves unread projection without replaying celebration")
    } catch { check(false, "stream model lifecycle: \(error)") }
}
