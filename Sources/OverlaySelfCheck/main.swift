import Darwin
import Foundation
import CoreGraphics
import ImageIO
import OverlayCore

// Headless test suite: fixtures and /bin/sh fakes only. No Herdr, SSH or GUI.

var failures = 0
var checks = 0

func check(_ condition: @autoclosure () -> Bool, _ name: String, line: Int = #line) {
    checks += 1
    if !condition() {
        failures += 1
        print("FAIL [\(line)] \(name)")
    }
}

checkServerLifetime()
checkCoreRPCRecovery()
checkCoreEvents()
checkCoreEventRPC()
checkCoreEventSource()
checkCoreSupervisor()
checkMergeRequestMonitor()

func json(_ agents: [[String: Any]], extra: [String: Any] = [:]) -> Data {
    let terminals = agents.map { agent -> [String: Any] in
        var terminal: [String: Any] = ["state": "live", "reported": true]
        if let address = agent["pane_id"] { terminal["address"] = address }
        if let state = agent["agent_status"] { terminal["status"] = ["state": state] }
        if let cwd = agent["cwd"] { terminal["cwd"] = cwd }
        if let title = agent["terminal_title_stripped"] { terminal["title"] = title }
        if let turn = agent["turn"] { terminal["turn"] = turn }
        if let labels = agent["labels"] { terminal["labels"] = labels }
        if let records = agent["records"] { terminal["records"] = records }
        return terminal
    }
    return try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1,
        "result": ["terminals": terminals, "machines": [], "hidden_finished": 0]])
}

func agent(_ pane: String, _ status: String, seq: Any? = nil, terminal: String? = "t-1",
           name: Any? = nil) -> [String: Any] {
    var object: [String: Any] = ["pane_id": pane, "workspace_id": "w1", "agent_status": status,
                                 "agent": "claude", "cwd": "/private", "focused": false]
    if let seq { object["turn"] = seq }
    if let terminal { object["terminal_id"] = terminal }
    if let name { object["name"] = name }
    return object
}

func parse(_ agents: [[String: Any]]) -> [AgentRecord] { try! AgentListParser.parse(json(agents)) }

func parseError(_ data: Data) -> ParseError? {
    do { _ = try AgentListParser.parse(data); return nil } catch { return error as? ParseError }
}

// MARK: Parser

do {
do {
    let raw: [String: Any] = ["jsonrpc": "2.0", "id": 1, "result": ["terminals": [
        ["address": "machine/t7", "state": "live", "reported": true, "cwd": "/work/project", "title": "Running",
         "status": ["state": "working", "app": "Claude"]],
        ["address": "local/t8", "state": "live", "reported": true, "status": ["state": "future-state"]],
        ["address": "local/t9", "state": "live", "reported": true, "status": NSNull()],
        ["address": "local/t11", "state": "live", "reported": true],
        ["address": "local/shell", "state": "live", "reported": false, "status": NSNull()],
        ["address": "local/t10", "state": "finished", "reported": true, "status": ["state": "done"]]
    ], "machines": [], "hidden_finished": 1]]
    let records = try! AgentListParser.parse(JSONSerialization.data(withJSONObject: raw))
    check(records.count == 2 && records[0].key.paneID == "machine/t7", "aggregated live local and remote terminal records parsed")
    check(records[0].status == .working && records[0].label == "Claude" && records[0].place == "project", "new status and detail fields mapped")
    check(records[1].status == .unknown, "future status remains present as unknown; reported null and absent statuses are omitted")
    var errorStatus: [String: Any] = ["jsonrpc": "2.0", "id": 1, "result": ["terminals": [["address": "x", "state": "live", "reported": true, "status": ["state": "error"]]]]]
    check((try? AgentListParser.parse(JSONSerialization.data(withJSONObject: errorStatus)))?.first?.status == .blocked, "error maps to STOP status")
    errorStatus = ["jsonrpc": "2.0", "id": 1, "result": ["terminals": [["address": "x", "state": "live", "reported": true, "status": ["state": "done"]]]]]
    check((try? AgentListParser.parse(JSONSerialization.data(withJSONObject: errorStatus)))?.first?.status == .done, "explicit done remains done")
    check(parseError(Data(count: AgentListParser.maxBytes + 1)) == .oversized, "oversized snapshot rejected")
    check(parseError(Data([0xff, 0xfe])) == .malformed, "invalid UTF-8 rejected")
    check(parseError(Data("{}".utf8)) == .malformed, "malformed envelope rejected")
    let duplicate: [String: Any] = ["jsonrpc": "2.0", "id": 1, "result": ["terminals": [
        ["address": "x", "state": "live", "reported": true], ["address": "x", "state": "live", "reported": true]]]]
    check(parseError(try! JSONSerialization.data(withJSONObject: duplicate)) == .duplicate, "duplicate addresses fail closed")
    check(Text.label("x\u{7f}y") == "x y", "labels sanitize control characters")
}

// MARK: Completions

do {
    var tracker = CompletionTracker()
    let key = AgentKey(paneID: "w1:p1")
    tracker.apply(parse([agent("w1:p1", "working", seq: 1)]), now: 0)
    tracker.apply(parse([agent("w1:p1", "done", seq: 900)]), now: 10)
    check(tracker.display(parse([agent("w1:p1", "done")])[0]) == .done && tracker.completionEventAt(key) == 10, "continuous transition to explicit done is celebrated")
    tracker.rebaseline()
    check(tracker.completionEventAt(key) == nil, "recovery clears completion event")
    tracker.apply(parse([agent("w1:p1", "done")]), now: 20)
    check(tracker.completionEventAt(key) == nil && tracker.display(parse([agent("w1:p1", "done")])[0]) == .done,
          "recovered done stays pending without replaying celebration")
    tracker.apply(parse([agent("w1:p1", "working")]), now: 21)
    check(tracker.display(parse([agent("w1:p1", "working")])[0]) == .working, "working overrides completion")
    tracker.apply(parse([agent("w1:p1", "idle", seq: 9999)]), now: 22)
    check(tracker.display(parse([agent("w1:p1", "idle", seq: 9999)])[0]) == .idle, "turn growth without a seen label never infers completion")
    tracker.apply(parse([agent("w1:p1", "done")]), now: 23)
    check(tracker.display(parse([agent("w1:p1", "done")])[0]) == .done, "explicit done without a seen label remains pending")

    var moodStore = Store(sources: [.local])
    func moodSnapshot(_ agents: [[String: Any]], at time: Double) -> [SectionView] {
        moodStore.succeed("local", generation: moodStore.begin("local"),
                          agents: parse(agents), now: seconds(time))
        return moodStore.view(now: seconds(time))
    }

    var moodViews = moodSnapshot([agent("w1:p1", "working", seq: 1)], at: 1)
    check(MascotMood.select(in: moodViews, now: seconds(1)) == .working, "working selects attentive mascot")
    moodViews = moodSnapshot([agent("w1:p1", "idle", seq: 1)], at: 2)
    check(MascotMood.select(in: moodViews, now: seconds(2)) == .sleeping, "fresh idle selects sleeping mascot")
    moodViews = moodSnapshot([agent("w1:p1", "idle", seq: 2), agent("w1:p2", "blocked")], at: 3)
    check(MascotMood.select(in: moodViews, now: seconds(3)) == .blocked, "blocked takes priority over celebration")
    moodViews = moodSnapshot([agent("w1:p1", "done")], at: 4)
    check(MascotMood.select(in: moodViews, now: seconds(4)) == .celebrating, "fresh done transition selects celebration")
    check(MascotMood.select(in: moodViews, now: seconds(7)) == .waitingForRead,
          "the ball replaces celebration until Herdr acknowledges the result")
    var seen = agent("w1:p1", "done", seq: 3)
    seen["labels"] = ["herdr.seen": "3"]
    moodViews = moodSnapshot([seen], at: 7)
    check(MascotMood.select(in: moodViews, now: seconds(7)) == .sleeping, "a read receipt puts the ball away")
    moodViews = moodSnapshot([agent("w1:p1", "working"), agent("w1:p2", "working")], at: 8)
    check(MascotMood.select(in: moodViews, now: seconds(8)) == .pairWorking, "two fresh working agents select pair scenes")
    moodViews = moodSnapshot([agent("w1:p1", "working"), agent("w1:p2", "working"), agent("w1:p3", "done")], at: 8)
    check(MascotMood.workingCount(in: moodViews) == 2,
          "a completion event does not change pair eligibility while two agents still work")
    moodViews = moodSnapshot([agent("w1:p1", "working")], at: 8)
    check(MascotMood.select(in: moodViews, now: seconds(8)) == .working, "one working agent keeps solo scenes")
    moodViews = moodSnapshot([agent("w1:p1", "working"), agent("w1:p2", "working"), agent("w1:p3", "blocked")], at: 8)
    check(MascotMood.select(in: moodViews, now: seconds(8)) == .blocked, "STOP takes priority over pair scenes")
    moodStore.fail("local", generation: moodStore.begin("local"), failure: .timeout)
    check(MascotMood.select(in: moodStore.view(now: seconds(8)), now: seconds(8)) == .unavailable,
          "stale-only sources select unavailable mascot")

    var pairBag = PairActivityBag()
    let pairTurns = (0..<24).map { _ in pairBag.next() }
    for start in stride(from: 0, to: pairTurns.count, by: PairActivity.allCases.count) {
        check(Set(pairTurns[start..<(start + PairActivity.allCases.count)]) == Set(PairActivity.allCases),
              "pair activity bag uses every scene once")
    }
    check(zip(pairTurns, pairTurns.dropFirst()).allSatisfy { $0.0 != $0.1 },
          "pair activity bag never repeats at a bag boundary")

    for activity in PairActivity.allCases {
        let seq = activity.sequence
        check(seq.frames.count >= 4, "pair \(activity) has at least four keyframes")
        check(seq.cycleDuration > 0 && seq.activityDuration >= seq.cycleDuration, "pair \(activity) plays at least one full cycle")
        check(seq.loop && seq.framesPerSecond >= 4 && seq.framesPerSecond <= 16,
              "pair \(activity) uses crisp hand-drawn keyframe cadence (\(seq.framesPerSecond) fps)")
        check(seq.keyframe(at: 0) == seq.keyframe(at: seq.cycleDuration), "pair \(activity) wraps seamlessly at its cycle duration")
    }
    check(PairActivity.tug.sequence.frames.count == 8
          && PairActivity.hop.sequence.frames.count == 8
          && PairActivity.dig.sequence.frames.count == 7
          && PairActivity.splash.sequence.frames.count == 9
          && PairActivity.steal.sequence.frames.count == 8,
          "multi-frame pair scenes use their anchored progressive keyframes")
    check(PairActivity.chase.sequence.frames == [
            .pairChase0, .pairChaseMid0, .pairChase1, .pairChaseMid1,
            .pairChase2, .pairChaseMid2, .pairChase3, .pairChaseMid3
          ]
          && PairActivity.fetch.sequence.frames == [
            .pairFetch0, .pairFetchMid0, .pairFetch1, .pairFetchMid1,
            .pairFetch2, .pairFetchMid2, .pairFetch3, .pairFetchMid3
          ]
          && PairActivity.wrestle.sequence.frames == [
            .pairWrestle0, .pairWrestleMid0, .pairWrestle1, .pairWrestleMid1,
            .pairWrestle2, .pairWrestleMid2, .pairWrestle3, .pairWrestleMid3
          ],
          "redrawn dynamic pair scenes play their full 8-frame anchored loops")
    check(!MascotPairAnimation.enterSequence.loop && !MascotPairAnimation.exitSequence.loop
          && MascotPairAnimation.enterSequence.frames.count == 7
          && MascotPairAnimation.enterSequence.frames.first == .pairEnter0
          && MascotPairAnimation.exitSequence.frames.count == 8
          && MascotPairAnimation.exitSequence.frames.first == .pairExit0
          && MascotPairAnimation.exitSequence.frames.last == .pairExit3,
          "pair entry and exit play smooth one-shot sequences")

    let enterDur = MascotPairAnimation.enterSequence.cycleDuration
    let exitDur = MascotPairAnimation.exitSequence.cycleDuration
    var pair = MascotPairAnimation()
    check(pair.frame(reduceMotion: false) == nil && pair.activeSequence(reduceMotion: false) == nil, "zero pair request stays solo")
    pair.setActive(true, reduceMotion: false)
    check(pair.frame(reduceMotion: false) == .pairEnter0
          && pair.activeSequence(reduceMotion: false)?.sequence == MascotPairAnimation.enterSequence,
          "two-agent transition begins with entry")
    pair.advance(by: enterDur)
    let firstPairSeq = pair.activeSequence(reduceMotion: false)
    let firstPairFrame = pair.frame(reduceMotion: false)
    check(firstPairFrame != nil && !MascotPairAnimation.enterSequence.frames.contains(firstPairFrame!)
          && firstPairSeq != nil && firstPairSeq!.sequence != MascotPairAnimation.enterSequence,
          "entry transitions to shared activity")
    let seq0 = firstPairSeq!.sequence
    pair.advance(by: seq0.cycleDuration * 0.5)
    let midFrame = pair.frame(reduceMotion: false)
    check(midFrame != firstPairFrame, "pair activity advances smoothly through its keyframes")
    pair.advance(by: seq0.cycleDuration * 0.5)
    check(pair.frame(reduceMotion: false) == firstPairFrame, "pair activity loops cleanly at its cycle boundary")
    let remainingActivity = seq0.activityDuration - seq0.cycleDuration
    pair.advance(by: remainingActivity)
    let nextPairSeq = pair.activeSequence(reduceMotion: false)
    check(nextPairSeq != nil && nextPairSeq!.sequence != seq0 && nextPairSeq!.elapsed == 0,
          "pair activity advances to a distinct scene after its activity duration")
    let frameBeforeCelebration = pair.frame(reduceMotion: false)
    pair.setActive(true, reduceMotion: false)
    check(pair.frame(reduceMotion: false) == frameBeforeCelebration,
          "completion with two working agents preserves the current pair activity")
    pair.setActive(false, reduceMotion: false)
    check(pair.frame(reduceMotion: false) == .pairExit0 && pair.isExiting,
          "falling below two at a cycle boundary starts the pair exit immediately")
    pair.setActive(true, reduceMotion: false)
    check(pair.frame(reduceMotion: false) == .pairExit0 && pair.isExiting, "renewed activity does not cut off the exit")
    pair.advance(by: exitDur)
    check(pair.frame(reduceMotion: false) == .pairEnter0, "renewed activity re-enters after the exit finishes")
    pair.interrupt()
    check(pair.frame(reduceMotion: false) == nil && !pair.needsTicks, "STOP interrupts any stale pair art immediately")
    pair.setActive(true, reduceMotion: true)
    let stillPair = pair.frame(reduceMotion: true)
    pair.advance(by: 1.0)
    check(stillPair != nil && pair.frame(reduceMotion: true) == stillPair
          && pair.activeSequence(reduceMotion: true) == nil && !pair.needsTicks,
          "Reduce Motion holds a static pair pose without transition ticks")
    pair.setActive(false, reduceMotion: true)
    check(pair.frame(reduceMotion: true) == nil, "Reduce Motion clears the pair immediately below two")
    var deferredPair = MascotPairAnimation()
    deferredPair.setActive(true, reduceMotion: false)
    for _ in 0..<10 { deferredPair.advance(by: 0.5, visible: false) }
    check(deferredPair.frame(reduceMotion: false) == .pairEnter0,
          "an offscreen scene does not spend its entry frames")
    deferredPair.advance(by: enterDur * 0.88, visible: true)
    check(deferredPair.frame(reduceMotion: false) == .pairEnter3,
          "pair entry resumes from its first visible frames")
    deferredPair.advance(by: enterDur * 0.2, visible: true)
    check(deferredPair.frame(reduceMotion: false) != .pairEnter0
          && deferredPair.activeSequence(reduceMotion: false)?.sequence != MascotPairAnimation.enterSequence,
          "pair activity starts only after its visible entry completes")
    let firstBoundary = enterDur / Double(MascotPairAnimation.enterSequence.frames.count)
    for early in [0.0, enterDur * 0.12, firstBoundary - 1e-7] {
        var cancelledPair = MascotPairAnimation()
        cancelledPair.setActive(true, reduceMotion: false)
        cancelledPair.advance(by: early)
        cancelledPair.advance(by: 2.0, visible: false)
        check(cancelledPair.frame(reduceMotion: false) == .pairEnter0,
              "still showing only the original dog immediately before the first boundary")
        cancelledPair.setActive(false, reduceMotion: false)
        check(cancelledPair.frame(reduceMotion: false) == nil && !cancelledPair.needsTicks,
              "cancelling entry before the friend appears does not invent a visible exit")
    }
    // At and after the first boundary (1/7 of entry duration), the friend is visible so cancellation lets entry finish.
    for (afterAppear, expected) in [
        (firstBoundary, MascotFrame.pairEnterMid0),
        (enterDur * 0.20, MascotFrame.pairEnterMid0),
        (enterDur * 0.30, MascotFrame.pairEnter1),
    ] {
        var appearedPair = MascotPairAnimation()
        appearedPair.setActive(true, reduceMotion: false)
        appearedPair.advance(by: afterAppear)
        appearedPair.setActive(false, reduceMotion: false)
        check(appearedPair.frame(reduceMotion: false) == expected,
              "cancelling after the friend appears lets the entry finish")
        appearedPair.advance(by: enterDur - afterAppear + 0.05)
        check(appearedPair.frame(reduceMotion: false) == .pairExit0 && appearedPair.isExiting,
              "exit follows the completed entry")
    }

    var finishingPair = MascotPairAnimation()
    finishingPair.setActive(true, reduceMotion: false)
    finishingPair.advance(by: enterDur)
    let activeCycle = finishingPair.activeSequence(reduceMotion: false)!.sequence.cycleDuration
    finishingPair.advance(by: activeCycle * 0.35)
    let strideFrame = finishingPair.frame(reduceMotion: false)
    finishingPair.setActive(false, reduceMotion: false)
    check(finishingPair.frame(reduceMotion: false) == strideFrame && !finishingPair.isExiting,
          "a stop request preserves the current stride")
    finishingPair.advance(by: activeCycle * 0.50)
    check(!finishingPair.isExiting, "dogs keep playing until the loop boundary")
    finishingPair.advance(by: activeCycle * 0.20)
    check(finishingPair.frame(reduceMotion: false) == .pairExit0 && finishingPair.isExiting,
          "the loop hands off to the exit at its boundary")

    // Huge finite advance during pending exit must not trap on Int conversion and cleanly transitions to exit.
    var hugeDeltaPair = MascotPairAnimation()
    hugeDeltaPair.setActive(true, reduceMotion: false)
    hugeDeltaPair.advance(by: enterDur)
    hugeDeltaPair.advance(by: 0.1)
    hugeDeltaPair.setActive(false, reduceMotion: false)
    hugeDeltaPair.advance(by: 1e300)
    check(hugeDeltaPair.isExiting && hugeDeltaPair.frame(reduceMotion: false) == .pairExit0,
          "huge finite delta exits cleanly without overflowing cycle counts")

    // PairEntryGate defers mid-cycle entry and honors reached deadlines even when a timer fires >50 ms late.
    var gate = PairEntryGate()
    check(!gate.update(selectedMood: .pairWorking, currentMood: .working, visible: true,
                       reduceMotion: false, activityElapsed: 0.02, cycleDuration: 0.72),
          "pair entry proceeds immediately near a solo cycle boundary")
    check(gate.update(selectedMood: .pairWorking, currentMood: .working, visible: true,
                      reduceMotion: false, activityElapsed: 0.30, cycleDuration: 0.72)
          && gate.pending && gate.targetElapsed == 0.72,
          "mid-cycle pair entry defers to the end of the current solo cycle")
    check(gate.update(selectedMood: .pairWorking, currentMood: .working, visible: true,
                      reduceMotion: false, activityElapsed: 0.65, cycleDuration: 0.72)
          && gate.pending,
          "pair entry stays deferred before the deadline")
    check(!gate.update(selectedMood: .pairWorking, currentMood: .working, visible: true,
                       reduceMotion: false, activityElapsed: 0.90, cycleDuration: 0.72)
          && !gate.pending && gate.targetElapsed == nil,
          "a late timer callback (>50 ms past target) enters pair mode instead of arming another full cycle")
    check(gate.update(selectedMood: .pairWorking, currentMood: .working, visible: true,
                      reduceMotion: false, activityElapsed: 0.30, cycleDuration: 0.72),
          "gate arms again for a fresh mid-cycle transition")
    check(!gate.update(selectedMood: .pairWorking, currentMood: .working, visible: false,
                       reduceMotion: false, activityElapsed: 0.35, cycleDuration: 0.72)
          && !gate.pending,
          "hiding the panel clears any pending pair-entry deferral")


    // Each work sequence uses crisp drawn keyframes with closed loops and distinct random successors.
    for activity in MascotActivity.allCases {
        let seq = activity.sequence
        check(seq.frames.count >= 8, "\(activity) has at least eight keyframes")
        check(seq.cycleDuration > 0 && seq.activityDuration >= seq.cycleDuration, "\(activity) plays at least one full cycle")
        check(seq.framesPerSecond >= 6 && seq.framesPerSecond <= 16,
              "\(activity) uses crisp hand-drawn cadence (\(seq.framesPerSecond) fps)")
        check((0..<10).allSatisfy { _ in activity.randomSuccessor() != activity },
              "\(activity) does not immediately repeat in a sample of successors")
        for t in [-50.0, -0.5, 0, 0.25, seq.cycleDuration * 0.5, seq.cycleDuration, 100.3, Double.nan, Double.infinity] {
            check(MascotAnimation.frame(for: .working, elapsed: t, reduceMotion: true, activity: activity) == .standing,
                  "Reduce Motion keeps every activity still")
            check(MascotAnimation.frame(for: .blocked, elapsed: t, reduceMotion: true, activity: activity) == .blocked,
                  "work activity never changes STOP")
            let idx = seq.frameIndex(at: t)
            check(idx >= 0 && idx < seq.frames.count, "\(activity) frame index stays in bounds for \(t)")
        }
        check(MascotAnimation.frame(for: .working, elapsed: 0, reduceMotion: false, activity: activity)
              == MascotAnimation.frame(for: .working, elapsed: seq.cycleDuration, reduceMotion: false, activity: activity),
              "\(activity) wraps seamlessly at its cycle duration")
    }
    check(MascotActivity.running.sequence.frames == [.run0, .runMid0, .run2, .runMid1, .run1, .run3, .runMid2, .runMid3],
          "running uses the eight progressive gallop poses")
    check(MascotActivity.digging.sequence.frames.count == 20 && MascotActivity.digging.sequence.frames[9] == .digB0,
          "digging uses the smooth 20-beat loop including the mid-lift bone pose")
    check(MascotActivity.fetching.sequence.frames.count == 12,
          "fetching uses the complete 12-beat loop-closing story")
    check(MascotAnimation.frame(for: .waitingForRead, elapsed: 0, reduceMotion: true) == .holdingBall,
          "the unread signal is static and accessible")

    let pet = MascotReaction.pet
    check(pet.takesPriority(over: .greeting) && !MascotReaction.greeting.takesPriority(over: .pet),
          "direct input wins without replaying a superseded greeting")
    check(!MascotReaction.curious.takesPriority(over: .pet) &&
          !MascotReaction.curious.takesPriority(over: .curious), "passive reactions do not interrupt or restart gestures")
    for reaction in [pet, .greeting, .curious] {
        check(reaction.frame(for: .pairWorking, elapsed: 0.2, reduceMotion: false, pairVisible: true) == nil,
              "an interaction never swaps out the pair scene")
    }
    let petDur = MascotReaction.petSequence.cycleDuration
    let petCycle = (0..<4).map {
        pet.frame(for: .working, elapsed: (Double($0) + 0.5) * (petDur / 4), reduceMotion: false)
    }
    check(petCycle == [.pet0, .pet2, .pet1, .pet2] &&
          pet.frame(for: .working, elapsed: 0.2, reduceMotion: true) == .pet0,
          "a pet wags smoothly through its three sitting poses or holds still in Reduce Motion")
    check(pet.frame(for: .sleeping, elapsed: 0.2, reduceMotion: false) == .sleepyPeek,
          "a sleeping dog peeks instead of leaping up")
    check(pet.frame(for: .working, elapsed: pet.duration, reduceMotion: false) == nil,
          "petting expires without changing the underlying mood")
    for reaction in [MascotReaction.curious, .pet, .greeting, .blockedHint] {
        check(reaction.frame(for: .blocked, elapsed: 0, reduceMotion: false) == nil,
              "nothing replaces immediate STOP art")
    }
    var presence = HerdrPresence(frontmost: true, now: 0)
    check(!presence.update(frontmost: true, now: 100), "no greeting on repeated Herdr activation")
    check(!presence.update(frontmost: false, now: 102), "no greeting when leaving Herdr")
    check(!presence.update(frontmost: true, now: 110), "no greeting for a quick app switch")
    check(!presence.update(frontmost: false, now: 120) && !presence.update(frontmost: false, now: 170),
          "switching between other apps does not reset time away")
    check(presence.update(frontmost: true, now: 180), "one minute away triggers one greeting")
    check(!presence.update(frontmost: true, now: 181), "the greeting is consumed by the first activation")
    let flipFrames: [MascotFrame] = [.flip0, .flipMid0, .flip1, .flipMid1, .flip2, .flipMid2, .flipMid3, .flip3]
    let flipDur = MascotAnimation.flipSequence.cycleDuration
    for mood in [MascotMood.sleeping, .working, .pairWorking, .unavailable, .celebrating] {
        check((0..<8).map {
            MascotAnimation.flipFrame(for: mood, elapsed: (Double($0) + 0.5) * (flipDur / 8), reduceMotion: false)
        } == flipFrames.map(Optional.some), "Space flip plays all eight progressive somersault poses once across its duration")
        for elapsed in [-1, flipDur, flipDur + 1, Double.infinity, -Double.infinity, Double.nan] {
            check(MascotAnimation.flipFrame(for: mood, elapsed: elapsed, reduceMotion: false) == nil,
                  "expired or invalid Space reactions return to normal animation")
        }
        check(MascotAnimation.flipFrame(for: mood, elapsed: 0.4, reduceMotion: true) == nil,
              "Reduce Motion suppresses Space reaction")
    }
    check(MascotAnimation.flipFrame(for: .blocked, elapsed: 0.4, reduceMotion: false) == nil,
          "STOP interrupts and suppresses Space reaction")
    for mood in [MascotMood.sleeping, .working, .pairWorking, .unavailable, .waitingForRead, .celebrating] {
        check(MascotAnimation.hoverFrame(for: mood, pointerInside: true) == .pointing,
              "hover takes over every non-STOP mascot scene")
        check(MascotAnimation.hoverFrame(for: mood, pointerInside: false) == nil,
              "exiting the panel releases the hover scene")
    }
    check(MascotAnimation.hoverFrame(for: .blocked, pointerInside: true) == nil,
          "STOP wins even while the pointer is over the panel")
    let stopSet = Set((0..<56).map { MascotAnimation.frame(for: .blocked, elapsed: Double($0) * 0.05, reduceMotion: false) })
    check(stopSet == Set([.blocked, .blocked1, .blocked2, .blockedMid0, .blockedMid1, .blockedMid2, .blockedMid3])
          && !stopSet.contains(.blocked3),
          "STOP animation loops smoothly through half-blink and clean blur-free tail wag poses")
    for mood in [MascotMood.sleeping, .unavailable, .celebrating] {
        check(Set((0..<48).map { MascotAnimation.frame(for: mood, elapsed: Double($0) * 0.1, reduceMotion: false) }).count == 1,
              "\(mood) keeps its single state frame")
    }
    for mood in [MascotMood.sleeping, .working, .pairWorking, .blocked, .unavailable, .celebrating] {
        check(!MascotAnimation.isAnimated(for: mood, reduceMotion: true),
              "Reduce Motion needs no animation timer for \(mood)")
        check(MascotAnimation.isAnimated(for: mood, reduceMotion: false) == (mood != .unavailable),
              "only moving poses need animation ticks: \(mood)")
        check((0..<48).allSatisfy { MascotAnimation.lift(for: mood, elapsed: Double($0) * 0.08, reduceMotion: true) == 0 },
              "Reduce Motion stops \(mood) bobbing")
        check((0..<48).allSatisfy { (0...5).contains(MascotAnimation.lift(for: mood, elapsed: Double($0) * 0.08, reduceMotion: false)) },
              "\(mood) lift stays inside the view inset")
    }
    check(MascotAnimation.lift(for: .sleeping, elapsed: 1.6, reduceMotion: false) > 1.5
          && MascotAnimation.lift(for: .sleeping, elapsed: 0, reduceMotion: false) == 0,
          "sleeping uses a smooth continuous breathing wave")
    check(MascotAnimation.lift(for: .celebrating, elapsed: 0.26, reduceMotion: false) > 4.5,
          "celebrating hops smoothly up to its 5 pt peak")

    let stillSleep = MascotAnimation.sleepPhases(elapsed: 0, reduceMotion: true)
    for t in [-5.0, 0, 0.125, 1.5, 2.9, 3.0, 100.3] {
        let phases = MascotAnimation.sleepPhases(elapsed: t, reduceMotion: false)
        check(phases.count == 3 && Set(phases).count == 3 && phases.allSatisfy { (0..<1).contains($0) },
              "three staggered sleep letters remain inside their animation cycle")
        check(MascotAnimation.sleepPhases(elapsed: t, reduceMotion: true) == stillSleep,
              "Reduce Motion freezes sleep letters")
    }
    check(MascotAnimation.sleepPhases(elapsed: 0, reduceMotion: false)
          != MascotAnimation.sleepPhases(elapsed: 1.0 / 60.0, reduceMotion: false), "sleep letters animate smoothly at 60 fps")
    check(zip(MascotAnimation.sleepPhases(elapsed: 0, reduceMotion: false),
              MascotAnimation.sleepPhases(elapsed: 3.0, reduceMotion: false)).allSatisfy { abs($0 - $1) < 1e-9 },
          "sleep letters loop every three seconds")

    let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../OverlayApp/Resources/Dog").standardizedFileURL
    func loadPNG(_ name: String) -> CGImage? {
        let url = resources.appendingPathComponent(name + ".png")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    // Every selectable frame ships as a transparent PNG with a clear perimeter.
    for frame in MascotFrame.allCases {
        guard let image = loadPNG(frame.resourceName) else {
            check(false, "\(frame.resourceName).png loads"); continue
        }
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        check(pixels.enumerated().contains { $0.offset % 4 == 3 && $0.element > 128 },
              "\(frame.resourceName).png contains visible artwork")
        let edge = (0..<image.width).flatMap { [($0, 0), ($0, image.height - 1), (0, $0), (image.width - 1, $0)] }
        check(image.width == 512 && image.height == 512 && image.alphaInfo != .none,
              "\(frame.resourceName).png is 512×512 with alpha")
        check(edge.allSatisfy { pixels[($0.1 * image.width + $0.0) * 4 + 3] == 0 },
              "\(frame.resourceName).png has a transparent perimeter")
    }
}
}

// MARK: Panel preferences and compact counters

do {
    let legacy = Data(#"{"visible":false,"screen":7,"left":42,"top":18}"#.utf8)
    var state = try! JSONDecoder().decode(PanelState.self, from: legacy)
    check(!state.minimized && !state.visible, "legacy panel state preserves visibility and defaults to expanded")
    check(state.dogScalePercent == 100, "legacy panel state defaults dog scale to 100 percent")
    for scale in [50, 100, 150, 200, 300] {
        state.dogScalePercent = scale
        let decoded = try! JSONDecoder().decode(PanelState.self, from: JSONEncoder().encode(state))
        check(decoded.dogScalePercent == scale, "dog scale \(scale) percent round-trips")
    }
    for invalid in [#"{"dogScalePercent":24}"#, #"{"dogScalePercent":301}"#,
                    #"{"dogScalePercent":"150"}"#, #"{"dogScalePercent":150.5}"#] {
        let decoded = try! JSONDecoder().decode(PanelState.self, from: Data(invalid.utf8))
        check(decoded.dogScalePercent == 100, "invalid saved dog scale falls back to 100 percent")
    }
    check(PanelState.parsePercent(" 150 ", in: PanelState.dogScalePercentRange) == 150, "dog scale accepts a trimmed whole-number percentage")
    for invalid in ["", "abc", "100.5", "24", "301"] {
        check(PanelState.parsePercent(invalid, in: PanelState.dogScalePercentRange) == nil, "dog scale rejects invalid input \(invalid)")
    }
    check(state.badgeOpacityPercent == 64, "legacy panel state defaults badge opacity to 64 percent")
    for (input, expected) in [("0", 0), (" 37\n", 37), ("100", 100)] {
        check(PanelState.parsePercent(input, in: PanelState.badgeOpacityPercentRange) == expected, "badge opacity parses \(expected) percent")
        state.badgeOpacityPercent = expected
        let decoded = try! JSONDecoder().decode(PanelState.self, from: JSONEncoder().encode(state))
        check(decoded.badgeOpacityPercent == expected, "badge opacity \(expected) percent round-trips")
    }
    for invalid in ["", "abc", "50%", "10.5", "-1", "101"] {
        check(PanelState.parsePercent(invalid, in: PanelState.badgeOpacityPercentRange) == nil, "badge opacity rejects invalid input \(invalid)")
    }
    for invalid in ["-1", "101", #""37""#, "37.5", "null", "true"] {
        let data = Data(#"{"visible":false,"badgeOpacityPercent":\#(invalid)}"#.utf8)
        let decoded = try! JSONDecoder().decode(PanelState.self, from: data)
        check(decoded.badgeOpacityPercent == 64 && !decoded.visible,
              "invalid saved badge opacity falls back to 64 percent without losing other preferences")
    }
    check(state.screen == 7 && state.left == 42 && state.top == 18, "legacy panel placement survives migration")
    check(state.direction == .topLeft && !state.mascotAnchored, "legacy panel direction and placement format default safely")
    state.mascotAnchored = true
    for direction in PanelDirection.allCases {
        state.direction = direction
        let saved = try! JSONDecoder().decode(PanelState.self, from: JSONEncoder().encode(state))
        check(saved.direction == direction && saved.left == 42 && saved.mascotAnchored,
              "direction and canonical placement round-trip without losing position")
    }
    check(!state.autoHide, "legacy panel defaults to manual mode")
    for minimized in [false, true] {
        state.minimized = minimized
        check(state.showsCompact(hovered: false) == minimized && state.showsCompact(hovered: true) == minimized,
              "manual mode ignores hover")
        state.autoHide = true
        check(state.showsCompact(hovered: false) && !state.showsCompact(hovered: true),
              "auto-hide overrides manual mode only while enabled")
        let saved = try! JSONDecoder().decode(PanelState.self, from: JSONEncoder().encode(state))
        check(saved.autoHide && saved.minimized == minimized, "auto-hide and manual preference round-trip independently")
        state.autoHide = false
        let manual = try! JSONDecoder().decode(PanelState.self, from: JSONEncoder().encode(state))
        check(manual.minimized == minimized && !manual.autoHide && !manual.visible && manual.left == 42,
              "manual preference round-trips without losing visibility or placement")
    }
    var hover = AutoHideHover()
    check(!hover.update(inside: false, now: 0) && !hover.expanded, "auto-hide starts collapsed")
    check(hover.update(inside: true, now: 1) && hover.expanded, "entering expands")
    check(!hover.update(inside: false, now: 2) && hover.expanded, "exit starts grace period")
    check(!hover.update(inside: false, now: 2.39) && hover.expanded, "panel stays open during grace")
    check(!hover.update(inside: true, now: 2.4) && hover.expanded, "re-entry cancels collapse")
    check(!hover.update(inside: false, now: 3), "second exit starts a new grace period")
    check(hover.update(inside: false, now: 3.41) && !hover.expanded, "exit collapses after 0.4 seconds")
    check(!hover.update(inside: false, now: 10), "remaining outside does not rebuild")
    check(hover.update(inside: true, now: 11), "collapsed panel can expand again")

    var store = Store(sources: [.local, SourceConfig(id: "machine:box", label: "box", staleAfter: seconds(20))])
    check(SectionView.activeCounts(in: []) == nil, "empty compact snapshot has no data")
    check(SectionView.activeCounts(in: store.view(now: 0)) == nil, "waiting compact snapshot is not zero agents")
    store.succeed("local", generation: 0,
                  agents: parse([agent("l1", "working"), agent("l2", "blocked"), agent("l3", "done"),
                                 agent("l4", "idle"), agent("l5", "unknown")]), now: 0)
    store.succeed("machine:box", generation: 0,
                  agents: parse([agent("r1", "working"), agent("r2", "done")]), now: 0)
    check(SectionView.activeCounts(in: store.view(now: 0)) == [.working: 2, .blocked: 1, .done: 2],
          "compact sums sources and excludes idle and unknown")
    store.fail("machine:box", generation: 0, failure: .timeout)
    check(SectionView.activeCounts(in: store.view(now: 0)) == [.working: 1, .blocked: 1, .done: 1],
          "compact excludes failed remote")
    store.succeed("local", generation: 0, agents: parse([agent("l3", "done")]), now: 0)
    check(SectionView.activeCounts(in: store.view(now: 0)) == [.done: 1],
          "compact removes working and blocked counters entirely when their agents disappear")
    store.succeed("local", generation: 0, agents: parse([agent("l1", "working")]), now: 0)
    check(SectionView.activeCounts(in: store.view(now: 0)) == [.working: 1],
          "compact keeps only the remaining nonzero status")
    check(SectionView.activeCounts(in: store.view(now: seconds(46))) == nil, "compact excludes stale local after the heartbeat window")
    store.succeed("local", generation: 0, agents: parse([agent("l4", "idle")]), now: seconds(8))
    check(SectionView.activeCounts(in: store.view(now: seconds(8))) == [:], "fresh idle-only snapshot has no active agents")
    store.wake()
    check(SectionView.activeCounts(in: store.view(now: seconds(8))) == nil, "wake clears usable compact counts")
}

// MARK: Store, freshness, wake

do {
    let local = SourceConfig.local
    let remote = SourceConfig(id: "machine:box", label: "box", staleAfter: seconds(20))
    var store = Store(sources: [local, remote])
    func displayed(_ now: UInt64) -> [String] {
        store.view(now: now).map(\.id)
    }
    let t0: UInt64 = 1_000 * 1_000_000_000
    func section(_ id: String, _ now: UInt64) -> SectionView { store.view(now: now).first { $0.id == id }! }

    check(section("local", t0).problem == .waiting && section("local", t0).counts == nil, "no data yet is not zeros")
    var g = store.begin("local")
    store.succeed("local", generation: g, agents: parse([agent("w1:p1", "blocked"), agent("w1:p2", "idle", seq: 3)]), now: t0)
    var view = section("local", t0)
    check(view.counts?[.blocked] == 1 && view.counts?[.idle] == 1 && view.rows.map(\.status) == [.blocked, .idle],
          "counts, blocked row before idle row")
    check(section("machine:box", t0).problem == .waiting, "sources are independent")
    check(store.view(now: t0) == store.view(now: t0 + seconds(1)), "unchanged heartbeat gives equal view")
    check(displayed(t0) == ["local", "machine:box"], "source section remains visible while waiting")

    g = store.begin("local")
    store.succeed("local", generation: g, agents: parse([agent("w1:p2", "idle", seq: 3)]), now: t0 + seconds(2))
    check(section("local", t0 + seconds(2)).rows.map(\.key.paneID) == ["w1:p2"], "full replacement removes agents")
    func snapshot(_ terminal: [String: Any]) -> [AgentRecord] {
        let data = try! JSONSerialization.data(withJSONObject: ["result": ["terminals": [terminal]]])
        return try! AgentListParser.parse(data)
    }
    let missingStatus: [String: Any] = ["address": "w1:p2", "state": "live", "reported": true]
    g = store.begin("local")
    store.succeed("local", generation: g, agents: snapshot(["address": "w1:p2", "state": "live", "reported": true, "status": ["state": "working"]]), now: t0 + seconds(3))
    check(section("local", t0 + seconds(3)).rows.count == 1, "reported live agent with status is shown")
    g = store.begin("local")
    store.succeed("local", generation: g, agents: snapshot(missingStatus), now: t0 + seconds(4))
    check(section("local", t0 + seconds(4)).rows.isEmpty, "replacement omits reported live agent after status disappears")
    g = store.begin("local")
    store.succeed("local", generation: g, agents: snapshot(["address": "w1:p2", "state": "live", "reported": true, "status": ["state": "working"]]), now: t0 + seconds(5))
    check(section("local", t0 + seconds(5)).rows.count == 1, "agent returns when status is reported again")

    view = section("local", t0 + seconds(51))
    check(view.stale && view.counts == nil && view.rows.count == 1 && view.problem == .outdated, "local stale after 45 s without heartbeat")

    g = store.begin("machine:box")
    store.succeed("machine:box", generation: g, agents: parse([agent("w9:p1", "idle", seq: 1)]), now: t0)
    check(!section("machine:box", t0 + seconds(19)).stale, "remote fresh before 20 s")
    check(section("machine:box", t0 + seconds(21)).stale, "remote stale after 20 s")
    check(displayed(t0 + seconds(19)) == ["local", "machine:box"], "fresh source remains visible")
    check(displayed(t0 + seconds(21)) == ["local", "machine:box"], "stale source section remains visible")

    g = store.begin("machine:box")
    store.fail("machine:box", generation: g, failure: .timeout)
    check(section("machine:box", t0 + seconds(1)).problem == .failed(.timeout), "failure is immediately stale")
    check(section("local", t0 + seconds(2)).problem == nil, "remote failure does not touch local")
    check(displayed(t0 + seconds(2)) == ["local", "machine:box"], "failed source section remains visible")

    store.expire(now: t0 + seconds(61))
    view = section("machine:box", t0 + seconds(61))
    check(view.rows.isEmpty && view.counts == nil, "cache dropped after 60 s, section kept")
    store.succeed("machine:box", generation: g, agents: [], now: t0 + seconds(62))
    check(displayed(t0 + seconds(62)) == ["local", "machine:box"], "successful reconnect restores even an empty remote")
    store.wake()
    check(displayed(t0 + seconds(63)) == ["local", "machine:box"], "wake keeps stale source diagnostics visible")
    let waitingSource = Store(sources: [remote]).view(now: t0)
    check(waitingSource.count == 1 && waitingSource[0].problem == .waiting, "waiting source diagnostics remain available")

    var waking = Store(sources: [local])
    g = waking.begin("local")
    waking.succeed("local", generation: g, agents: parse([agent("w1:p1", "idle", seq: 1)]), now: t0)
    let inFlight = waking.begin("local")
    waking.wake()
    check(!waking.succeed("local", generation: inFlight, agents: parse([agent("w1:p1", "idle", seq: 2)]),
                          now: t0 + seconds(1)), "read started before sleep is discarded")
    check(waking.view(now: t0 + seconds(1))[0].problem == .afterWake, "wake marks data stale")
    g = waking.begin("local")
    waking.succeed("local", generation: g, agents: parse([agent("w1:p1", "idle", seq: 2)]), now: t0 + seconds(2))
    check(waking.view(now: t0 + seconds(2))[0].rows.map(\.status) == [.idle], "first read after wake is a baseline")
    g = waking.begin("local")
    waking.succeed("local", generation: g, agents: parse([agent("w1:p1", "idle", seq: 3)]), now: t0 + seconds(3))
    let rows = waking.view(now: t0 + seconds(3))[0].rows
    check(rows.count == 1 && rows[0].status == .idle, "turn growth after baseline is not completion")

    var sorting = Store(sources: [local])
    g = sorting.begin("local")
    sorting.succeed("local", generation: g, agents: parse([agent("w2:p1", "working"), agent("w1:p9", "blocked"),
                                                           agent("w1:p1", "blocked")]), now: t0)
    let ids = sorting.view(now: t0)[0].rows.map(\.key.paneID)
    check(ids == ["w1:p1", "w1:p9", "w2:p1"], "blocked rows precede working, sorted deterministically")
}


// MARK: Finished retention and detailed rows

do {
    var store = Store(sources: [SourceConfig.local])
    func snapshot(_ status: String, _ time: Double, seq: Int = 1) -> SectionView {
        store.succeed("local", generation: store.begin("local"),
                      agents: parse([agent("w1:p1", status, seq: seq)]), now: seconds(time))
        return store.view(now: seconds(time))[0]
    }
    check(snapshot("done", 0).counts?[.done] == 1, "server done is finished on first snapshot")
    check(snapshot("done", 29).rows.first?.status == .done, "repeated server done stays pending")
    check(snapshot("done", 600).rows.map(\.status) == [.done], "no-label explicit done remains pending beyond 30 seconds")
    check(snapshot("working", 31).rows.first?.status == .working, "working row is visible")
    check(snapshot("idle", 32).rows.map(\.status) == [.idle], "working clears old completion")
    check(snapshot("done", 33).counts?[.done] == 1, "new server done transition starts a new finish")
    check(snapshot("working", 34, seq: 2).counts?[.done] == 0, "working clears completion even with a new marker")
    check(snapshot("idle", 35, seq: 2).rows.map(\.status) == [.idle], "cleared completion cannot resurface")
    check(snapshot("idle", 36, seq: 3).rows.first?.status == .idle, "turn growth never creates a finish")

    var detailed = agent("w1:p1", "working")
    detailed["cwd"] = "/repo/finance"
    detailed["terminal_title_stripped"] = "Writing tests"
    store.succeed("local", generation: store.begin("local"), agents: parse([detailed]), now: seconds(67))
    let row = store.view(now: seconds(67))[0].rows.first
    check(row?.place == "finance" && row?.activity == "Writing tests", "row carries place and activity")

    var a = agent("a", "working"), z = agent("z", "working")
    a["cwd"] = "/repo/zeta"
    z["cwd"] = "/repo/alpha"
    store.succeed("local", generation: store.begin("local"),
                  agents: parse([agent("idle", "idle"), agent("unknown", "unknown"), a, z, agent("blocked", "blocked"), agent("done", "done")]),
                  now: seconds(1208))
    check(store.view(now: seconds(1208))[0].rows.map(\.key.paneID) == ["blocked", "z", "a", "done", "unknown", "idle"],
          "rows sort blocked, working, done, unknown, idle, then place")
}

// MARK: Panel geometry (no AppKit or GUI)

do {
    for scale in [50, 100, 150, 200, 300] {
        check(PanelGeometry.mascotSide(baseSide: 96, scalePercent: scale,
                                       in: CGRect(x: 0, y: 0, width: 1920, height: 1080)) == CGFloat(96 * scale) / 100,
              "dog scale uses the selected percentage on a large screen")
    }
    let heightLimited = PanelGeometry.mascotSide(baseSide: 96, scalePercent: 300,
                                                  in: CGRect(x: 0, y: 0, width: 180, height: 100))
    check(heightLimited == 36 && heightLimited + 4 <= 100 * 0.4,
          "large dog scale respects the panel 40 percent height cap")
    let shortVisible = CGRect(x: 0, y: 0, width: 1920, height: 700)
    let shortDog = PanelGeometry.mascotSide(baseSide: 96, scalePercent: 300, in: shortVisible)
    let shortViewport = shortVisible.height * 0.4 - (shortDog + 4)
    check(shortDog == 196 && shortViewport >= 80,
          "300 percent dog scale reserves an 80 pt content viewport on a 700 pt screen")
    let widthLimited = PanelGeometry.mascotSide(baseSide: 96, scalePercent: 300,
                                                 in: CGRect(x: 0, y: 0, width: 80, height: 400))
    check(widthLimited == 64 && widthLimited + 16 <= 80,
          "large dog scale leaves safe horizontal screen margins")
    let small = CGRect(x: 0, y: 0, width: 800, height: 600)
    let largeFrame = CGRect(x: 700, y: 900, width: 340, height: 800)
    let moved = PanelGeometry.clamp(largeFrame, to: small)
    check(moved.height == 240 && small.contains(moved), "smaller monitor caps panel to 40 percent")
    let anchored = PanelGeometry.clamp(CGRect(x: 20, y: 10, width: 340, height: 500), to: small)
    check(anchored.maxY == 510, "height clamp preserves panel top when possible")
    let desktop = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let narrow = CGRect(x: 0, y: 0, width: 100, height: 200)
    let secondary = CGRect(x: -1600, y: -200, width: 1600, height: 900)
    for direction in PanelDirection.allCases {
        for screen in [desktop, small, narrow, secondary] {
            for origin in [screen.origin, CGPoint(x: screen.maxX - 112, y: screen.maxY - 100)] {
                let dog = PanelGeometry.autoHideFrame(CGRect(origin: origin, size: CGSize(width: 112, height: 100)),
                                                     expandedWidth: 420, direction: direction, in: screen)
                check(screen.contains(dog), "compact mascot remains on screen")
                check(PanelGeometry.autoHideFrame(dog, expandedWidth: 420, direction: direction, in: screen) == dog,
                      "reapplying auto-hide geometry does not move the mascot")
                for size in [CGSize(width: 112, height: 155), CGSize(width: 240, height: 155),
                             CGSize(width: 420, height: screen.height * 0.4)] {
                    let frame = PanelGeometry.autoHideFrame(
                        PanelGeometry.anchoredFrame(size: size, of: dog, direction: direction),
                        expandedWidth: 420, direction: direction, in: screen)
                    check(screen.contains(frame), "all directions fit at screen edges")
                    check(PanelGeometry.anchoredFrame(size: dog.size, of: frame, direction: direction) == dog,
                          "all directions keep canonical mascot position through resizing and restore")
                }
            }
        }
    }
    let compact = CGRect(x: 1700, y: 1000, width: 160, height: 40)
    check(PanelGeometry.clamp(compact, to: desktop) == compact,
          "restoring compact dimensions preserves saved placement near the right edge")
    let tiny = CGRect(x: -100, y: -50, width: 200, height: 300)
    let fitted = PanelGeometry.clamp(largeFrame, to: tiny)
    check(fitted.width == 200 && fitted.height == 120 && tiny.contains(fitted),
          "small screens and negative screen coordinates stay visible")
}

// MARK: Latest-wins UI delivery

do {
    let mailbox = LatestSections()
    let initial = Store(sources: [SourceConfig.local]).view(now: 0)
    check(mailbox.replace(initial), "first UI update schedules a delivery")
    var extraDeliveries = 0
    for _ in 0..<1_000 { if mailbox.replace([]) { extraDeliveries += 1 } }
    check(extraDeliveries == 0 && mailbox.take().isEmpty, "busy UI keeps only the latest sections")
    check(mailbox.replace(initial) && mailbox.take() == initial, "UI delivery can be scheduled again after take")
}

do {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("overlay state \(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let legacy = home.appendingPathComponent(".local/state/herdr/plugins/local.status-overlay/panel.json")
    try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
    let original = Data("private-panel-settings".utf8)
    try original.write(to: legacy)
    let resolved = try OverlayStateDirectory.resolve(home: home.path, xdgStateHome: nil)
    let copied = resolved.appendingPathComponent("panel.json")
    check(resolved.lastPathComponent == "HerdrStatusOverlay" && (try? Data(contentsOf: copied)) == original,
          "copies old panel preferences into standalone state")
    check((try? Data(contentsOf: legacy)) == original, "legacy panel preferences remain unchanged")
    let xdg = home.appendingPathComponent("xdg")
    let resolvedXDG = try OverlayStateDirectory.resolve(home: home.path, xdgStateHome: xdg.path)
    check(resolvedXDG.path == xdg.appendingPathComponent("herdr-status-overlay").path, "respects XDG state home")
    let emptyOverride = try OverlayStateDirectory.resolve(home: home.path, xdgStateHome: xdg.path, override: "")
    let emptyEnvironment = try OverlayStateDirectory.resolve(home: home.path, xdgStateHome: "", override: "")
    check(emptyOverride == resolvedXDG && emptyEnvironment == resolved, "empty state variables use the same fallbacks as the launch scripts")
    let custom = home.appendingPathComponent("custom")
    let saved = Data("saved-standalone-settings".utf8)
    try saved.write(to: copied)
    _ = try OverlayStateDirectory.resolve(home: home.path, xdgStateHome: nil)
    check((try? Data(contentsOf: copied)) == saved, "migration preserves existing standalone preferences")
    let resolvedCustom = try OverlayStateDirectory.resolve(home: home.path, xdgStateHome: nil, override: custom.path)
    check(resolvedCustom.path == custom.path && (try? Data(contentsOf: custom.appendingPathComponent("panel.json"))) == original,
          "explicit state directory also migrates legacy preferences")
    let blocked = home.appendingPathComponent("not-a-directory")
    try Data().write(to: blocked)
    var rejectedMigration = false
    do { _ = try OverlayStateDirectory.resolve(home: home.path, xdgStateHome: nil, override: blocked.path) }
    catch { rejectedMigration = true }
    check(rejectedMigration && (try? Data(contentsOf: legacy)) == original,
          "failed migration never falls back to writable legacy settings")

    let fd = try OverlayStateDirectory.acquireInstanceLock(in: resolved)
    check(fd != nil, "first overlay acquires the instance lock")
    defer { if let fd { close(fd) } }
    let duplicate = try OverlayStateDirectory.acquireInstanceLock(in: resolved)
    check(duplicate == nil, "another overlay owning the lock is not a startup error")
    if let duplicate { close(duplicate) }

    let invalidLock = home.appendingPathComponent("invalid-lock")
    try FileManager.default.createDirectory(at: invalidLock.appendingPathComponent("overlay.lock"), withIntermediateDirectories: true)
    do {
        if let unexpected = try OverlayStateDirectory.acquireInstanceLock(in: invalidLock) { close(unexpected) }
        check(false, "invalid lock must not look like a second overlay")
    } catch { check(true, "invalid lock is a startup error") }
}

// MARK: Config

do {
    let source = SourceConfig.local
    check(Array(source.focusArguments(paneID: "machine/t7")?.suffix(4) ?? []) == ["do", "agent.focus", "--terminal", "machine/t7"],
          "focus passes the stable aggregated terminal address without a shell")
    check(source.focusArguments(paneID: "--help") == nil, "option-like address rejected")
    check(source.focusArguments(paneID: "") == nil, "empty address rejected")
}

// MARK: Process runner (fake children)

func run(_ script: String, timeout: Double = 5, maxStdout: Int = 1 << 20) -> (RunOutcome, Double, pid_t) {
    var limits = RunLimits()
    limits.timeout = timeout
    limits.maxStdout = maxStdout
    let runner = ProcessRunner(limits: limits)
    let start = Date()
    let outcome = runner.run(["/bin/sh", "-c", script])
    return (outcome, Date().timeIntervalSince(start), runner.lastGroup)
}

/// Killed orphans may stay as zombies until launchd reaps them, so allow a short settle time.
func groupGone(_ group: pid_t) -> Bool {
    for _ in 0..<50 {
        if kill(-group, 0) == -1 && errno == ESRCH { return true }
        usleep(20_000)
    }
    return false
}

do {
    var (outcome, _, _) = run("printf ok")
    check(outcome == .exited(0, stdout: Data("ok".utf8), stderrBytes: 0), "captures stdout")
    (outcome, _, _) = run("exit 3")
    check(outcome == .exited(3, stdout: Data(), stderrBytes: 0), "reports exit code")

    let (slow, _, _) = run("printf a; sleep 0.2; printf b; sleep 0.2; printf c")
    check(slow == .exited(0, stdout: Data("abc".utf8), stderrBytes: 0), "slow writer collected")

    let (closedPipes, _, _) = run("exec 1>&- 2>&-; sleep 0.2; exit 0")
    check(closedPipes == .exited(0, stdout: Data(), stderrBytes: 0),
          "EOF on both pipes does not kill a running child")
    let (closedTimeout, _, _) = run("exec 1>&- 2>&-; sleep 30", timeout: 0.3)
    check(closedTimeout == .timedOut, "closed pipes still enforce the child timeout")

    let (timedOut, took, group) = run("sleep 30 & sleep 30", timeout: 0.5)
    check(timedOut == .timedOut && took < 3, "timeout kills child")
    check(groupGone(group), "timeout kills whole process group")

    let (straggler, stragglerTook, stragglerGroup) = run("(sleep 30 &); printf ok")
    if case .exited(0, let out, _) = straggler { check(out == Data("ok".utf8), "straggler output kept") }
    else { check(false, "straggler run exits normally") }
    check(stragglerTook < 3, "leftover group members do not hold the read open")
    check(groupGone(stragglerGroup), "leftover group members cleaned up")

    let (big, _, _) = run("head -c 2000000 /dev/zero")
    check(big == .oversized, "oversized stdout stopped")

    let (flood, _, _) = run("head -c 5000000 /dev/zero >&2; printf done")
    check(flood == .exited(0, stdout: Data("done".utf8), stderrBytes: 5_000_000), "stderr flood drained, not kept")

    let (stdin, stdinTook, _) = run("cat")
    check(stdin == .exited(0, stdout: Data(), stderrBytes: 0) && stdinTook < 2, "stdin is /dev/null")

    let (tty, _, _) = run("if (: < /dev/tty) 2>/dev/null; then printf tty; else printf none; fi")
    check(tty == .exited(0, stdout: Data("none".utf8), stderrBytes: 0), "no controlling terminal for prompts")

    let missing = ProcessRunner().run(["/nonexistent/herdr", "agent", "list"])
    check(missing == .spawnFailed(ENOENT), "spawn failure reported")

    let killed = run("kill -TERM $$").0
    check(killed == .signaled(SIGTERM), "signal reported")

    let runner = ProcessRunner()
    let finished = DispatchSemaphore(value: 0)
    var cancelled: RunOutcome?
    let cancelStart = Date()
    DispatchQueue.global().async {
        cancelled = runner.run(["/bin/sh", "-c", "sleep 30"])
        finished.signal()
    }
    usleep(200_000)
    runner.cancel()
    check(finished.wait(timeout: .now() + 3) == .success && cancelled == .cancelled, "cancel stops child")
    check(Date().timeIntervalSince(cancelStart) < 3 && groupGone(runner.lastGroup), "cancel cleans group")
    check(runner.run(["/bin/sh", "-c", "printf x"]) == .cancelled, "cancelled runner starts nothing")
}

// MARK: Stream delivery

do {
    let model = OverlayModel(sources: [.local], clock: { 0 })
    var notifications = 0
    model.onChange = { _ in notifications += 1 }
    let generation = model.begin("local")
    let agents = parse([agent("p1", "idle")])
    model.streamUpdate("local", generation: generation, agents: agents, baseline: true)
    model.streamUpdate("local", generation: generation, agents: agents)
    model.streamHeartbeat("local", generation: generation)
    model.tick()
    let snapshot = model.snapshot() // Synchronizes with the queued tick before reading the callback count.
    check(snapshot[0].problem == nil && notifications == 1, "unchanged stream, heartbeat and tick do not notify the UI")
    model.streamFailure("local", generation: generation, failure: .timeout)
    check(model.snapshot()[0].problem == .failed(.timeout) && notifications == 2, "a stream failure reaches the UI")
}

// MARK: Confetti

do {
    let defaultState = PanelState()
    check(!defaultState.confettiOnComplete, "confetti on completion is opt-in (off by default)")
    let legacy = try! JSONDecoder().decode(PanelState.self, from: Data("{\"visible\":true,\"autoHide\":true}".utf8))
    check(!legacy.confettiOnComplete, "legacy panel.json without confettiOnComplete decodes safely as false")
    var enabledState = PanelState()
    enabledState.confettiOnComplete = true
    let roundTripped = try! JSONDecoder().decode(PanelState.self, from: try! JSONEncoder().encode(enabledState))
    check(roundTripped.confettiOnComplete, "confettiOnComplete persists through JSON round-trip")

    var confettiStore = Store(sources: [.local])
    func confettiSnapshot(_ agents: [[String: Any]], at time: Double) -> [SectionView] {
        confettiStore.succeed("local", generation: confettiStore.begin("local"),
                              agents: parse(agents), now: seconds(time))
        return confettiStore.view(now: seconds(time))
    }

    var trigger = ConfettiTrigger()
    var views = confettiSnapshot([agent("p1", "working"), agent("p2", "working")], at: 1)
    trigger.resetSeen(from: views)
    check(!trigger.shouldFire(in: views, now: seconds(1), enabled: true, panelVisible: true, reduceMotion: false),
          "baseline working state does not fire confetti")

    // Fires once on fresh completion, even when another agent is blocked (STOP).
    views = confettiSnapshot([agent("p1", "done"), agent("p2", "blocked")], at: 2)
    check(trigger.shouldFire(in: views, now: seconds(2), enabled: true, panelVisible: true, reduceMotion: false),
          "fresh completion fires confetti even when another agent is blocked")
    check(!trigger.shouldFire(in: views, now: seconds(2.5), enabled: true, panelVisible: true, reduceMotion: false),
          "unchanged completion does not re-fire confetti")


    // Cooldown suppresses rapid back-to-back completion storms, then allows firing again after cooldown.
    views = confettiSnapshot([agent("p1", "done"), agent("p2", "done")], at: 2.6)
    check(!trigger.shouldFire(in: views, now: seconds(2.6), enabled: true, panelVisible: true, reduceMotion: false),
          "completion within cooldown window is coalesced")
    views = confettiSnapshot([agent("p1", "working"), agent("p2", "done")], at: 3.0)
    _ = trigger.shouldFire(in: views, now: seconds(3.0), enabled: true, panelVisible: true, reduceMotion: false)
    views = confettiSnapshot([agent("p1", "done"), agent("p2", "done")], at: 4.0)
    check(trigger.shouldFire(in: views, now: seconds(4.0), enabled: true, panelVisible: true, reduceMotion: false),
          "re-completing after cooldown fires a new confetti burst")

    // Hidden panel, disabled toggle, and Reduce Motion suppress without replaying retroactively.
    views = confettiSnapshot([agent("p1", "working"), agent("p2", "working")], at: 6.0)
    _ = trigger.shouldFire(in: views, now: seconds(6.0), enabled: true, panelVisible: false, reduceMotion: false)
    views = confettiSnapshot([agent("p1", "done"), agent("p2", "working")], at: 7.0)
    check(!trigger.shouldFire(in: views, now: seconds(7.0), enabled: true, panelVisible: false, reduceMotion: false),
          "hidden panel suppresses confetti")
    check(!trigger.shouldFire(in: views, now: seconds(7.2), enabled: true, panelVisible: true, reduceMotion: false),
          "showing the panel later does not replay a completion suppressed while hidden")

    views = confettiSnapshot([agent("p1", "done"), agent("p2", "done")], at: 9.0)
    check(!trigger.shouldFire(in: views, now: seconds(9.0), enabled: true, panelVisible: true, reduceMotion: true),
          "Reduce Motion suppresses confetti")
    check(!trigger.shouldFire(in: views, now: seconds(9.2), enabled: true, panelVisible: true, reduceMotion: false),
          "turning off Reduce Motion does not replay a suppressed burst")

    views = confettiSnapshot([agent("p1", "working"), agent("p2", "done")], at: 11.0)
    _ = trigger.shouldFire(in: views, now: seconds(11.0), enabled: false, panelVisible: true, reduceMotion: false)
    views = confettiSnapshot([agent("p1", "done"), agent("p2", "done")], at: 12.0)
    check(!trigger.shouldFire(in: views, now: seconds(12.0), enabled: false, panelVisible: true, reduceMotion: false),
          "disabled toggle suppresses confetti")
    trigger.resetSeen(from: views)
    check(!trigger.shouldFire(in: views, now: seconds(12.2), enabled: true, panelVisible: true, reduceMotion: false),
          "enabling confetti mid-session never replays an existing completion")

    _ = confettiSnapshot([agent("p1", "working")], at: 13)
    views = confettiSnapshot([agent("p1", "done")], at: 14)
    check(trigger.shouldFire(in: views, now: seconds(14), enabled: true, panelVisible: true, reduceMotion: false),
          "completion fires before a named background job starts")
    var backgroundWork = agent("p1", "done")
    backgroundWork["records"] = ["overlay/pi-background": ["state": "working"]]
    views = confettiSnapshot([backgroundWork], at: 14.1)
    check(views[0].rows[0].completionEventAt == nil, "background work temporarily hides the completion timestamp")
    check(!trigger.shouldFire(in: views, now: seconds(14.1), enabled: true, panelVisible: true, reduceMotion: false),
          "background work does not fire confetti")
    trigger.resetSeen(from: views)
    views = confettiSnapshot([agent("p1", "done")], at: 15.3)
    check(views[0].rows[0].completionEventAt == seconds(14), "ending background work restores the original completion timestamp")
    check(!trigger.shouldFire(in: views, now: seconds(15.3), enabled: true, panelVisible: true, reduceMotion: false),
          "ending background work outside cooldown does not replay the same completion, even after resetting the baseline")

    // Physics sanity: balanced dual bottom-corner cannons, finite trajectories, upward launch, fade-out.
    struct SeededRNG: RandomNumberGenerator {
        var state: UInt64 = 0x5EED_C0FF_EE12_3456
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }
    var rng = SeededRNG()
    let screenSize = CGSize(width: 1512, height: 982)
    let particles = ConfettiBurstSpec.makeParticles(in: screenSize, using: &rng)
    let leftPieces = particles.filter { $0.cannon == .bottomLeft }
    let rightPieces = particles.filter { $0.cannon == .bottomRight }
    check(leftPieces.count == ConfettiBurstSpec.particlesPerCannon && rightPieces.count == ConfettiBurstSpec.particlesPerCannon,
          "dual cannons emit balanced left and right particle counts")
    check(particles.allSatisfy { piece in
        piece.positions.count == ConfettiBurstSpec.positionSampleCount
            && piece.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite }
            && piece.duration > 1.5 && piece.duration < 4.0
            && piece.delay >= 0 && piece.delay <= 0.2
            && piece.fadeStartFraction > 0.5 && piece.fadeStartFraction < 0.95
            && piece.size.width > 0 && piece.size.height > 0
    }, "all confetti particles have finite trajectories, valid timing and positive geometry")
    check(leftPieces.allSatisfy { $0.positions.first!.x <= 25 && $0.positions[2].x > $0.positions.first!.x && $0.positions[2].y > $0.positions.first!.y },
          "bottom-left cannon shoots inward and upward")
    check(rightPieces.allSatisfy { $0.positions.first!.x >= screenSize.width - 25 && $0.positions[2].x < $0.positions.first!.x && $0.positions[2].y > $0.positions.first!.y },
          "bottom-right cannon shoots inward and upward")
    let totalDur = ConfettiBurstSpec.totalDuration(of: particles)
    check(totalDur >= 2.1 && totalDur <= 3.2, "confetti burst completes within 2.1–3.2 seconds")
    check(ConfettiBurstSpec.makeParticles(in: .zero, using: &rng).isEmpty, "degenerate display bounds emit no particles")

    // Celebration effects catalog, persistence, migration, non-repeating random picker, and all 11 scene specs.
    check(CelebrationEffect.allCases.count == 11, "all 11 celebration effects are registered")
    check(Set(CelebrationEffect.allCases.map(\.rawValue)).count == CelebrationEffect.allCases.count,
          "every celebration effect has a unique rawValue")
    check(CelebrationEffect.allCases.allSatisfy { !$0.title.isEmpty },
          "every celebration effect has a non-empty menu title")

    let legacyEnabled = try! JSONDecoder().decode(PanelState.self, from: Data("{\"confettiOnComplete\":true}".utf8))
    check(legacyEnabled.celebrationEffect == .fixed(.confetti) && legacyEnabled.confettiOnComplete,
          "legacy panel.json with confettiOnComplete=true migrates cleanly to fixed confetti")
    let corruptSelection = try! JSONDecoder().decode(
        PanelState.self,
        from: Data("{\"celebrationEffect\":\"nonexistent\",\"confettiOnComplete\":false}".utf8)
    )
    check(corruptSelection.celebrationEffect == .off, "unknown celebrationEffect string falls back safely to off")
    for removed in ["balloons", "starlightRain", "pulseRings", "meteorShower", "rainbow", "nuclearBlast", "streamers"] {
        check(CelebrationEffect(rawValue: removed) == nil, "removed effect \(removed) is no longer registered")
        let migrated = try! JSONDecoder().decode(
            PanelState.self,
            from: Data("{\"celebrationEffect\":\"\(removed)\",\"confettiOnComplete\":true}".utf8)
        )
        check(migrated.celebrationEffect == .fixed(.confetti),
              "saved removed effect \(removed) falls back cleanly to fixed confetti when enabled")
    }

    for selection in [CelebrationSelection.off, .random] + CelebrationEffect.allCases.map(CelebrationSelection.fixed) {
        var state = PanelState()
        state.celebrationEffect = selection
        let decoded = try! JSONDecoder().decode(PanelState.self, from: try! JSONEncoder().encode(state))
        check(decoded.celebrationEffect == selection && decoded.confettiOnComplete == selection.isEnabled,
              "celebrationEffect \(selection.rawValue) survives JSON round-trip")
    }

    var picker = CelebrationPicker()
    check(picker.pick(for: .off, using: &rng) == nil, "picker returns nil when off")
    check(picker.pick(for: .fixed(.fireworks), using: &rng) == .fireworks, "picker honors fixed effect")
    var randomPicks: [CelebrationEffect] = []
    for _ in 0..<40 {
        if let picked = picker.pick(for: .random, using: &rng) {
            randomPicks.append(picked)
        }
    }
    check(randomPicks.count == 40, "random picker always yields an effect")
    check(zip(randomPicks, randomPicks.dropFirst()).allSatisfy { $0 != $1 },
          "random picker never repeats the same effect twice in a row")
    check(Set(randomPicks).count >= 8, "random picker explores the celebration pool broadly")

    let mascotOrigin = CGPoint(x: 320, y: 740)
    for effect in CelebrationEffect.allCases {
        let empty = CelebrationScene.make(effect: effect, in: .zero, origin: mascotOrigin, using: &rng)
        check(empty.isEmpty && empty.totalDuration == 0, "\(effect.rawValue) emits empty scene on degenerate bounds")

        let scene = CelebrationScene.make(effect: effect, in: screenSize, origin: mascotOrigin, using: &rng)
        check(!scene.isEmpty && scene.effect == effect, "\(effect.rawValue) produces a non-empty scene")
        check(scene.totalDuration >= 1.8 && scene.totalDuration <= 4.2,
              "\(effect.rawValue) completes within 1.8–4.2 seconds (got \(scene.totalDuration))")

        switch scene {
        case .confetti:
            break
        case .fireworks(let s):
            check(s.shells.count == FireworksSpec.shellCount && s.shells.allSatisfy { shell in
                shell.sparks.count == FireworksSpec.sparksPerShell
                    && shell.sparks.allSatisfy { spark in
                        spark.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite }
                            && spark.angles.count == spark.positions.count
                            && spark.speedScales.count == spark.positions.count
                            && zip(spark.angles, spark.angles.dropFirst()).allSatisfy { abs($1 - $0) < .pi }
                    }
            }, "fireworks emits balanced shells with unwrapped spark angles and finite trajectories")
        case .bubbles(let s):
            check(s.bubbles.count == BubblesSpec.bubbleCount && s.bubbles.allSatisfy {
                $0.positions.last!.y > $0.positions.first!.y && $0.wobbleCycles > 0
            }, "bubbles rise upward across the display with organic wobble")
        case .aurora(let s):
            check(s.curtains.count == AuroraSpec.curtainCount && s.motes.count == AuroraSpec.moteCount
                  && s.curtains.allSatisfy { $0.peakOpacity > 0 && $0.peakOpacity <= 0.65 },
                  "aurora emits translucent vertical curtains and drifting motes")
        case .cyberpunkGlitch(let s):
            check(s.slices.count == CyberpunkGlitchSpec.sliceCount
                  && s.blocks.count == CyberpunkGlitchSpec.blockCount
                  && s.scanWaves.count == CyberpunkGlitchSpec.scanWaveCount
                  && s.screenFlickerSteps.first == 0.0 && s.screenFlickerSteps.last == 0.0
                  && s.slices.allSatisfy { $0.opacitySteps.first == 0.0 && $0.opacitySteps.last == 0.0 && $0.chromaticOffset > 0 }
                  && s.blocks.allSatisfy { $0.opacitySteps.first == 0.0 && $0.opacitySteps.last == 0.0 },
                  "cyberpunk glitch emits stepped screen flicker, RGB-split slices, corruption blocks and scan waves")
        case .bouncyBalls(let s):
            check(s.balls.count == BouncyBallsSpec.ballsPerSide * 2 && s.balls.allSatisfy { ball in
                !ball.bounceFractions.isEmpty
                    && ball.bounceXs.count == ball.bounceFractions.count
                    && ball.positionKeyTimes.count == ball.positions.count
                    && ball.positionKeyTimes.first == 0.0 && ball.positionKeyTimes.last == 1.0
                    && zip(ball.positionKeyTimes, ball.positionKeyTimes.dropFirst()).allSatisfy { $1 > $0 }
                    && ball.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && Double($0.y) >= ball.radius - 0.01 }
                    && zip(ball.bounceFractions, ball.bounceXs).allSatisfy { frac, bx in
                        zip(ball.positionKeyTimes, ball.positions).contains { kt, pt in
                            abs(kt - frac) < 1e-4 && abs(Double(pt.x) - bx) < 0.5 && abs(Double(pt.y) - ball.radius) < 0.01
                        }
                    }
            }, "bouncy balls bounce cleanly off the bottom edge with exact impact keyTimes and floor contact coordinates")
        case .sakuraPetals(let s):
            let dir: Double = s.flowsRight ? 1.0 : -1.0
            check(s.petals.count == SakuraPetalsSpec.petalCount && s.petals.allSatisfy {
                (Double($0.positions.last!.x - $0.positions.first!.x) * dir) > 0
                    && $0.positions.last!.y < $0.positions.first!.y
                    && $0.depth >= 0.5 && $0.depth <= 1.25
            }, "sakura petals drift diagonally downward with wind direction and depth parallax")
        case .embers(let s):
            check(s.embers.count == EmbersSpec.emberCount && s.embers.allSatisfy {
                $0.positions.count == EmbersSpec.positionSampleCount
                    && $0.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite }
                    && $0.positions.last!.y > $0.positions.first!.y
            }, "warm embers rise buoyantly upward with finite trajectories")
        case .sunlitDust(let s):
            let bokeh = s.motes.filter(\.isBokeh)
            let specks = s.motes.filter { !$0.isBokeh }
            check(bokeh.count == SunlitDustSpec.bokehCount && specks.count == SunlitDustSpec.speckCount
                  && s.motes.allSatisfy { mote in
                      let minChannel = min(mote.color.red, min(mote.color.green, mote.color.blue))
                      return mote.positions.count == SunlitDustSpec.positionSampleCount
                          && mote.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite }
                          && minChannel <= 0.55
                  },
                  "sunlit dust emits layered soft bokeh discs and fine specks with light-background contrast")
        case .autumnLeaves(let s):
            let dir: Double = s.flowsRight ? 1.0 : -1.0
            check(s.leaves.count == AutumnLeavesSpec.leafCount && s.leaves.allSatisfy {
                (Double($0.positions.last!.x - $0.positions.first!.x) * dir) > 0
                    && $0.positions.last!.y < $0.positions.first!.y
                    && $0.depth >= 0.5 && $0.depth <= 1.25
            }, "autumn leaves glide diagonally downward with aerodynamic flutter and parallax")
        case .pixelMotes(let s):
            let glyphs = Set(s.motes.map(\.glyph))
            check(s.motes.count == PixelMotesSpec.moteCount
                  && glyphs.count == PixelMoteGlyph.allCases.count
                  && s.anchor == mascotOrigin
                  && s.motes.allSatisfy { $0.positions.count == PixelMotesSpec.positionSampleCount && $0.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite } },
                  "pixel motes emit all glyph kinds anchored cleanly around mascot origin")
            let fallback = PixelMotesSpec.makeScene(in: screenSize, origin: nil, using: &rng)
            check(!fallback.isEmpty && fallback.anchor.x > 0 && fallback.anchor.y > 0,
                  "pixel motes fall back safely when no mascot origin is supplied")
        }
    }

    // RowDuration formatting and Store status-age tracking
    check(RowDuration.label(elapsed: seconds(9), status: .working) == nil, "durations under 10s stay hidden")
    check(RowDuration.label(elapsed: seconds(10), status: .working) == "10s", "10s bucket formats cleanly")
    check(RowDuration.label(elapsed: seconds(29), status: .blocked) == "20s", "sub-minute durations bucket in 10s steps")
    check(RowDuration.label(elapsed: seconds(60), status: .done) == "1m", "60s transitions to minute display")
    check(RowDuration.label(elapsed: seconds(3599), status: .working) == "59m", "sub-hour stays in minutes")
    check(RowDuration.label(elapsed: seconds(3600), status: .blocked) == "1h", "hour formatting starts at 3600s")
    check(RowDuration.label(elapsed: seconds(120), status: .idle) == nil
          && RowDuration.label(elapsed: seconds(120), status: .unknown) == nil,
          "idle and unknown rows omit duration badges")
    check(!RowDuration.isUrgent(elapsed: seconds(59), status: .blocked)
          && RowDuration.isUrgent(elapsed: seconds(60), status: .blocked)
          && !RowDuration.isUrgent(elapsed: seconds(600), status: .working),
          "only blocked rows waiting at least one minute are marked urgent")

    var ageStore = Store(sources: [.local])
    let t0 = seconds(10)
    ageStore.succeed("local", generation: ageStore.begin("local"), agents: parse([
        agent("b1", "blocked"),
        agent("w1", "working"),
        agent("d1", "done"),
    ]), now: t0)
    let v0 = ageStore.view(now: t0)
    check(v0[0].rows.allSatisfy { $0.statusDuration == nil && !$0.urgentDuration },
          "freshly observed agents start without a duration label")
    check(SectionView.priorityRow(in: v0)?.key.paneID == "b1",
          "priorityRow picks blocked ahead of done and working")
    check(SectionView.priorityRow(in: v0, matching: .done)?.key.paneID == "d1"
          && SectionView.priorityRow(in: v0, matching: .working)?.key.paneID == "w1",
          "priorityRow filters by requested status")

    // Refresh with same status preserves elapsed age; status change resets it.
    ageStore.succeed("local", generation: ageStore.begin("local"), agents: parse([
        agent("b1", "blocked"),
        agent("w1", "done"),
    ]), now: t0 + seconds(35))
    let vLater = ageStore.view(now: t0 + seconds(75))
    let bRow = vLater[0].rows.first { $0.key.paneID == "b1" }
    let wRow = vLater[0].rows.first { $0.key.paneID == "w1" }
    check(bRow?.statusDuration == "1m" && bRow?.urgentDuration == true,
          "unchanged blocked status keeps original start time and becomes urgent after 60s")
    check(wRow?.statusDuration == "40s" && wRow?.urgentDuration == false,
          "status transition resets the row's elapsed timer")
    let vStale = ageStore.view(now: t0 + seconds(100))
    check(vStale[0].stale && vStale[0].rows.allSatisfy { $0.statusDuration == nil && !$0.urgentDuration }
          && SectionView.priorityRow(in: vStale) == nil,
          "stale sections hide live durations and do not serve quick-jump targets")
    // Same-status reconnect after a stale gap resets elapsed age instead of counting unobserved downtime.
    ageStore.succeed("local", generation: ageStore.begin("local"), agents: parse([
        agent("b1", "blocked"),
    ]), now: t0 + seconds(105))
    let vRecovered = ageStore.view(now: t0 + seconds(105))
    check(vRecovered[0].rows.first?.statusDuration == nil && vRecovered[0].rows.first?.urgentDuration == false,
          "stale recovery rebaselines status age even when status matches pre-stale state")
    ageStore.wake()
    ageStore.succeed("local", generation: ageStore.begin("local"), agents: parse([
        agent("b1", "blocked"),
    ]), now: t0 + seconds(200))
    let vAfterWake = ageStore.view(now: t0 + seconds(200))
    check(vAfterWake[0].rows.first?.statusDuration == nil && vAfterWake[0].rows.first?.urgentDuration == false,
          "wake invalidation rebaselines status age instead of counting sleep duration")

    // priorityRow selects the newest pane within each priority tier (blocked > done > working).
    var prioStore = Store(sources: [.local])
    prioStore.succeed("local", generation: prioStore.begin("local"), agents: parse([
        agent("a-blk-old", "blocked"),
        agent("z-wrk-old", "working"),
    ]), now: seconds(10))
    prioStore.succeed("local", generation: prioStore.begin("local"), agents: parse([
        agent("a-blk-old", "blocked"),
        agent("z-blk-new", "blocked"),
        agent("z-wrk-old", "working"),
        agent("a-wrk-new", "working"),
    ]), now: seconds(20))
    check(SectionView.priorityRow(in: prioStore.view(now: seconds(25)))?.key.paneID == "z-blk-new",
          "priorityRow picks the newest blocked pane over an older alphabetically-first blocked pane")
    prioStore.succeed("local", generation: prioStore.begin("local"), agents: parse([
        agent("a-done-old", "done"),
        agent("z-wrk-old", "working"),
    ]), now: seconds(30))
    prioStore.succeed("local", generation: prioStore.begin("local"), agents: parse([
        agent("a-done-old", "done"),
        agent("z-done-new", "done"),
        agent("z-wrk-old", "working"),
    ]), now: seconds(40))
    check(SectionView.priorityRow(in: prioStore.view(now: seconds(45)))?.key.paneID == "z-done-new",
          "priorityRow picks the newest unread done pane when nothing is blocked")
    prioStore.succeed("local", generation: prioStore.begin("local"), agents: parse([
        agent("idle-only", "idle"),
    ]), now: seconds(50))
    check(SectionView.priorityRow(in: prioStore.view(now: seconds(55))) == nil,
          "priorityRow returns nil when only idle panes exist so Cmd-click can just activate Herdr")

    // Working recency, equal-timestamp tie-breaking, missing timestamps, and stale celebration vs newer unread transition.
    var recencyStore = Store(sources: [.local])
    recencyStore.succeed("local", generation: recencyStore.begin("local"), agents: parse([
        agent("a-wrk-old", "working"),
        agent("b-wrk-old", "working"),
    ]), now: seconds(10))
    check(SectionView.priorityRow(in: recencyStore.view(now: seconds(12)))?.key.paneID == "a-wrk-old",
          "equal timestamps preserve the first rendered row")
    recencyStore.succeed("local", generation: recencyStore.begin("local"), agents: parse([
        agent("a-wrk-old", "working"),
        agent("z-wrk-new", "working"),
    ]), now: seconds(20))
    check(SectionView.priorityRow(in: recencyStore.view(now: seconds(22)))?.key.paneID == "z-wrk-new",
          "priorityRow picks the newest working pane when nothing is blocked or done")

    // Stale completionEventAt (t10) must not lose to a pane from t30 when pane A becomes newly unread via turn at t40.
    var staleDoneStore = Store(sources: [.local])
    staleDoneStore.succeed("local", generation: staleDoneStore.begin("local"), agents: parse([
        agent("pane-a", "working", seq: 1),
        agent("pane-b", "idle", seq: 1),
    ]), now: seconds(5))
    staleDoneStore.succeed("local", generation: staleDoneStore.begin("local"), agents: parse([
        agent("pane-a", "done", seq: 1),
        agent("pane-b", "idle", seq: 1),
    ]), now: seconds(10))
    // Mark pane-a read (idle with herdr.seen = 1), keeping its older completionEventAt=10s in tracker.
    var readA = agent("pane-a", "idle", seq: 1)
    readA["labels"] = ["herdr.seen": "1"]
    var readB = agent("pane-b", "idle", seq: 1)
    readB["labels"] = ["herdr.seen": "1"]
    staleDoneStore.succeed("local", generation: staleDoneStore.begin("local"), agents: parse([readA, readB]), now: seconds(20))
    // Pane-b finishes at t30.
    var doneB = agent("pane-b", "done", seq: 2)
    doneB["labels"] = ["herdr.seen": "1"]
    staleDoneStore.succeed("local", generation: staleDoneStore.begin("local"), agents: parse([readA, doneB]), now: seconds(30))
    // Pane-a becomes unread via turn growth (idle, turn 2 > seen 1) at t40 without a new completion event.
    var unreadA = agent("pane-a", "idle", seq: 2)
    unreadA["labels"] = ["herdr.seen": "1"]
    staleDoneStore.succeed("local", generation: staleDoneStore.begin("local"), agents: parse([unreadA, doneB]), now: seconds(40))
    check(SectionView.priorityRow(in: staleDoneStore.view(now: seconds(42)))?.key.paneID == "pane-a",
          "a newly unread turn transition outranks an older done pane even if an old completionEventAt lingered")

    // Both rows are already unread; repeated snapshots must not look like a new unread turn.
    doneB["turn"] = 3
    staleDoneStore.succeed("local", generation: staleDoneStore.begin("local"), agents: parse([unreadA, doneB]), now: seconds(55))
    staleDoneStore.succeed("local", generation: staleDoneStore.begin("local"), agents: parse([unreadA, doneB]), now: seconds(56))
    let newestUnread = SectionView.priorityRow(in: staleDoneStore.view(now: seconds(56)))
    check(newestUnread?.key.paneID == "pane-b" && newestUnread?.unreadChangedAt == seconds(55)
          && newestUnread?.statusChangedAt == seconds(30),
          "new turn on an already-unread row wins without resetting its status duration")

    // Missing timestamps fall back deterministically to the first matching row.
    let syntheticSection = SectionView(id: "local", label: "Local", counts: [.done: 2], stale: false, problem: nil, rows: [
        RowView(sourceID: "local", key: AgentKey(paneID: "first"), status: .done, label: "A", place: nil, activity: nil, completionEventAt: nil),
        RowView(sourceID: "local", key: AgentKey(paneID: "second"), status: .done, label: "B", place: nil, activity: nil, completionEventAt: nil),
    ])
    check(SectionView.priorityRow(in: [syntheticSection])?.key.paneID == "first",
          "missing timestamps fall back cleanly to the first rendered row in the tier")

    // Auto-direction quadrant selection & gentle edge snapping
    let screenVis = CGRect(x: 0, y: 0, width: 1440, height: 900)
    check(PanelGeometry.automaticDirection(for: CGRect(x: 1300, y: 40, width: 112, height: 100), in: screenVis) == .topLeft,
          "bottom-right quadrant expands up and left")
    check(PanelGeometry.automaticDirection(for: CGRect(x: 40, y: 40, width: 112, height: 100), in: screenVis) == .topRight,
          "bottom-left quadrant expands up and right")
    check(PanelGeometry.automaticDirection(for: CGRect(x: 1300, y: 760, width: 112, height: 100), in: screenVis) == .bottomLeft,
          "top-right quadrant expands down and left")
    check(PanelGeometry.automaticDirection(for: CGRect(x: 40, y: 760, width: 112, height: 100), in: screenVis) == .bottomRight,
          "top-left quadrant expands down and right")

    let nearCorner = CGRect(x: 24, y: 26, width: 112, height: 100)
    let snappedCorner = PanelGeometry.snap(nearCorner, to: screenVis, margin: 16, threshold: 18)
    check(snappedCorner.origin == CGPoint(x: 16, y: 16), "drag release near margin snaps cleanly to corner margin")
    let midScreen = CGRect(x: 500, y: 400, width: 112, height: 100)
    check(PanelGeometry.snap(midScreen, to: screenVis, margin: 16, threshold: 18) == midScreen,
          "drag release away from edges is not moved by magnetic snap")

    // PanelState.autoDirection persistence & legacy default
    let legacyPanelJSON = Data("{\"visible\":true,\"direction\":\"bottomLeft\"}".utf8)
    let decodedLegacy = try JSONDecoder().decode(PanelState.self, from: legacyPanelJSON)
    check(!decodedLegacy.autoDirection && decodedLegacy.direction == .bottomLeft,
          "legacy panel.json defaults autoDirection to false")
    var autoState = PanelState()
    autoState.autoDirection = true
    let roundTrippedAuto = try JSONDecoder().decode(PanelState.self, from: JSONEncoder().encode(autoState))
    check(roundTrippedAuto.autoDirection, "autoDirection persists across JSON encode/decode")

    // PetComboTracker streak, trick trigger, cooldown, and window expiry
    var combo = PetComboTracker()
    check(combo.registerPet(at: 10.0) == PetComboResult(streak: 1, triggerTrick: false), "first pet starts streak at 1")
    check(combo.registerPet(at: 10.5) == PetComboResult(streak: 2, triggerTrick: false), "second rapid pet advances streak to 2")
    check(combo.registerPet(at: 11.0) == PetComboResult(streak: 3, triggerTrick: true), "third rapid pet triggers flip trick")
    check(combo.registerPet(at: 11.5) == PetComboResult(streak: 1, triggerTrick: false)
          && combo.registerPet(at: 12.0) == PetComboResult(streak: 2, triggerTrick: false)
          && combo.registerPet(at: 12.5) == PetComboResult(streak: 3, triggerTrick: false),
          "trick cooldown suppresses immediate repeat trick")
    check(combo.registerPet(at: 15.5) == PetComboResult(streak: 1, triggerTrick: false),
          "gap beyond combo window resets streak to 1")
    check(combo.registerPet(at: 16.0) == PetComboResult(streak: 2, triggerTrick: false)
          && combo.registerPet(at: 16.5) == PetComboResult(streak: 3, triggerTrick: true),
          "trick triggers again once cooldown has elapsed")
    check(combo.registerPet(at: .nan) == PetComboResult(streak: 1, triggerTrick: false),
          "non-finite timestamps never crash combo tracker")

    // MascotAnimation.dragFrame respects STOP and Reduce Motion
    check(MascotAnimation.dragFrame(for: .blocked, reduceMotion: false) == nil, "STOP is never replaced during drag")
    check(MascotAnimation.dragFrame(for: .sleeping, reduceMotion: true) == nil, "Reduce Motion suppresses drag pose")
    check(MascotAnimation.dragFrame(for: .sleeping, reduceMotion: false) == .sleepyPeek,
          "dragging a sleeping dog wakes it into sleepy-peek")
    check(MascotAnimation.dragFrame(for: .waitingForRead, reduceMotion: false) == .holdingBall,
          "dragging while holding ball keeps the unread ball")
    check(MascotAnimation.dragFrame(for: .working, reduceMotion: false) == .celebrating,
          "dragging a working dog shows a playful lifted pose")
}

print("\(checks - failures)/\(checks) checks passed")
exit(failures == 0 ? 0 : 1)
