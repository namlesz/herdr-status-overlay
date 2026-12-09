import AppKit
import OverlayCore

final class AppController: NSObject, NSApplicationDelegate {

    private static let terminalBundleID = "dev.herdr.app"
    private var herdrPresence: HerdrPresence?
    private let source = SourceConfig.local
    private let model: OverlayModel
    private let eventSource: CoreEventSource
    private let panel: PanelController
    private let delivery = LatestSections()
    private var statusItem: NSStatusItem?
    private var toggleItem: NSMenuItem?
    private var autoHideItem: NSMenuItem?
    private var celebrationMenu: NSMenu?
    private var dogScaleItem: NSMenuItem?
    private var badgeOpacityItem: NSMenuItem?
    private var timer: Timer?
    private var stopping = false
    private let focusQueue = DispatchQueue(label: "overlay.focus")
    /// Main thread only.
    private var focusing = false
    private let focusRunner: ProcessRunner = {
        var limits = RunLimits()
        limits.timeout = 5
        return ProcessRunner(limits: limits)
    }()

    init(stateDirectory: URL, environment: [String: String], corePID: Int32) {
        let model = OverlayModel(sources: [.local])
        self.model = model
        eventSource = CoreEventSource(environment: environment, expectedPID: corePID, model: model)
        panel = PanelController(stateFile: stateDirectory.appendingPathComponent("panel.json"))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let delivery = self.delivery
        model.onChange = { [weak self] views in
            if delivery.replace(views) {
                DispatchQueue.main.async { self?.panel.render(delivery.take()) }
            }
        }
        panel.onSelect = { [weak self] row in self?.open(row) }
        panel.render(model.snapshot())
        panel.restoreVisibility()
        installStatusItem()
        let workspace = NSWorkspace.shared
        herdrPresence = HerdrPresence(frontmost: workspace.frontmostApplication?.bundleIdentifier == Self.terminalBundleID,
                                      now: ProcessInfo.processInfo.systemUptime)
        workspace.notificationCenter.addObserver(self, selector: #selector(frontmostAppChanged(_:)),
                                                  name: NSWorkspace.didActivateApplicationNotification, object: nil)

        // Freshness and retention advance with time even when no read finishes.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [model] _ in model.tick() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [model, eventSource] _ in
                model.wake()
                eventSource.refresh()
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
        eventSource.stop()
        _ = eventSource.drain(timeout: 3)
        panel.dismissTransientOverlays()
        panel.saveState()
        exit(0)
    }

    /// Activates the Herdr GUI and selects the stable terminal address through its focus command.
    private func open(_ row: RowView) {
        guard row.sourceID == source.id,
              let arguments = source.focusArguments(paneID: row.key.paneID) else { return NSSound.beep() }
        // Not after the focus command: remote focus over ssh would delay the switch by seconds.
        Self.activateTerminal()
        // Extra focus commands while one is in flight would only queue up.
        guard !focusing else { return }
        focusing = true
        focusQueue.async { [focusRunner] in
            let outcome = focusRunner.run(arguments)
            DispatchQueue.main.async {
                self.focusing = false
                if case .exited(0, _, _) = outcome { return }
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
        item.button?.title = "HSO"
        item.button?.setAccessibilityLabel("Herdr Status Overlay")
        let menu = NSMenu()
        let toggle = NSMenuItem(title: "", action: #selector(toggle), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        let autoHide = NSMenuItem(title: "Auto-hide", action: #selector(toggleAutoHide), keyEquivalent: "")
        autoHide.target = self
        autoHide.state = panel.isAutoHideEnabled ? .on : .off
        menu.addItem(autoHide)
        autoHideItem = autoHide
        let celebration = NSMenuItem(title: "Celebration effect", action: nil, keyEquivalent: "")
        let celebrations = NSMenu()
        let offChoice = NSMenuItem(title: "Off", action: #selector(selectCelebrationEffect(_:)), keyEquivalent: "")
        offChoice.target = self
        offChoice.representedObject = CelebrationSelection.off.rawValue
        celebrations.addItem(offChoice)
        let randomChoice = NSMenuItem(title: "Random", action: #selector(selectCelebrationEffect(_:)), keyEquivalent: "")
        randomChoice.target = self
        randomChoice.representedObject = CelebrationSelection.random.rawValue
        celebrations.addItem(randomChoice)
        celebrations.addItem(.separator())
        for effect in CelebrationEffect.allCases {
            let choice = NSMenuItem(title: effect.title, action: #selector(selectCelebrationEffect(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = CelebrationSelection.fixed(effect).rawValue
            celebrations.addItem(choice)
        }
        celebration.submenu = celebrations
        menu.addItem(celebration)
        celebrationMenu = celebrations
        updateCelebrationMenuState()
        let dogScale = NSMenuItem(title: "Dog scale: \(panel.dogScalePercent)%…", action: #selector(changeDogScale), keyEquivalent: "")
        dogScale.target = self
        menu.addItem(dogScale)
        dogScaleItem = dogScale
        let badgeOpacity = NSMenuItem(title: "Badge opacity: \(panel.badgeOpacityPercent)%…", action: #selector(changeBadgeOpacity), keyEquivalent: "")
        badgeOpacity.target = self
        menu.addItem(badgeOpacity)
        badgeOpacityItem = badgeOpacity
        let position = NSMenuItem(title: "Panel position", action: nil, keyEquivalent: "")
        let positions = NSMenu()
        for direction in PanelDirection.allCases {
            let choice = NSMenuItem(title: direction.title, action: #selector(selectDirection(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = direction.rawValue
            choice.state = direction == panel.direction ? .on : .off
            positions.addItem(choice)
        }
        position.submenu = positions
        menu.addItem(position)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit overlay", action: #selector(quit), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        item.menu = menu
        statusItem = item
        toggleItem = toggle
        updateToggleTitle()
    }

    private func updateToggleTitle() {
        toggleItem?.title = panel.isVisibilityEnabled ? "Hide panel" : "Show panel"
    }

    @objc private func toggle() {
        panel.setVisible(!panel.isVisibilityEnabled)
        updateToggleTitle()
    }

    @objc private func toggleAutoHide() {
        panel.setAutoHide(!panel.isAutoHideEnabled)
        autoHideItem?.state = panel.isAutoHideEnabled ? .on : .off
    }

    @objc private func selectCelebrationEffect(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let selection = CelebrationSelection(rawValue: raw) else { return }
        panel.setCelebrationEffect(selection, preview: selection.isEnabled)
        updateCelebrationMenuState()
    }

    private func updateCelebrationMenuState() {
        let current = panel.celebrationEffect.rawValue
        for item in celebrationMenu?.items ?? [] where !item.isSeparatorItem {
            item.state = (item.representedObject as? String) == current ? .on : .off
        }
    }

    @objc private func changeDogScale() {
        guard let percent = editPercentage("Dog scale", value: panel.dogScalePercent,
                                           range: PanelState.dogScalePercentRange) else { return }
        panel.setDogScalePercent(percent)
        dogScaleItem?.title = "Dog scale: \(panel.dogScalePercent)%…"
    }

    @objc private func changeBadgeOpacity() {
        guard let percent = editPercentage("Badge opacity", value: panel.badgeOpacityPercent,
                                           range: PanelState.badgeOpacityPercentRange,
                                           note: "Reduce Transparency keeps the badge background opaque.") else { return }
        panel.setBadgeOpacityPercent(percent)
        badgeOpacityItem?.title = "Badge opacity: \(panel.badgeOpacityPercent)%…"
    }

    private func editPercentage(_ title: String, value: Int, range: ClosedRange<Int>, note: String? = nil) -> Int? {
        let limits = "\(range.lowerBound)–\(range.upperBound)"
        let field = NSTextField(string: String(value))
        field.setAccessibilityLabel("\(title) percentage")
        field.placeholderString = limits
        field.frame = NSRect(x: 0, y: 0, width: 180, height: 24)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "Enter a whole-number percentage from \(limits)." + (note.map { " " + $0 } ?? "")
        alert.accessoryView = field
        alert.addButton(withTitle: "Apply")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        guard let percent = PanelState.parsePercent(field.stringValue, in: range) else {
            let error = NSAlert()
            error.messageText = "Invalid percentage"
            error.informativeText = "Enter a whole number from \(limits). The setting was not changed."
            error.addButton(withTitle: "OK")
            error.runModal()
            return nil
        }
        return percent
    }

    @objc private func selectDirection(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let direction = PanelDirection(rawValue: raw) else { return }
        panel.setDirection(direction)
        for item in sender.menu?.items ?? [] {
            item.state = (item.representedObject as? String) == direction.rawValue ? .on : .off
        }
    }

    @objc private func quit() { shutdown() }
}
