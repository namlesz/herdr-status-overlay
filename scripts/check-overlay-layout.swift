import AppKit
import OverlayCore

// Compile with PanelController.swift: inspect its real layout without displaying a window.
extension Bundle {
    static var module: Bundle { Bundle(path: CommandLine.arguments[1])! }
}

@main
struct OverlayLayoutCheck {
    static func require(_ condition: Bool, _ message: String) {
        guard condition else { print("FAIL: \(message)"); exit(1) }
    }

    static func badge(in controller: PanelController) -> NSStackView? {
        Mirror(reflecting: controller).children.first { $0.label == "compactBadge" }!.value as? NSStackView
    }

    static func requireBadgeOpacity(_ percent: Int, on badge: NSStackView) {
        let expected = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : CGFloat(percent) / 100
        require(abs((badge.layer?.backgroundColor?.alpha ?? -1) - expected) < 0.001,
                "badge background uses \(percent)% unless Reduce Transparency forces it opaque")
    }

    static func main() throws {
        _ = NSApplication.shared
        let climb = AutoHideStairs.leaving
        let descent = AutoHideStairs.returning
        require(climb.duration > descent.duration, "Auto-hide climbs more slowly than it descends")
        require(climb.frameNames == [
            "stairs-climb-0", "stairs-climb-mid-0", "stairs-climb-1", "stairs-climb-2",
            "stairs-climb-mid-1", "stairs-climb-mid-2", "stairs-climb-3", "stairs-climb-mid-3",
        ], "climb interleaves all eight ascent scenes in progression order")
        require(descent.frameNames.count == 8, "descent uses eight scenes")
        for stairs in AutoHideStairs.allCases {
            let count = stairs.frameNames.count
            let sequence = (0..<count).map { stairs.frameIndex(at: (CGFloat($0) + 0.5) / CGFloat(count)) }
            require(sequence == Array(0..<count), "play all \(count) staircase scenes once in drawing order")
            require(stairs.frameIndex(at: -.infinity) == 0 && stairs.frameIndex(at: -1) == 0
                    && stairs.frameIndex(at: .nan) == 0,
                    "clamp non-positive and NaN staircase progress safely to the first scene")
            require(stairs.frameIndex(at: 1) == count - 1 && stairs.frameIndex(at: 1e30) == count - 1
                    && stairs.frameIndex(at: .infinity) == count - 1,
                    "hold the last scene at and beyond the end of the transition without trapping")
        }
        let stairFrames = try AutoHideStairs.allCases.flatMap(\.frameNames).map { name in
            guard let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Dog") else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: name + ".png"])
            }
            return try Data(contentsOf: url)
        }
        require(Set(stairFrames).count == 16, "climb (8) and descent (8) have sixteen distinct bundled drawings")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var state = PanelState()
        state.visible = false
        state.autoHide = true
        let url = directory.appendingPathComponent("panel.json")
        try JSONEncoder().encode(state).write(to: url)
        let unreadableURL = directory.appendingPathComponent("invalid-panel.json")
        let invalidState = Data("not JSON".utf8)
        try invalidState.write(to: unreadableURL)
        PanelController(stateFile: unreadableURL).restoreVisibility()
        require(try Data(contentsOf: unreadableURL) == invalidState, "startup never overwrites unreadable preferences")
        let firstLaunchURL = directory.appendingPathComponent("new-panel.json")
        PanelController(stateFile: firstLaunchURL).restoreVisibility()
        require(FileManager.default.fileExists(atPath: firstLaunchURL.path), "first launch can save new preferences")
        let futureURL = directory.appendingPathComponent("future-panel.json")
        let futureState = Data(#"{"direction":"future","visible":false,"dogScalePercent":200}"#.utf8)
        try futureState.write(to: futureURL)
        let futureController = PanelController(stateFile: futureURL)
        futureController.restoreVisibility()
        require(futureController.direction == .topLeft && !futureController.isVisibilityEnabled && futureController.dogScalePercent == 200,
                "unknown direction falls back without resetting other preferences")
        require(try Data(contentsOf: futureURL) == futureState, "startup preserves the entire file with an unsupported direction")
        let controller = PanelController(stateFile: url)
        // Keep test-only access out of the production interface.
        let children = Mirror(reflecting: controller).children
        let panel = children.first { $0.label == "panel" }!.value as! NSPanel
        let scroll = children.first { $0.label == "scroll" }!.value as! NSScrollView
        let root = panel.contentView!
        let dog = children.first { $0.label == "dog" }!.value as! NSView
        require(dog.isAccessibilityElement() && dog.accessibilityRole() == .button && dog.accessibilityPerformPress() && !panel.isKeyWindow,
                "the mascot exposes a VoiceOver pet action without making the panel key")
        func dogFrame() -> NSRect {
            root.layoutSubtreeIfNeeded()
            return panel.convertToScreen(dog.convert(dog.bounds, to: nil))
        }
        func dogFrame(of controller: PanelController) -> NSRect {
            let children = Mirror(reflecting: controller).children
            let panel = children.first { $0.label == "panel" }!.value as! NSPanel
            let root = panel.contentView!
            let dog = children.first { $0.label == "dog" }!.value as! NSView
            root.layoutSubtreeIfNeeded()
            return panel.convertToScreen(dog.convert(dog.bounds, to: nil))
        }
        var store = Store(sources: [.local])
        func rows(in view: NSView) -> [NSView] {
            (String(describing: type(of: view)) == "ClickableRow" ? [view] : []) + view.subviews.flatMap { rows(in: $0) }
        }
        func renderRows(_ values: [[String: Any]], now: UInt64 = seconds(1)) throws {
            let data = try JSONSerialization.data(withJSONObject: ["result": ["terminals": values]])
            store.succeed("local", generation: store.begin("local"), agents: try AgentListParser.parse(data), now: seconds(1))
            controller.render(store.view(now: now))
        }
        func agent(_ address: String, _ status: String, _ title: String) -> [String: Any] {
            ["address": address, "state": "live", "reported": true, "status": ["state": status], "title": title]
        }
        let hiddenChildren = Mirror(reflecting: controller).children
        require((hiddenChildren.first { $0.label == "hoverMonitors" }!.value as! [Any]).isEmpty, "hidden auto-hide installs no mouse monitors")
        require((hiddenChildren.first { $0.label == "hoverTimer" }!.value as? Timer) == nil, "hidden auto-hide has no grace timer")
        require((hiddenChildren.first { $0.label == "animationTimer" }!.value as? Timer) == nil, "hidden auto-hide has no animation timer")
        controller.setAutoHide(false)
        try renderRows([agent("one", "working", "first"), agent("two", "idle", "second")])
        let originalRows = rows(in: root)
        let originalRow = originalRows[0] as! NSStackView
        let originalLine = originalRow.arrangedSubviews[0] as! NSStackView
        let originalIcon = originalLine.arrangedSubviews[0] as! NSImageView
        let originalName = originalLine.arrangedSubviews[1] as! NSTextField
        let originalPlace = originalLine.arrangedSubviews[2] as! NSTextField
        let originalActivityLine = originalRow.arrangedSubviews[1] as! NSStackView
        let originalActivity = originalActivityLine.arrangedSubviews[1] as! NSTextField
        let card = originalRows[0].superview!
        let header = (card as! NSStackView).arrangedSubviews[0] as! NSStackView
        let toggle = header.arrangedSubviews.compactMap { $0 as? NSButton }.first!
        let entered = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                                             windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                                             trackingNumber: 0, userData: nil)!
        toggle.mouseEntered(with: entered)
        try renderRows([agent("one", "working", "changed title"), agent("two", "idle", "second")])
        require(originalRow.arrangedSubviews[0] === originalLine && originalRow.arrangedSubviews[1] === originalActivityLine
                && originalActivityLine.arrangedSubviews[1] === originalActivity && originalActivity.stringValue == "changed title",
                "activity text refresh retains row children and updates content")
        require((card as! NSStackView).arrangedSubviews[0] === header && header.arrangedSubviews.contains { $0 === toggle },
                "row-only refresh retains hovered header control")
        require(toggle.contentTintColor == .labelColor && NSCursor.current == .pointingHand,
                "hovered header keeps its highlight and hand cursor across refresh")
        let exited = NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
                                            windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                                            trackingNumber: 0, userData: nil)!
        toggle.mouseExited(with: exited)
        try renderRows([agent("one", "done", "updated"), agent("two", "idle", "second"), agent("three", "working", "third")])
        require(header.arrangedSubviews.contains { $0 === toggle }, "count changes retain header control")
        require(originalRow.arrangedSubviews[0] === originalLine && originalLine.arrangedSubviews[0] === originalIcon
                && originalLine.arrangedSubviews[1] === originalName && originalLine.arrangedSubviews[2] === originalPlace
                && originalRow.arrangedSubviews[1] === originalActivityLine && originalActivity.stringValue == "updated"
                && originalIcon.contentTintColor == .systemGreen,
                "status and text updates retain row children and update icon and activity")
        let changedRows = rows(in: root)
        require(changedRows.contains { $0 === originalRows[0] } && changedRows.contains { $0 === originalRows[1] }, "rows retain identity after updates and reorder")
        require(changedRows.contains { $0.superview === card }, "section card retains identity")
        var selected: RowView?
        controller.onSelect = { selected = $0 }
        root.layoutSubtreeIfNeeded()
        let row = originalRows[0]
        let point = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
        let click = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0,
                                       windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        row.mouseUp(with: click)
        require(selected?.activity == "updated" && selected?.status == .done, "click uses updated row payload")
        selected = nil
        require(row.isAccessibilityElement() && row.accessibilityRole() == .button
                && row.accessibilityLabel()?.contains("updated") == true && row.accessibilityPerformPress()
                && selected?.activity == "updated" && selected?.key == AgentKey(paneID: "one") && !panel.isKeyWindow,
                "agent row exposes the current payload through an accessibility press without making the panel key")
        var pi = agent("one", "idle", "Pi")
        pi["status"] = ["state": "idle", "app": "Pi"]
        pi["turn"] = 1
        pi["labels"] = ["herdr.seen": "1"]
        pi["records"] = ["overlay/pi-background": ["state": "working"]]
        try renderRows([pi])
        require(originalRow.arrangedSubviews.count == 1 && originalRow.toolTip?.contains("in progress") == true,
                "active records use the ordinary working status without a detail line")
        pi.removeValue(forKey: "records")
        try renderRows([pi])
        require(originalRow.toolTip?.contains("idle") == true, "clearing active records restores the ordinary idle row")
        try renderRows([agent("one", "done", "updated"), agent("two", "idle", "second"), agent("three", "working", "third")])
        controller.render(store.view(now: seconds(50)))
        require(rows(in: root).contains { $0 === row }, "stale transition retains row identity")
        require(row.toolTip?.contains("done") == true, "stale transition preserves row status")
        require(originalIcon.contentTintColor == .secondaryLabelColor && originalName.textColor == .secondaryLabelColor,
                "stale transition updates existing icon and label colors")
        try renderRows([agent("one", "done", "updated"), agent("two", "idle", "second"), agent("three", "working", "third")])
        require(originalRows[0].toolTip?.contains("done") == true, "updated row displays current status")
        require(originalIcon.contentTintColor == .systemGreen && originalName.textColor == .labelColor,
                "fresh transition restores existing icon and label colors")
        let panelHeightWithActivity = panel.frame.height
        originalRow.mouseEntered(with: entered)
        let rowHighlight = originalRow.layer!.sublayers!.first!
        try renderRows([agent("one", "done", "one"), agent("two", "idle", "second"), agent("three", "working", "third")])
        require(originalRow.arrangedSubviews.count == 1 && originalRow.arrangedSubviews[0] === originalLine,
                "activity equal to label removes only activity line")
        let expandedStack = card.superview as! NSStackView
        let heightWithoutActivity = min(expandedStack.fittingSize.height + dog.bounds.height + 4,
                                        panel.screen!.visibleFrame.height * 0.4).rounded(.up)
        require(panel.frame.height == max(heightWithoutActivity, 40), "removing activity resizes the panel to its content")
        root.layoutSubtreeIfNeeded()
        require(rowHighlight.frame == originalRow.bounds.insetBy(dx: -6, dy: -2),
                "hover highlight follows the shorter row after activity removal")
        try renderRows([agent("one", "done", "restored"), agent("two", "idle", "second"), agent("three", "working", "third")])
        require(originalRow.arrangedSubviews.count == 2 && originalRow.arrangedSubviews[0] === originalLine
                && ((originalRow.arrangedSubviews[1] as! NSStackView).arrangedSubviews[1] as! NSTextField).stringValue == "restored",
                "new activity adds only activity line")
        require(panel.frame.height == panelHeightWithActivity, "restoring activity restores the panel height")
        root.layoutSubtreeIfNeeded()
        require(rowHighlight.frame == originalRow.bounds.insetBy(dx: -6, dy: -2),
                "hover highlight follows the taller row after activity restoration")
        originalRow.mouseExited(with: exited)
        var renamed = agent("one", "done", "restored")
        renamed["status"] = ["state": "done", "app": "Renamed"]
        renamed["cwd"] = "/tmp/place"
        try renderRows([renamed, agent("two", "idle", "second"), agent("three", "working", "third")])
        require(originalLine.arrangedSubviews[1] === originalName && originalLine.arrangedSubviews[2] === originalPlace
                && originalName.stringValue == "Renamed" && originalPlace.stringValue == "place",
                "name and place update in their existing fields")
        root.layoutSubtreeIfNeeded()
        let updatedPoint = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
        let updatedClick = NSEvent.mouseEvent(with: .leftMouseUp, location: updatedPoint, modifierFlags: [], timestamp: 0,
                                              windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        row.mouseUp(with: updatedClick)
        require(selected?.label == "Renamed" && selected?.place == "place" && selected?.activity == "restored",
                "click uses latest renamed row payload")
        try renderRows([agent("one", "done", "updated")])
        require(rows(in: root).count == 1 && rows(in: root)[0] === originalRows[0], "row removal keeps remaining identity")
        do {
            var twoSources = Store(sources: [.local,
                SourceConfig(id: "other", label: "Other", staleAfter: seconds(45))])
            let data = try JSONSerialization.data(withJSONObject: ["result": ["terminals": [agent("shared", "working", "task")]]])
            let records = try AgentListParser.parse(data)
            for id in ["local", "other"] {
                twoSources.succeed(id, generation: twoSources.begin(id), agents: records, now: seconds(1))
            }
            let sections = twoSources.view(now: seconds(1))
            controller.render(sections)
            let stack = Mirror(reflecting: controller).children.first { $0.label == "stack" }!.value as! NSStackView
            func toggleInFirstCard() -> NSButton {
                let card = stack.arrangedSubviews[0] as! NSStackView
                let header = card.arrangedSubviews[0] as! NSStackView
                return header.arrangedSubviews.compactMap { $0 as? NSButton }.first!
            }
            let firstToggle = toggleInFirstCard()
            firstToggle.mouseEntered(with: entered)
            let otherRow = (stack.arrangedSubviews[1] as! NSStackView).arrangedSubviews.first { String(describing: type(of: $0)) == "ClickableRow" }!
            otherRow.mouseEntered(with: entered)
            controller.render(Array(sections.reversed()))
            require(NSCursor.current == .pointingHand, "removing hovered header does not reset an unchanged hovered row")
            otherRow.mouseExited(with: exited)
            let movedToggle = toggleInFirstCard()
            movedToggle.mouseEntered(with: entered)
            controller.render([sections[0]])
            require(NSCursor.current == .arrow, "removing a hovered section clears its hand cursor")
        }
        let many = (0..<40).map { agent("scroll-\($0)", "working", "before") }
        try renderRows(many)
        root.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 100))
        let scrollOrigin = scroll.contentView.bounds.origin
        var changed = many
        changed[0] = agent("scroll-0", "working", "after")
        try renderRows(changed)
        root.layoutSubtreeIfNeeded()
        require(scrollOrigin.y > 0 && scroll.contentView.bounds.origin == scrollOrigin, "data update preserves scroll position")
        if ProcessInfo.processInfo.environment["OVERLAY_CHECK_LARGE_LIST"] == "1" {
            let largeList = (0..<1024).map { agent("large-\($0)", "working", "before") }
            let setupStart = ProcessInfo.processInfo.systemUptime
            try renderRows(largeList)
            root.layoutSubtreeIfNeeded()
            let largeRows = rows(in: root)
            var largeUpdate = largeList
            largeUpdate[512] = agent("large-512", "working", "after")
            let start = ProcessInfo.processInfo.systemUptime
            try renderRows(largeUpdate)
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let refreshedRows = rows(in: root)
            require(largeRows.count == 1024 && refreshedRows.count == 1024 && zip(largeRows, refreshedRows).allSatisfy { $0 === $1 },
                    "large-list refresh preserves all row identities")
            print("Large-list 1024 rows: setup \(String(format: "%.3f", start - setupStart))s; refresh \(String(format: "%.3f", elapsed))s (informational)")
        }
        for direction in PanelDirection.allCases {
            controller.setDirection(direction)
            for style in [NSScroller.Style.legacy, .overlay] {
                scroll.scrollerStyle = style
                for count in [1, 20, 1] {
                    let agents = (0..<count).map { ["address": "p\($0)", "state": "live", "reported": true, "status": ["state": "done"]] as [String: Any] }
                    let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "result": ["terminals": agents, "machines": [], "hidden_finished": 0]])
                    store.succeed("local", generation: store.begin("local"),
                                  agents: try AgentListParser.parse(data), now: seconds(1))
                    controller.render(store.view(now: seconds(1)))
                    controller.setAutoHide(false)
                    root.layoutSubtreeIfNeeded()
                    require(scroll.hasVerticalScroller, "expanded list must still scroll")
                    controller.setAutoHide(true)
                    root.layoutSubtreeIfNeeded()
                    let visible = panel.screen!.visibleFrame
                    let points = [panel.frame.origin,
                                  NSPoint(x: visible.maxX - panel.frame.width, y: visible.minY),
                                  visible.origin, NSPoint(x: visible.midX, y: visible.midY)]
                    for point in points {
                        panel.setFrameOrigin(point)
                        controller.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: panel))
                        root.layoutSubtreeIfNeeded()
                        let counters = badge(in: controller)!
                        require(!scroll.hasVerticalScroller, "collapsed badge has no scrollbar")
                        let frame = root.convert(counters.bounds, from: counters)
                        require(root.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame),
                                "badge must fit panel after expansion, collapse and edge dragging")
                        require(counters.superview === root, "badge is attached to the panel, not the scrolling card")
                        // AppKit aligns layout to physical pixels; 32.5 pt is between pixels at 1×.
                        let halfPixel = 0.5 / panel.backingScaleFactor
                        require(abs(counters.bounds.height - 32.5) <= halfPixel,
                                "badge height is 32.5 pt to the nearest pixel (got \(counters.bounds.height), scale \(panel.backingScaleFactor))")
                        require(counters.layer?.cornerRadius == 16.25,
                                "badge corner radius is 16.25 pt (got \(counters.layer?.cornerRadius ?? -1))")
                        require(!panel.isVisible, "layout test must never display the overlay")
                    }
                }
            }
        }
        func centerMascot() {
            let visible = panel.screen!.visibleFrame
            let mascot = dogFrame()
            let origin = panel.frame.origin
            panel.setFrameOrigin(NSPoint(x: (origin.x + visible.midX - mascot.midX).rounded(),
                                         y: (origin.y + visible.midY - mascot.midY).rounded()))
            controller.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: panel))
        }
        centerMascot()
        var widths: [CGFloat] = []
        for statuses in [["working"], ["working", "blocked"], ["working", "blocked", "done"], ["working"]] {
            let agents = statuses.enumerated().map { ["address": "s\($0.offset)", "state": "live", "reported": true, "status": ["state": $0.element]] as [String: Any] }
            let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "result": ["terminals": agents, "machines": [], "hidden_finished": 0]])
            store.succeed("local", generation: store.begin("local"),
                          agents: try AgentListParser.parse(data), now: seconds(1))
            let before = dogFrame()
            controller.render(store.view(now: seconds(1)))
            let after = dogFrame()
            require(before == after, "counter changes must not move dog")
            widths.append(badge(in: controller)!.bounds.width)
        }
        require(widths[0] < widths[1] && widths[1] < widths[2] && widths[0] == widths[3],
                "badge grows and shrinks for one/two/three counters: \(widths)")
        for autoHide in [true, false] {
            controller.setAutoHide(autoHide)
            centerMascot()
            let before = dogFrame()
            for direction in PanelDirection.allCases {
                controller.setDirection(direction)
                let after = dogFrame()
                require(after == before, "direction changes keep mascot fixed away from screen edges: autoHide=\(autoHide), direction=\(direction), before=\(before), after=\(after), screen=\(panel.screen!.visibleFrame)")
                if autoHide {
                    let counters = badge(in: controller)!
                    let badgeFrame = panel.convertToScreen(counters.convert(counters.bounds, to: nil))
                    let dog = dogFrame()
                    require(direction.extendsLeft ? badgeFrame.midX < dog.midX : badgeFrame.midX > dog.midX,
                            "badge follows the selected horizontal side: \(direction)")
                    let verticalOffset = direction.extendsUp ? badgeFrame.maxY - dog.maxY : badgeFrame.minY - dog.minY
                    require(abs(verticalOffset) < 0.5, "badge aligns with the selected corner: \(direction)")
                    let gap = direction.extendsLeft ? dog.minX - badgeFrame.maxX : badgeFrame.minX - dog.maxX
                    require(abs(gap - 6) < 0.5, "badge stays outside the entire animation, with a 6 pt gap")
                }
                controller.saveState()
                let restored = PanelController(stateFile: url)
                restored.render(store.view(now: seconds(1)))
                let restoredPanel = Mirror(reflecting: restored).children.first { $0.label == "panel" }!.value as! NSPanel
                require(restoredPanel.frame == panel.frame, "direction and placement survive restart: autoHide=\(autoHide), direction=\(direction), original=\(panel.frame), restored=\(restoredPanel.frame)")
                if !autoHide {
                    for _ in 0..<2 {
                        controller.perform(NSSelectorFromString("toggleMinimized"))
                        require(dogFrame() == before, "manual minimize and expand keep mascot fixed")
                        controller.saveState()
                        let compactRestored = PanelController(stateFile: url)
                        compactRestored.render(store.view(now: seconds(1)))
                        let compactPanel = Mirror(reflecting: compactRestored).children.first { $0.label == "panel" }!.value as! NSPanel
                        require(compactPanel.frame == panel.frame, "manual modes restore the same mascot position")
                    }
                }
            }
        }
        controller.setAutoHide(true)
        for direction in PanelDirection.allCases {
            controller.setDirection(direction)
            centerMascot()
            let before = dogFrame()
            for status in ["idle", "working", "idle"] {
                let data = try JSONSerialization.data(withJSONObject: [
                    "jsonrpc": "2.0", "id": 1, "result": ["terminals": [["address": "quiet", "state": "live", "reported": true, "status": ["state": status]]], "machines": [], "hidden_finished": 0]
                ])
                store.succeed("local", generation: store.begin("local"),
                              agents: try AgentListParser.parse(data), now: seconds(1))
                controller.render(store.view(now: seconds(1)))
                require(dogFrame() == before, "hiding and restoring badge keeps mascot fixed")
                require((badge(in: controller) == nil) == (status == "idle"),
                        "idle-only auto-hide shows just dog; active counters restore badge")
                if let workBadge = badge(in: controller) {
                    let workspace = NSWorkspace.shared
                    requireBadgeOpacity(64, on: workBadge)
                    let counters = workBadge.arrangedSubviews.first as? NSStackView
                    let pair = counters?.arrangedSubviews.first as? NSStackView
                    let arc = pair?.arrangedSubviews.first?.layer?.sublayers?.first as? CAShapeLayer
                    require(arc?.path != nil && (arc?.animation(forKey: "spin") != nil) == !workspace.accessibilityDisplayShouldReduceMotion,
                            "working badge shows a spinner that respects Reduce Motion")
                }
                require(!panel.isVisible, "idle layout checks never display a window")
            }
            controller.render(store.view(now: seconds(50)))
            root.layoutSubtreeIfNeeded()
            require(badge(in: controller) != nil, "stale data stays distinguishable from no active agents")
        }
        // Row-only changes must keep compact views alive, but still reach the expanded list and mascot.
        let now = MonotonicClock.now()
        var compactStore = Store(sources: [.local])
        func renderCompact(title: String, status: String = "done", publish: Bool = true) throws {
            let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "result": ["terminals": [
                ["address": "busy", "state": "live", "reported": true, "status": ["state": "working"], "title": title],
                ["address": "finished", "state": "live", "reported": true, "status": ["state": status]]
            ], "machines": [], "hidden_finished": 0]])
            compactStore.succeed("local", generation: compactStore.begin("local"),
                                 agents: try AgentListParser.parse(data), now: now)
            if publish { controller.render(compactStore.view(now: now)) }
        }
        func containsText(_ text: String, in view: NSView) -> Bool {
            (view as? NSTextField)?.stringValue == text || view.subviews.contains { containsText(text, in: $0) }
        }
        var backgroundPi = agent("quiet", "idle", "Pi")
        backgroundPi["records"] = ["overlay/pi-background": ["state": "working"], "another": ["state": "working"]]
        try renderRows([backgroundPi])
        let workBadge = badge(in: controller)
        require(workBadge?.toolTip == "1 in progress", "two active records use one ordinary working counter")
        backgroundPi.removeValue(forKey: "records")
        try renderRows([backgroundPi])
        require(badge(in: controller) == nil, "clearing active records leaves just the mascot")
        func textValues(in view: NSView) -> [String] {
            let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
            return own + view.subviews.flatMap(textValues)
        }
        func cardWidth() -> CGFloat? {
            root.layoutSubtreeIfNeeded()
            let stack = scroll.documentView?.subviews.compactMap { $0 as? NSStackView }.first
            return stack?.arrangedSubviews.first?.frame.width
        }
        try renderCompact(title: "Before")
        let unchangedBadge = badge(in: controller)!
        for opacity in [0, 100, 37] {
            controller.setBadgeOpacityPercent(opacity)
            require(badge(in: controller) === unchangedBadge && unchangedBadge.alphaValue == 1,
                    "opacity changes only the badge background without rebuilding or dimming the counters")
            requireBadgeOpacity(opacity, on: unchangedBadge)
        }
        controller.setBadgeOpacityPercent(101)
        require(controller.badgeOpacityPercent == 37, "out-of-range badge opacity leaves the preference unchanged")
        unchangedBadge.layer?.backgroundColor = NSColor.clear.cgColor
        let counters = unchangedBadge.arrangedSubviews.first as? NSStackView
        let workingPair = counters?.arrangedSubviews.first as? NSStackView
        let spinner = workingPair?.arrangedSubviews.first?.layer?.sublayers?.first as? CAShapeLayer
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            spinner?.add(CABasicAnimation(keyPath: "transform.rotation.z"), forKey: "spin")
        } else {
            spinner?.removeAnimation(forKey: "spin")
        }
        controller.perform(NSSelectorFromString("accessibilityDisplayChanged"))
        require(badge(in: controller) === unchangedBadge, "display options update the existing badge")
        requireBadgeOpacity(37, on: unchangedBadge)
        require(spinner?.path != nil && (spinner?.animation(forKey: "spin") != nil) == !reduceMotion,
                "display options update the existing spinner for Reduce Motion")
        let restoredOpacity = PanelController(stateFile: url)
        restoredOpacity.render(compactStore.view(now: now))
        require(restoredOpacity.badgeOpacityPercent == 37, "badge opacity survives reload even with Reduce Transparency")
        requireBadgeOpacity(37, on: badge(in: restoredOpacity)!)
        try renderCompact(title: "Latest activity")
        require(badge(in: controller) === unchangedBadge, "title-only changes must not rebuild the badge")
        try renderCompact(title: "Latest activity", status: "working", publish: false)
        try renderCompact(title: "Latest activity")
        require(badge(in: controller) === unchangedBadge, "new completion with equal counters keeps the badge")
        let mood = Mirror(reflecting: controller).children.first { $0.label == "mood" }!.value as! MascotMood?
        require(mood == .celebrating, "equal counters must still deliver new completion events to the mascot")
        controller.setAutoHide(false)
        require(containsText("Latest activity", in: root), "expansion must show the latest cached row data")
        root.layoutSubtreeIfNeeded()
        let listCenter = NSPoint(x: scroll.bounds.midX, y: scroll.bounds.midY)
        let dogCenter = NSPoint(x: dog.bounds.midX, y: dog.bounds.midY)
        require(controller.expandedListContains(scroll.convert(listCenter, to: nil)), "the expanded list is a hover target")
        require(!controller.expandedListContains(dog.convert(dogCenter, to: nil)), "the mascot is not a list hover target")
        controller.perform(NSSelectorFromString("toggleMinimized"))
        root.layoutSubtreeIfNeeded()
        let compactCenter = NSPoint(x: scroll.bounds.midX, y: scroll.bounds.midY)
        require(!controller.expandedListContains(scroll.convert(compactCenter, to: nil)), "the compact summary is not a list hover target")
        let compactCard = scroll.documentView!.subviews[0].subviews[0]
        try renderCompact(title: "Manual latest activity")
        require(scroll.documentView!.subviews[0].subviews[0] === compactCard,
                "manual compact mode also preserves its content for row-only changes")
        controller.perform(NSSelectorFromString("toggleMinimized"))
        require(containsText("Manual latest activity", in: root), "manual expansion uses latest row data")
        controller.setAutoHide(true)
        controller.render(compactStore.view(now: now + seconds(7)))
        require(badge(in: controller) !== unchangedBadge, "freshness changes must rebuild compact content")
        require(!panel.isVisible, "optimization checks never display a window")
        let timers = Mirror(reflecting: controller).children
        require(timers.first { $0.label == "animationTimer" }!.value as! Timer? == nil,
                "hidden panel must not run an animation or hover timer")
        require(timers.first { $0.label == "celebrationTimer" }!.value as! Timer? == nil,
                "hidden panel must not schedule celebration expiry")
        let scaleScreen = panel.screen!.visibleFrame
        func dogAnchor(_ frame: NSRect, _ direction: PanelDirection) -> NSPoint {
            NSPoint(x: direction.extendsLeft ? frame.maxX : frame.minX,
                    y: direction.extendsUp ? frame.minY : frame.maxY)
        }
        for autoHide in [true, false] {
            controller.setAutoHide(autoHide)
            for minimized in (autoHide ? [false] : [false, true]) {
                let savedState = Mirror(reflecting: controller).children.first { $0.label == "state" }!.value as! PanelState
                if !autoHide && savedState.minimized != minimized {
                    controller.perform(NSSelectorFromString("toggleMinimized"))
                }
                controller.setDogScalePercent(100)
                controller.render(compactStore.view(now: now + seconds(7)))
                for direction in PanelDirection.allCases {
                    controller.setDirection(direction)
                    panel.setFrameOrigin(NSPoint(x: scaleScreen.midX - panel.frame.width / 2,
                                                 y: scaleScreen.midY - panel.frame.height / 2))
                    controller.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: panel))
                    let anchor = dogAnchor(dogFrame(), direction)
                    let originalTexts = textValues(in: root)
                    let originalCardWidth = cardWidth()
                    let originalBadgeWidth = autoHide ? badge(in: controller)?.bounds.width : nil
                    for scale in [50, 100, 150, 200, 300] {
                        controller.setDogScalePercent(scale)
                        let frame = dogFrame()
                        let expectedSide = PanelGeometry.mascotSide(baseSide: 96, scalePercent: scale,
                                                                    in: scaleScreen)
                        require(abs(frame.width - expectedSide) < 0.5 && abs(frame.height - expectedSide) < 0.5,
                                "dog scene uses the selected scale, bounded by available screen space: \(scale)%")
                        let afterAnchor = dogAnchor(frame, direction)
                        require(abs(afterAnchor.x - anchor.x) < 0.5 && abs(afterAnchor.y - anchor.y) < 0.5,
                                "dog scale preserves its anchor in \(direction)")
                        require(textValues(in: root) == originalTexts,
                                "dog scaling leaves badge, text and card labels unchanged")
                        require(cardWidth() == originalCardWidth,
                                "dog scaling does not resize cards")
                        if let originalBadgeWidth {
                            require(abs((badge(in: controller)?.bounds.width ?? -1) - originalBadgeWidth) < 0.5,
                                    "dog scaling does not resize the counter badge")
                        }
                        if scale == 300 {
                            if !autoHide && !minimized {
                                require(scroll.contentView.bounds.height >= 80,
                                        "expanded list keeps an 80 pt scroll viewport at 300 percent")
                            }
                            if autoHide, let counters = badge(in: controller) {
                                let badgeFrame = counters.convert(counters.bounds, to: root)
                                require(root.bounds.insetBy(dx: -0.5, dy: -0.5).contains(badgeFrame),
                                        "compact counters stay visible beside the 300 percent dog")
                            }
                        }
                    }
                    controller.setDogScalePercent(100)
                }
                controller.setDogScalePercent(200)
                controller.saveState()
                let originalDog = dogFrame()
                let restored = PanelController(stateFile: url)
                restored.render(compactStore.view(now: now + seconds(7)))
                let restoredPanel = Mirror(reflecting: restored).children.first { $0.label == "panel" }!.value as! NSPanel
                let restoredDog = dogFrame(of: restored)
                require(restored.dogScalePercent == 200 && abs(restoredDog.width - originalDog.width) < 0.5,
                        "custom scale and dog size survive restart: autoHide=\(autoHide), minimized=\(minimized)")
                require(abs(restoredPanel.frame.minX - panel.frame.minX) < 0.5
                        && abs(restoredPanel.frame.minY - panel.frame.minY) < 0.5,
                        "scaled dog panel placement survives restart")
            }
        }
        controller.setDogScalePercent(301)
        require(controller.dogScalePercent == 200, "out-of-range programmatic scale leaves preference unchanged")
        controller.setDogScalePercent(100)

        // Confetti overlay window checks: click-through, transparent, non-activating, never displayed while hidden.
        let confettiOverlay = Mirror(reflecting: controller).children.first { $0.label == "confetti" }!.value as! ConfettiOverlay
        let confettiPanel = Mirror(reflecting: confettiOverlay).children.first { $0.label == "panel" }!.value as! NSPanel
        require(confettiPanel.ignoresMouseEvents, "confetti panel is strictly click-through")
        require(confettiPanel.styleMask.contains(.borderless) && confettiPanel.styleMask.contains(.nonactivatingPanel),
                "confetti panel is borderless and non-activating")
        require(!confettiPanel.isOpaque && confettiPanel.backgroundColor == .clear && !confettiPanel.hasShadow,
                "confetti panel is fully transparent without a drop shadow")
        require(confettiPanel.level == .statusBar, "confetti panel floats above normal windows and overlay cards")
        require(confettiPanel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]),
                "confetti panel spans full-screen spaces without entering window cycling")
        require(!confettiPanel.isVisible && !confettiPanel.isKeyWindow, "confetti panel stays hidden at rest")
        require(!controller.isConfettiOnCompleteEnabled, "confetti starts disabled by default")
        controller.setConfettiOnComplete(true, preview: false)
        require(controller.isConfettiOnCompleteEnabled && !confettiPanel.isVisible,
                "enabling confetti programmatically without preview persists preference without showing a window")
        try renderRows([agent("confetti-agent", "working", "working")])
        try renderRows([agent("confetti-agent", "done", "finished")])
        require(!confettiPanel.isVisible, "hidden overlay panel suppresses confetti on agent completion")
        let restoredConfetti = PanelController(stateFile: url)
        require(restoredConfetti.isConfettiOnCompleteEnabled && restoredConfetti.celebrationEffect == .random,
                "confetti preference survives restart as random celebration pool")
        controller.setCelebrationEffect(.fixed(.fireworks), preview: false)
        let restoredFixed = PanelController(stateFile: url)
        require(restoredFixed.celebrationEffect == .fixed(.fireworks) && !confettiPanel.isVisible,
                "fixed celebration effect persists across restart without showing a window")
        func validateKeyframes(in animation: CAAnimation, effect: CelebrationEffect) {
            if let group = animation as? CAAnimationGroup {
                for child in group.animations ?? [] {
                    validateKeyframes(in: child, effect: effect)
                }
            } else if let kf = animation as? CAKeyframeAnimation, let values = kf.values, let keyTimes = kf.keyTimes {
                let times = keyTimes.map(\.doubleValue)
                if kf.calculationMode == .discrete {
                    require(times.count == values.count + 1 && times.first == 0.0 && times.last == 1.0
                            && zip(times, times.dropFirst()).allSatisfy { $1 > $0 },
                            "\(effect.rawValue) discrete keyframe animation uses N+1 strictly increasing boundaries")
                } else {
                    require(times.count == values.count && times.first == 0.0 && times.last == 1.0
                            && zip(times, times.dropFirst()).allSatisfy { $1 >= $0 },
                            "\(effect.rawValue) keyframe animation uses N monotonic keyTimes in [0, 1]")
                }
            }
        }
        for effect in CelebrationEffect.allCases {
            let scene = CelebrationScene.make(effect: effect, in: CGSize(width: 1440, height: 900), origin: CGPoint(x: 400, y: 600))
            let layers = confettiOverlay.buildLayers(for: scene, baseTime: 0)
            require(!layers.isEmpty && layers.allSatisfy { ($0.animationKeys() ?? []).isEmpty == false },
                    "\(effect.rawValue) builds animated CoreAnimation layers without displaying a window")
            for layer in layers {
                for key in layer.animationKeys() ?? [] {
                    if let anim = layer.animation(forKey: key) {
                        validateKeyframes(in: anim, effect: effect)
                    }
                }
            }
            if case .bubbles(let bubblesScene) = scene {
                let rings = layers.filter { $0.animation(forKey: "bubblePop") != nil }
                let droplets = layers.filter { $0.animation(forKey: "bubbleDroplet") != nil }
                require(rings.count == bubblesScene.bubbles.count && droplets.count == bubblesScene.bubbles.count * 5,
                        "bubbles emit one pop ring and five droplets per bubble")
                for (index, (bubble, ring)) in zip(bubblesScene.bubbles, rings).enumerated() {
                    let expectedTime = bubble.delay + bubble.duration
                    let ringBegin = ring.animation(forKey: "bubblePop")?.beginTime ?? -1
                    require(abs(ringBegin - expectedTime) < 1e-4 && ring.position == bubble.positions.last,
                            "bubble pop ring aligns in both time and position with the bubble's final point")
                    let groupDroplets = droplets[(index * 5)..<(index * 5 + 5)]
                    require(groupDroplets.allSatisfy { drop in
                        let dropBegin = drop.animation(forKey: "bubbleDroplet")?.beginTime ?? -1
                        let dist = hypot(drop.position.x - ring.position.x, drop.position.y - ring.position.y)
                        return abs(dropBegin - expectedTime) < 1e-4 && abs(dist - bubble.diameter * 0.48) < 1.0
                    }, "bubble pop droplets start at the exact pop time around the bubble perimeter")
                }
            }
        }
        controller.setCelebrationEffect(.off, preview: false)
        require(controller.celebrationEffect == .off && !controller.isConfettiOnCompleteEnabled,
                "setting celebration effect to off disables completion effects")

        // Duration badge, blocked accent, focus-in-flight feedback, and preserved highlight layer ordering.
        controller.setAutoHide(false)
        let currentState = Mirror(reflecting: controller).children.first { $0.label == "state" }!.value as! PanelState
        if currentState.minimized { controller.perform(NSSelectorFromString("toggleMinimized")) }
        controller.setDirection(.topLeft)
        var uiStore = Store(sources: [.local])
        let baseT = seconds(100)
        func renderUI(_ values: [[String: Any]], at now: UInt64, updateAt: UInt64? = nil) throws {
            let data = try JSONSerialization.data(withJSONObject: ["result": ["terminals": values]])
            uiStore.succeed("local", generation: uiStore.begin("local"),
                            agents: try AgentListParser.parse(data), now: updateAt ?? now)
            controller.render(uiStore.view(now: now))
        }
        try renderUI([agent("blk", "blocked", "needs input"), agent("wrk", "working", "building"), agent("dun", "done", "ready")],
                     at: baseT)
        uiStore.heartbeat("local", now: baseT + seconds(30))
        try renderUI([agent("blk", "blocked", "needs input"), agent("wrk", "working", "building"), agent("dun", "done", "ready")],
                     at: baseT + seconds(75), updateAt: baseT + seconds(60))
        root.layoutSubtreeIfNeeded()
        let activeRows = rows(in: root)
        require(activeRows.count == 3, "three active rows rendered")
        let blockedRow = activeRows[0] as! NSStackView
        let blockedLine = blockedRow.arrangedSubviews[0] as! NSStackView
        let blockedDuration = blockedLine.arrangedSubviews[4] as! NSTextField
        require(!blockedDuration.isHidden && blockedDuration.stringValue == "1m" && blockedDuration.textColor == .systemYellow,
                "blocked row waiting over a minute shows an amber 1m duration badge")
        blockedRow.mouseEntered(with: entered)
        require(blockedRow.layer?.sublayers?.first?.frame == blockedRow.bounds.insetBy(dx: -6, dy: -2),
                "blocked row keeps hover highlight at sublayer index 0")
        controller.setFocusing(AgentKey(paneID: "blk"))
        controller.flashFocusFailure(for: AgentKey(paneID: "blk"))
        controller.setFocusing(nil)
        blockedRow.mouseExited(with: exited)

        // Universal Command-click anywhere on the overlay jumps by priority (blocked > done > working > activate Herdr),
        // while plain clicks never hijack into quick-jump.
        var quickJumpCalled = 0
        var quickJumpRow: RowView?
        controller.onQuickJump = { row in
            quickJumpCalled += 1
            quickJumpRow = row
        }
        var rowSelected: RowView?
        controller.onSelect = { rowSelected = $0 }
        let dogLoc = dog.convert(NSPoint(x: dog.bounds.midX, y: dog.bounds.midY), to: nil)
        let plainDogDown = NSEvent.mouseEvent(with: .leftMouseDown, location: dogLoc,
                                              modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                              eventNumber: 0, clickCount: 1, pressure: 0)!
        let plainDogUp = NSEvent.mouseEvent(with: .leftMouseUp, location: dogLoc,
                                            modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                            eventNumber: 0, clickCount: 1, pressure: 0)!
        dog.mouseDown(with: plainDogDown)
        dog.mouseUp(with: plainDogUp)
        require(quickJumpCalled == 0 && rowSelected == nil,
                "plain click on STOP mascot does not trigger quick-jump")
        require(dog.accessibilityLabel() == "Pet status dog" && dog.accessibilityPerformPress() && quickJumpCalled == 0,
                "VoiceOver press on mascot remains the pet action")

        // Command-click via panel.sendEvent (works across dog, cards, headers, and background).
        func sendCmdClick(at location: NSPoint) {
            let down = NSEvent.mouseEvent(with: .leftMouseDown, location: location,
                                          modifierFlags: [.command], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                          eventNumber: 0, clickCount: 1, pressure: 0)!
            let up = NSEvent.mouseEvent(with: .leftMouseUp, location: location,
                                        modifierFlags: [.command], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                        eventNumber: 0, clickCount: 1, pressure: 0)!
            panel.sendEvent(down)
            panel.sendEvent(up)
        }
        sendCmdClick(at: NSPoint(x: root.bounds.midX, y: root.bounds.midY))
        require(quickJumpCalled == 1 && quickJumpRow?.key.paneID == "blk",
                "Command-click on the overlay jumps to the highest-priority blocked agent")

        // Command-drag beyond click slop cancels quick-jump while swallowing the paired release.
        let dragStart = NSPoint(x: root.bounds.midX, y: root.bounds.midY)
        let dragMoved = NSPoint(x: dragStart.x + 20, y: dragStart.y)
        panel.sendEvent(NSEvent.mouseEvent(with: .leftMouseDown, location: dragStart, modifierFlags: [.command],
                                           timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: 1, pressure: 0)!)
        panel.sendEvent(NSEvent.mouseEvent(with: .leftMouseDragged, location: dragMoved, modifierFlags: [.command],
                                           timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: 1, pressure: 0)!)
        panel.sendEvent(NSEvent.mouseEvent(with: .leftMouseUp, location: dragMoved, modifierFlags: [.command],
                                           timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: 1, pressure: 0)!)
        require(quickJumpCalled == 1 && rowSelected == nil,
                "Command-drag beyond click slop cancels quick-jump without leaking a click to rows")

        // Pressing Command only on release does not trigger quick-jump on DogView (press-time rule).
        let releaseCmdUp = NSEvent.mouseEvent(with: .leftMouseUp, location: dogLoc,
                                              modifierFlags: [.command], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                              eventNumber: 0, clickCount: 1, pressure: 0)!
        dog.mouseDown(with: plainDogDown)
        dog.mouseUp(with: releaseCmdUp)
        require(quickJumpCalled == 1, "Command pressed only on release does not hijack a plain pet click")

        // VoiceOver custom action provides accessible priority-jump without making the panel key.
        let customActions = dog.accessibilityCustomActions() ?? []
        let jumpAction = customActions.first { $0.name == "Open priority agent in Herdr" }
        require(jumpAction != nil && jumpAction?.handler?() == true && quickJumpCalled == 2
                && quickJumpRow?.key.paneID == "blk" && !panel.isKeyWindow,
                "VoiceOver exposes a named custom action for priority jump without activating the panel")

        controller.setAutoHide(true)
        try renderUI([agent("dun", "done", "ready"), agent("wrk", "working", "building")], at: baseT + seconds(100))
        root.layoutSubtreeIfNeeded()
        sendCmdClick(at: dog.convert(NSPoint(x: dog.bounds.midX, y: dog.bounds.midY), to: nil))
        require(quickJumpCalled == 3 && quickJumpRow?.key.paneID == "dun",
                "Command-click jumps to unread done agent ahead of working when nothing is blocked")

        try renderUI([agent("idl", "idle", "quiet")], at: baseT + seconds(110))
        root.layoutSubtreeIfNeeded()
        sendCmdClick(at: dog.convert(NSPoint(x: dog.bounds.midX, y: dog.bounds.midY), to: nil))
        require(quickJumpCalled == 4 && quickJumpRow == nil,
                "Command-click when idle still invokes quick-jump with nil row to activate Herdr")

        // Restore an active agent so compact badge exists for context menu and drag checks below.
        try renderUI([agent("dun", "done", "ready")], at: baseT + seconds(115))
        root.layoutSubtreeIfNeeded()

        // Right-click context menu provider reaches dog, compact badge, and rows.
        let stubMenu = NSMenu(title: "Context")
        controller.contextMenuProvider = { stubMenu }
        let rightClick = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        require(dog.menu(for: rightClick) === stubMenu && badge(in: controller)?.menu(for: rightClick) === stubMenu,
                "dog and compact badge expose the shared right-click context menu")

        // Auto-direction follows screen quadrants on move and persists across restart.
        let autoVisible = panel.screen!.visibleFrame
        controller.setAutoDirection(true)
        require(controller.isAutoDirectionEnabled, "auto-direction enables cleanly")
        panel.setFrameOrigin(NSPoint(x: autoVisible.minX + 20, y: autoVisible.maxY - panel.frame.height - 20))
        controller.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: panel))
        require(controller.direction == .bottomRight, "moving mascot to top-left switches auto-direction to bottomRight")
        panel.setFrameOrigin(NSPoint(x: autoVisible.maxX - panel.frame.width - 20, y: autoVisible.minY + 20))
        controller.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: panel))
        require(controller.direction == .topLeft, "moving mascot to bottom-right switches auto-direction to topLeft")
        let restoredAuto = PanelController(stateFile: url)
        require(restoredAuto.isAutoDirectionEnabled && restoredAuto.direction == .topLeft,
                "auto-direction preference survives restart")
        // Drag lifecycle: dragging holds drag state across windowDidMove and snaps + updates direction on drag end.
        controller.perform(NSSelectorFromString("handleDogDragBegin"))
        let midDragFlag = Mirror(reflecting: controller).children.first { $0.label == "isDraggingDog" }!.value as! Bool
        require(midDragFlag, "drag begin marks mascot as actively dragging")
        let nearTopLeft = NSPoint(x: autoVisible.minX + 24 - (panel.frame.width - (dog.bounds.width + 16)),
                                  y: autoVisible.maxY - panel.frame.height - 24)
        panel.setFrameOrigin(nearTopLeft)
        controller.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: panel))
        let stillDragging = Mirror(reflecting: controller).children.first { $0.label == "isDraggingDog" }!.value as! Bool
        require(stillDragging && controller.direction == .topLeft,
                "active drag defers auto-direction flip and edge snap until release")
        controller.perform(NSSelectorFromString("handleDogDragEnd"))
        let afterDragFlag = Mirror(reflecting: controller).children.first { $0.label == "isDraggingDog" }!.value as! Bool
        let remainingDragMonitors = Mirror(reflecting: controller).children.first { $0.label == "dragEndMonitors" }!.value as! [Any]
        require(!afterDragFlag && remainingDragMonitors.isEmpty && controller.direction == .bottomRight,
                "drag release clears drag monitors, ends drag pose, and applies auto-direction")
        let snappedDog = dogFrame()
        require(abs((snappedDog.minX - 8) - (autoVisible.minX + 16)) < 1.5
                && abs((snappedDog.maxY + 2) - (autoVisible.maxY - 16)) < 1.5,
                "drag release near corner margin snaps mascot cleanly to screen margin")
        controller.setDirection(.topRight)
        require(!controller.isAutoDirectionEnabled && controller.direction == .topRight,
                "selecting an explicit direction turns auto-direction off")

        // Scroll overflow fade shows bottom/top gradients only when list overflows.
        controller.setAutoHide(false)
        let overflowRows = (0..<35).map { agent("ov-\($0)", "working", "item") }
        try renderUI(overflowRows, at: baseT + seconds(105))
        root.layoutSubtreeIfNeeded()
        let scrollOverflow = Mirror(reflecting: controller).children.first { $0.label == "scrollOverflow" }!.value as! NSView
        let overflowLayers = scrollOverflow.layer!.sublayers!
        require(overflowLayers[0].opacity == 0 && overflowLayers[1].opacity == 1,
                "overflowing list at top shows only the bottom scroll fade")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 60))
        controller.perform(NSSelectorFromString("scrollBoundsChanged"))
        require(overflowLayers[0].opacity == 1 && overflowLayers[1].opacity == 1,
                "mid-scroll list shows both top and bottom scroll fades")

        // Merge Request badge and expanded card rendering + dismissal callback.
        let mrItems = [
            MergeRequestAttention(id: "42!142", iid: 142, repo: "payments-api",
                                  reasons: [.comment], detail: "Jan", updatedAt: "2026-12-11T10:00:00Z"),
            MergeRequestAttention(id: "42!151", iid: 151, repo: "web-app",
                                  reasons: [.readyToMerge], detail: nil, updatedAt: "2026-12-11T10:05:00Z")
        ]
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        controller.mrPasteboard = pasteboard
        let mrLink = "https://git.test/team/payments-api/-/merge_requests/142"
        controller.mrLinkForItem = { $0 == mrItems[0] ? mrLink : nil }
        var dismissedID: String?
        var dismissedFP: String?
        controller.onDismissMR = { id, fp in
            dismissedID = id
            dismissedFP = fp
        }
        try renderUI([agent("idl", "idle", "quiet")], at: baseT + seconds(120))
        controller.setAutoHide(true)
        controller.renderMergeRequests(MergeRequestSnapshot(state: .ok, items: mrItems, lastCheckedAt: baseT))
        root.layoutSubtreeIfNeeded()
        let mrBadge = badge(in: controller)
        require(mrBadge != nil && mrBadge?.toolTip?.contains("2 MRs need attention") == true,
                "auto-hide compact badge renders MR counter even when coding agents are idle")

        controller.setAutoHide(false)
        root.layoutSubtreeIfNeeded()
        let mrCard = Mirror(reflecting: controller).children.first { $0.label == "mrCard" }!.value as? NSStackView
        require(mrCard != nil, "expanded panel shows Merge Requests card when MRs need attention")
        let mrRows = rows(in: mrCard!)
        require(mrRows.count == 2, "Merge Requests card renders one row per MR")
        let firstMRRow = mrRows[0] as! NSStackView

        // Advancing lastCheckedAt with identical MR items must not rebuild/replace expanded rows.
        controller.renderMergeRequests(MergeRequestSnapshot(state: .ok, items: mrItems, lastCheckedAt: baseT + seconds(90)))
        let mrCardAfterTick = Mirror(reflecting: controller).children.first { $0.label == "mrCard" }!.value as? NSStackView
        require(mrCardAfterTick === mrCard,
                "unchanged MR poll in expanded mode preserves existing MR card and rows without rebuilding")

        require(firstMRRow.accessibilityLabel()?.contains("!142") == true
                && firstMRRow.accessibilityLabel()?.contains("payments-api") == true
                && firstMRRow.accessibilityLabel()?.contains("comment (Jan)") == true,
                "MR row shows MR number, repo name, and concise action")
        let mrLoc = firstMRRow.convert(NSPoint(x: firstMRRow.bounds.midX, y: firstMRRow.bounds.midY), to: nil)
        let jumpsBeforeMR = quickJumpCalled
        sendCmdClick(at: mrLoc)
        require(pasteboard.string(forType: .string) == mrLink && dismissedID == nil && quickJumpCalled == jumpsBeforeMR,
                "Command-click copies the MR URL without dismissing or jumping to Herdr")
        let legacyRow = mrRows[1] as! NSStackView
        let legacyLoc = legacyRow.convert(NSPoint(x: legacyRow.bounds.midX, y: legacyRow.bounds.midY), to: nil)
        sendCmdClick(at: legacyLoc)
        require(quickJumpCalled == jumpsBeforeMR + 1 && dismissedID == nil &&
                legacyRow.toolTip?.contains("⌘") == false && pasteboard.string(forType: .string) == mrLink,
                "rows without a validated link retain Quick Jump and leave the clipboard untouched")
        let mrClickDown = NSEvent.mouseEvent(with: .leftMouseDown, location: mrLoc, modifierFlags: [],
                                             timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                             eventNumber: 0, clickCount: 1, pressure: 0)!
        let mrClickUp = NSEvent.mouseEvent(with: .leftMouseUp, location: mrLoc, modifierFlags: [],
                                           timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: 1, pressure: 0)!
        firstMRRow.mouseDown(with: mrClickDown)
        firstMRRow.mouseUp(with: mrClickUp)
        require(dismissedID == "42!142" && dismissedFP == mrItems[0].fingerprint,
                "clicking an MR row invokes onDismissMR with its ID and current fingerprint")

        // Stale MR error snapshot marks both expanded card and compact badge stale rather than fresh ready.
        controller.renderMergeRequests(MergeRequestSnapshot(state: .error("MR check timed out"), items: mrItems))
        root.layoutSubtreeIfNeeded()
        let staleMRCard = Mirror(reflecting: controller).children.first { $0.label == "mrCard" }!.value as? NSStackView
        let staleHeader = (staleMRCard?.arrangedSubviews.first as? NSStackView)?.arrangedSubviews.first as? NSTextField
        require(staleHeader?.stringValue == "Merge Requests — stale data",
                "failed MR poll marks expanded Merge Requests card as stale")
        controller.setAutoHide(true)
        root.layoutSubtreeIfNeeded()
        require(badge(in: controller)?.toolTip?.contains("stale") == true,
                "failed MR poll marks compact MR badge tooltip as stale")
        controller.setAutoHide(false)

        controller.renderMergeRequests(MergeRequestSnapshot(state: .ok, items: []))
        root.layoutSubtreeIfNeeded()
        let clearedMRCard = Mirror(reflecting: controller).children.first { $0.label == "mrCard" }!.value as? NSStackView
        require(clearedMRCard == nil, "Merge Requests card disappears cleanly when 0 MRs need attention")
        require(!panel.isVisible, "all new interaction layout checks never display a window")

        print("Overlay AppKit layout checks passed (four directions, auto-direction, dynamic badge, MR badge/card, quick-jump, duration badges, context menu, scroll fades, restoration, both scrollbar styles, edge dragging and all \(CelebrationEffect.allCases.count) celebration effects).")
    }
}
