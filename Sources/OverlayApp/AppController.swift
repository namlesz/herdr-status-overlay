import AppKit
import OverlayCore

/// Compact inline slider embedded inside an `NSMenuItem` for live preference adjustments without modal alerts.
private final class SliderMenuItemView: NSView {
    private let titleLabel: NSTextField
    private let valueButton: NSButton
    private let slider: NSSlider
    private let range: ClosedRange<Int>
    private let defaultValue: Int
    private let snapTarget: Int?
    private let onChange: (Int, Bool) -> Void

    init(title: String, value: Int, range: ClosedRange<Int>, defaultValue: Int,
         snapTarget: Int? = nil, accessibilityLabel: String,
         onChange: @escaping (Int, Bool) -> Void) {
        self.range = range
        self.defaultValue = defaultValue
        self.snapTarget = snapTarget
        self.onChange = onChange

        titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = .labelColor

        valueButton = NSButton(title: "\(value)%", target: nil, action: nil)
        valueButton.isBordered = false
        valueButton.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        valueButton.contentTintColor = .secondaryLabelColor
        valueButton.toolTip = "Click to reset to \(defaultValue)%"

        slider = NSSlider(value: Double(value), minValue: Double(range.lowerBound),
                          maxValue: Double(range.upperBound), target: nil, action: nil)
        slider.isContinuous = true
        slider.controlSize = .small
        slider.setAccessibilityLabel(accessibilityLabel)

        super.init(frame: NSRect(x: 0, y: 0, width: 236, height: 48))
        valueButton.target = self
        valueButton.action = #selector(resetValue)
        slider.target = self
        slider.action = #selector(sliderChanged(_:))

        let header = NSStackView(views: [titleLabel, NSView(), valueButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.translatesAutoresizingMaskIntoConstraints = false

        slider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        addSubview(slider)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            header.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            slider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            slider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            slider.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 3),
            slider.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    func syncValue(_ value: Int) {
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        slider.integerValue = clamped
        valueButton.title = "\(clamped)%"
    }

    @objc private func sliderChanged(_ sender: NSSlider) {
        var value = Int(sender.doubleValue.rounded())
        if let snapTarget, abs(value - snapTarget) <= 3 {
            value = snapTarget
            sender.doubleValue = Double(value)
        }
        value = min(max(value, range.lowerBound), range.upperBound)
        valueButton.title = "\(value)%"
        let finished = NSApp.currentEvent?.type == .leftMouseUp
        onChange(value, finished)
    }

    @objc private func resetValue() {
        syncValue(defaultValue)
        onChange(defaultValue, true)
    }
}

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private static let terminalBundleID = "dev.herdr.app"
    private var herdrPresence: HerdrPresence?
    private let source = SourceConfig.local
    private let model: OverlayModel
    private let eventSource: CoreEventSource
    private let mrPoller: MergeRequestPoller?
    private let panel: PanelController
    private let delivery = LatestSections()
    private var statusItem: NSStatusItem?
    private var statusDot: CALayer?
    private var latestSections: [SectionView] = []
    private var latestMRSnapshot: MergeRequestSnapshot = .disabled
    private var timer: Timer?
    private var stopping = false
    private let focusQueue = DispatchQueue(label: "overlay.focus")
    private let notificationQueue = DispatchQueue(label: "overlay.notifications")
    /// Main thread only.
    private var focusing = false
    private let focusRunner: ProcessRunner = {
        var limits = RunLimits()
        limits.timeout = 5
        return ProcessRunner(limits: limits)
    }()
    private let notificationRunner: ProcessRunner = {
        var limits = RunLimits()
        limits.timeout = 5
        return ProcessRunner(limits: limits)
    }()

    init(stateDirectory: URL, environment: [String: String], corePID: Int32) {
        let model = OverlayModel(sources: [.local])
        self.model = model
        eventSource = CoreEventSource(environment: environment, expectedPID: corePID, model: model)
        switch MergeRequestConfig.load(stateDirectory: stateDirectory, environment: environment) {
        case .disabled:
            mrPoller = nil
            latestMRSnapshot = .disabled
        case .configured(let config):
            let mrStateFile = stateDirectory.appendingPathComponent("gitlab-mr-state.json")
            let poller = MergeRequestPoller(config: config, environment: environment, stateFile: mrStateFile)
            mrPoller = poller
            latestMRSnapshot = poller.snapshot()
        case .invalid(let message):
            NSLog("Herdr Status Overlay: MR watcher config invalid: %@", message)
            mrPoller = nil
            latestMRSnapshot = MergeRequestSnapshot(state: .error(message))
        }
        panel = PanelController(stateFile: stateDirectory.appendingPathComponent("panel.json"))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let delivery = self.delivery
        model.onChange = { [weak self] views in
            if delivery.replace(views) {
                DispatchQueue.main.async {
                    guard let self else { return }
                    let sections = delivery.take()
                    self.latestSections = sections
                    self.panel.render(sections)
                    self.updateStatusItemAppearance()
                }
            }
        }
        panel.onSelect = { [weak self] row in self?.open(row) }
        panel.onDismissMR = { [weak self] id, fingerprint in self?.mrPoller?.dismiss(id: id, fingerprint: fingerprint) }
        panel.onQuickJump = { [weak self] row in self?.quickJump(to: row) }
        panel.contextMenuProvider = { [weak self] in self?.buildControlMenu() ?? NSMenu() }
        panel.onStateChange = { [weak self] in self?.updateStatusItemAppearance() }
        let initial = model.snapshot()
        latestSections = initial
        panel.render(initial)
        panel.renderMergeRequests(latestMRSnapshot)
        panel.restoreVisibility()
        installStatusItem()
        updateStatusItemAppearance()
        let workspace = NSWorkspace.shared
        herdrPresence = HerdrPresence(frontmost: workspace.frontmostApplication?.bundleIdentifier == Self.terminalBundleID,
                                      now: ProcessInfo.processInfo.systemUptime)
        workspace.notificationCenter.addObserver(self, selector: #selector(frontmostAppChanged(_:)),
                                                  name: NSWorkspace.didActivateApplicationNotification, object: nil)

        // Freshness and retention advance with time even when no read finishes.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [model] _ in model.tick() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [model, eventSource, mrPoller] _ in
                model.wake()
                eventSource.refresh()
                mrPoller?.wake()
            }
        if let mrPoller {
            eventSource.onMachineAvailabilityChange = { [weak mrPoller] availability in
                mrPoller?.updateMachineAvailability(availability)
            }
            mrPoller.onChange = { [weak self] snapshot in
                DispatchQueue.main.async {
                    guard let self, !self.stopping else { return }
                    self.latestMRSnapshot = snapshot
                    self.panel.renderMergeRequests(snapshot)
                    self.updateStatusItemAppearance()
                }
            }
            mrPoller.onNotify = { [weak self] notifications in
                self?.deliverNotifications(notifications)
            }
            mrPoller.start()
        }
        eventSource.start()
    }

    @objc private func frontmostAppChanged(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let isHerdr = app.bundleIdentifier == Self.terminalBundleID
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.stopping else { return }
            if self.herdrPresence?.update(frontmost: isHerdr, now: ProcessInfo.processInfo.systemUptime) == true {
                self.panel.herdrDidReturn()
            }
        }
    }

    func shutdown() {
        guard !stopping else { return }
        stopping = true
        timer?.invalidate()
        focusRunner.cancel()
        notificationRunner.cancel()
        mrPoller?.stop()
        eventSource.stop()
        _ = mrPoller?.drain(timeout: 2)
        _ = eventSource.drain(timeout: 3)
        panel.dismissTransientOverlays()
        panel.saveState()
        exit(0)
    }

    private func deliverNotifications(_ notifications: [MergeRequestNotification]) {
        notificationQueue.async { [notificationRunner] in
            for note in notifications {
                if case .cancelled = notificationRunner.run(note.osascriptArguments()) { return }
            }
        }
    }

    /// Universal Command-click target: focus the highest-priority row, or just activate Herdr when idle.
    private func quickJump(to row: RowView?) {
        if let row {
            open(row)
        } else {
            Self.activateTerminal()
        }
    }

    /// Activates the Herdr GUI and selects the stable terminal address through its focus command.
    private func open(_ row: RowView) {
        guard row.sourceID == source.id,
              let arguments = source.focusArguments(paneID: row.key.paneID) else {
            panel.flashFocusFailure(for: row.key)
            return NSSound.beep()
        }
        // Not after the focus command: remote focus over ssh would delay the switch by seconds.
        Self.activateTerminal()
        // Extra focus commands while one is in flight would only queue up.
        guard !focusing else { return }
        focusing = true
        let key = row.key
        panel.setFocusing(key)
        focusQueue.async { [focusRunner] in
            let outcome = focusRunner.run(arguments)
            DispatchQueue.main.async {
                self.focusing = false
                self.panel.setFocusing(nil)
                if case .exited(0, _, _) = outcome { return }
                self.panel.flashFocusFailure(for: key)
                NSSound.beep()
            }
        }
    }

    /// LaunchServices activation works from this non-active accessory app, unlike `activate()`.
    private static func activateTerminal() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: terminalBundleID) else {
            return NSSound.beep()
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            if let symbol = NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "Herdr Status Overlay")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)) {
                symbol.isTemplate = true
                button.image = symbol
                button.imagePosition = .imageOnly
            } else {
                button.title = "HSO"
            }
            button.wantsLayer = true
            let dot = CALayer()
            dot.cornerRadius = 3
            dot.borderColor = NSColor.black.withAlphaComponent(0.35).cgColor
            dot.borderWidth = 0.5
            dot.opacity = 0
            button.layer?.addSublayer(dot)
            statusDot = dot
            button.setAccessibilityLabel("Herdr Status Overlay")
        }
        let menu = NSMenu()
        menu.delegate = self
        populateControlMenu(menu)
        item.menu = menu
        statusItem = item
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem?.button else { return }
        button.appearsDisabled = !panel.isVisibilityEnabled
        let counts = SectionView.activeCounts(in: latestSections)
        let dotColor: NSColor?
        var summaryParts: [String] = []
        if let counts {
            if let n = counts[.blocked], n > 0 { summaryParts.append("\(n) blocked") }
            if let n = counts[.working], n > 0 { summaryParts.append("\(n) in progress") }
            if let n = counts[.done], n > 0 { summaryParts.append("\(n) done") }
            if (counts[.blocked] ?? 0) > 0 {
                dotColor = .systemYellow
            } else if (counts[.working] ?? 0) > 0 {
                dotColor = .systemBlue
            } else if (counts[.done] ?? 0) > 0 {
                dotColor = .systemGreen
            } else if latestMRSnapshot.isStale {
                dotColor = .systemGray
            } else if latestMRSnapshot.blockingCount > 0 {
                dotColor = .systemOrange
            } else if latestMRSnapshot.readyCount > 0 {
                dotColor = .systemGreen
            } else {
                dotColor = nil
            }
        } else {
            dotColor = latestSections.isEmpty ? nil : .systemGray
            if !latestSections.isEmpty { summaryParts.append("unavailable") }
        }
        if latestMRSnapshot.isStale {
            summaryParts.append("MR stale")
        } else if latestMRSnapshot.totalCount > 0 {
            let n = latestMRSnapshot.totalCount
            summaryParts.append(n == 1 ? "1 MR" : "\(n) MRs")
        }
        if let dot = statusDot {
            let bounds = button.bounds
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            dot.frame = CGRect(x: max(14, bounds.width - 8), y: 4, width: 6, height: 6)
            if let dotColor {
                dot.backgroundColor = dotColor.cgColor
                dot.opacity = panel.isVisibilityEnabled ? 1 : 0.45
            } else {
                dot.opacity = 0
            }
            CATransaction.commit()
        }
        let statusText = summaryParts.isEmpty ? "idle" : summaryParts.joined(separator: " · ")
        let visibilityNote = panel.isVisibilityEnabled ? "" : " (hidden)"
        let description = "Herdr Status Overlay — \(statusText)\(visibilityNote)"
        button.toolTip = description
        button.setAccessibilityLabel(description)
    }

    private func buildControlMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        populateControlMenu(menu)
        return menu
    }

    private func populateControlMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let hasPriority = SectionView.priorityRow(in: latestSections) != nil
        let openHerdr = NSMenuItem(title: hasPriority ? "Open priority agent in Herdr" : "Open Herdr",
                                   action: #selector(openPriorityAgent), keyEquivalent: "")
        openHerdr.target = self
        menu.addItem(openHerdr)

        if latestMRSnapshot.isEnabled {
            menu.addItem(.separator())
            let mrStatus = NSMenuItem(title: mrStatusSummary(), action: nil, keyEquivalent: "")
            mrStatus.isEnabled = false
            menu.addItem(mrStatus)
            if mrPoller != nil {
                let refreshMR = NSMenuItem(title: "Refresh Merge Requests",
                                           action: #selector(refreshMergeRequests), keyEquivalent: "")
                refreshMR.target = self
                menu.addItem(refreshMR)
                if latestMRSnapshot.dismissedCount > 0 {
                    let restoreMR = NSMenuItem(
                        title: "Restore dismissed MRs (\(latestMRSnapshot.dismissedCount))",
                        action: #selector(clearDismissedMergeRequests), keyEquivalent: "")
                    restoreMR.target = self
                    menu.addItem(restoreMR)
                }
            }
        }
        menu.addItem(.separator())

        let toggle = NSMenuItem(title: panel.isVisibilityEnabled ? "Hide panel" : "Show panel",
                                action: #selector(toggle), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)

        let autoHide = NSMenuItem(title: "Auto-hide", action: #selector(toggleAutoHide), keyEquivalent: "")
        autoHide.target = self
        autoHide.state = panel.isAutoHideEnabled ? .on : .off
        menu.addItem(autoHide)

        let celebration = NSMenuItem(title: "Celebration effect", action: nil, keyEquivalent: "")
        let celebrations = NSMenu()
        let currentCelebration = panel.celebrationEffect.rawValue
        let offChoice = NSMenuItem(title: "Off", action: #selector(selectCelebrationEffect(_:)), keyEquivalent: "")
        offChoice.target = self
        offChoice.representedObject = CelebrationSelection.off.rawValue
        offChoice.state = currentCelebration == CelebrationSelection.off.rawValue ? .on : .off
        celebrations.addItem(offChoice)
        let randomChoice = NSMenuItem(title: "Random", action: #selector(selectCelebrationEffect(_:)), keyEquivalent: "")
        randomChoice.target = self
        randomChoice.representedObject = CelebrationSelection.random.rawValue
        randomChoice.state = currentCelebration == CelebrationSelection.random.rawValue ? .on : .off
        celebrations.addItem(randomChoice)
        celebrations.addItem(.separator())
        for effect in CelebrationEffect.allCases {
            let choice = NSMenuItem(title: effect.title, action: #selector(selectCelebrationEffect(_:)), keyEquivalent: "")
            choice.target = self
            let raw = CelebrationSelection.fixed(effect).rawValue
            choice.representedObject = raw
            choice.state = currentCelebration == raw ? .on : .off
            celebrations.addItem(choice)
        }
        celebration.submenu = celebrations
        menu.addItem(celebration)

        let position = NSMenuItem(title: "Panel position", action: nil, keyEquivalent: "")
        let positions = NSMenu()
        let autoPos = NSMenuItem(title: "Auto (follow corner)", action: #selector(selectAutoDirection), keyEquivalent: "")
        autoPos.target = self
        autoPos.state = panel.isAutoDirectionEnabled ? .on : .off
        positions.addItem(autoPos)
        positions.addItem(.separator())
        for direction in PanelDirection.allCases {
            let choice = NSMenuItem(title: direction.title, action: #selector(selectDirection(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = direction.rawValue
            choice.state = (!panel.isAutoDirectionEnabled && direction == panel.direction) ? .on : .off
            positions.addItem(choice)
        }
        position.submenu = positions
        menu.addItem(position)

        menu.addItem(.separator())

        let scaleItem = NSMenuItem()
        scaleItem.view = SliderMenuItemView(
            title: "Dog scale",
            value: panel.dogScalePercent,
            range: PanelState.dogScalePercentRange,
            defaultValue: 100,
            snapTarget: 100,
            accessibilityLabel: "Dog scale percentage"
        ) { [weak self] percent, save in
            self?.panel.setDogScalePercent(percent, save: save)
        }
        menu.addItem(scaleItem)

        let opacityItem = NSMenuItem()
        opacityItem.view = SliderMenuItemView(
            title: "Badge opacity",
            value: panel.badgeOpacityPercent,
            range: PanelState.badgeOpacityPercentRange,
            defaultValue: 64,
            snapTarget: nil,
            accessibilityLabel: "Badge opacity percentage"
        ) { [weak self] percent, save in
            self?.panel.setBadgeOpacityPercent(percent, save: save)
        }
        menu.addItem(opacityItem)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit overlay", action: #selector(quit), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
    }

    // MARK: NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === statusItem?.menu {
            populateControlMenu(menu)
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        panel.saveState()
    }

    @objc private func openPriorityAgent() {
        quickJump(to: SectionView.priorityRow(in: latestSections))
    }

    private func mrStatusSummary() -> String {
        switch latestMRSnapshot.state {
        case .disabled:
            return "MR watcher: disabled"
        case .waitingForMachine(let machine):
            return "MR watcher: waiting for \(machine)"
        case .checking:
            return "MR watcher: checking…"
        case .ok:
            if latestMRSnapshot.totalCount == 0 {
                return "MR watcher: all quiet"
            }
            return "MR watcher: \(latestMRSnapshot.totalCount) needing attention"
        case .error(let message):
            return "MR watcher: \(message)"
        }
    }

    @objc private func refreshMergeRequests() {
        mrPoller?.refreshNow()
    }

    @objc private func clearDismissedMergeRequests() {
        mrPoller?.clearDismissed()
    }

    @objc private func toggle() {
        panel.setVisible(!panel.isVisibilityEnabled)
        updateStatusItemAppearance()
    }

    @objc private func toggleAutoHide() {
        panel.setAutoHide(!panel.isAutoHideEnabled)
    }

    @objc private func selectCelebrationEffect(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let selection = CelebrationSelection(rawValue: raw) else { return }
        panel.setCelebrationEffect(selection, preview: selection.isEnabled)
    }

    @objc private func selectAutoDirection() {
        panel.setAutoDirection(true)
    }

    @objc private func selectDirection(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let direction = PanelDirection(rawValue: raw) else { return }
        panel.setDirection(direction)
    }

    @objc private func quit() { shutdown() }
}
