import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var statusItem: NSStatusItem!
    private var updateTimer: Timer?
    private var networkInfoItem: NSMenuItem!
    private var publicNetworkInfo: PublicNetworkInfo.Info?
    private var isFetchingPublicNetworkInfo = false
    private var captureMenuItems: [ShortcutAction: NSMenuItem] = [:]
    /// Every item currently making up the "Displays" section, so it can be
    /// torn out and rebuilt when a monitor is plugged in or unplugged.
    private var displayMenuItems: [NSMenuItem] = []
    /// Brightness sliders by display, so they can be re-synced when the
    /// menu opens (see menuWillOpen).
    private var brightnessSliders: [CGDirectDisplayID: MenuSliderView] = [:]
    private var displayModeMenus: [DisplayModeMenu] = []
    private var colorProfileMenus: [ColorProfileMenu] = []

    private let networkMonitor = NetworkMonitor()
    private let scrollDirectionManager = ScrollDirectionManager()
    private let keyRemapper = KeyRemapper()
    private let copySoundManager = CopySoundManager()
    private let displayController = DisplayController()
    private let displayModeController = DisplayModeController()
    private lazy var colorMatchController = ColorMatchController(displayController: displayController)
    private lazy var volumeKeyManager = MonitorVolumeKeyManager(displayController: displayController)
    private let volumeHUD = VolumeHUD()
    private let screenshotManager = ScreenshotManager()
    private lazy var captureSound = Bundle.main.url(forResource: "CaptureSound", withExtension: "mp3")
        .flatMap { NSSound(contentsOf: $0, byReference: true) }

    private let hotKeyManager = HotKeyManager.shared
    private var hotKeyIDs: [ShortcutAction: UInt32] = [:]
    /// The hot key on Lock Screen's stand-in key, held only while some key
    /// is set to lock the screen (see updateLockScreenHotKey).
    private var lockScreenHotKeyID: UInt32?
    private var settingsWindowController: SettingsWindowController?

    // Small per-line font so two stacked lines still fit the menu bar's height.
    private lazy var statusFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)

    private lazy var lastSpeedImage = Self.placeholderImage(font: statusFont)
    private var isShowingCaptureFeedback = false
    private var feedbackResetWorkItem: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = lastSpeedImage
        statusItem.button?.imagePosition = .imageOnly

        statusItem.menu = buildMenu()
        // Only ever seen while Settings is open (see openSettingsWindow):
        // an app switched to .regular with no main menu shows an empty
        // menu bar, with no ⌘W/⌘Q of its own.
        NSApp.mainMenu = buildMainMenu()

        for action in ShortcutAction.allCases {
            registerHotKey(for: action)
        }

        // Silent at launch: if Accessibility permission was revoked, the
        // manager just keeps retrying in the background instead of
        // ambushing the user with a prompt every time they log in.
        scrollDirectionManager.onStarted = { [weak self] in
            self?.settingsWindowController?.refreshScrollStatus()
        }
        scrollDirectionManager.onTapCreationFailedWhileTrusted = { [weak self] in
            self?.offerRelaunchForAccessibility()
        }
        scrollDirectionManager.apply()

        // Needs no permission, so unlike the taps there's nothing to wait
        // for: the keyboards are remapped right here, and again whenever
        // one connects (the mapping doesn't survive a reconnect).
        keyRemapper.onKeyboardsChanged = { [weak self] in
            self?.settingsWindowController?.refreshKeyboardPane()
        }
        keyRemapper.start()
        updateLockScreenHotKey()

        // Silent at launch, like the other taps.
        copySoundManager.onStarted = { [weak self] in
            self?.settingsWindowController?.refreshCopySoundStatus()
        }
        copySoundManager.onTapCreationFailedWhileTrusted = { [weak self] in
            self?.offerRelaunchForAccessibility()
        }
        copySoundManager.apply()

        // Discovery talks to the monitors over DDC, which is slow, so it
        // runs in the background and calls back once it knows what's out
        // there — the menu simply has no Displays section until then.
        displayController.onDisplaysChanged = { [weak self] in
            self?.rebuildDisplaySection()
        }
        displayController.start()
        displayModeController.start()
        // The checkmark and the brightness slider may both be out of date
        // after a colour match.
        colorMatchController.onFinish = { [weak self] in
            self?.rebuildDisplaySection()
        }

        // Same silent-at-launch treatment as the scroll tap: if the
        // Accessibility permission has gone away, retry quietly in the
        // background rather than prompting on every login.
        volumeKeyManager.onVolumeChanged = { [weak self] displayName, volume in
            guard let self else { return }
            self.volumeHUD.show(title: displayName, level: volume, anchoredTo: self.statusItem.button)
        }
        volumeKeyManager.onStarted = { [weak self] in
            self?.settingsWindowController?.refreshVolumeKeyStatus()
        }
        volumeKeyManager.onTapCreationFailedWhileTrusted = { [weak self] in
            self?.offerRelaunchForAccessibility()
        }
        volumeKeyManager.apply()

        // First poll establishes the baseline sample; the first real
        // reading appears one refreshInterval later.
        networkMonitor.poll()
        restartUpdateTimer()

        // Delayed slightly so it never competes with app launch for the
        // network stack; silent unless a newer version is actually found.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.checkForUpdates(silent: true)
        }

        // Pre-warm the settings window off the critical launch path so
        // its real (and currently somewhat expensive) construction work
        // happens here instead of as a visible hitch the first time the
        // user actually opens Settings. Building it doesn't show it —
        // NSWindow stays offscreen until something orders it front.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.makeSettingsWindowControllerIfNeeded()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        updateTimer?.invalidate()
        // A software gamma dim survives the process that installed it, so
        // quitting without this would leave the display stuck dim.
        displayController.shutDown()
        displayModeController.shutDown()
        // Same story for key remaps: they live in the keyboard driver and
        // would otherwise stay until the next restart.
        keyRemapper.removeAll()
    }

    func menuWillOpen(_ menu: NSMenu) {
        // The keyboard's brightness keys change the built-in panel without
        // telling anyone, so its slider is re-synced each time the menu is
        // about to appear.
        for (displayID, brightness) in displayController.refreshFastValues() {
            brightnessSliders[displayID]?.setValue(brightness)
        }
        displayModeMenus.forEach { $0.refresh() }
        colorProfileMenus.forEach { $0.refresh() }

        if let info = publicNetworkInfo {
            applyPublicNetworkInfo(info)
        } else if !isFetchingPublicNetworkInfo {
            fetchPublicNetworkInfo()
        }
    }

    /// Looked up once per launch (see PublicNetworkInfo for why) and cached;
    /// retried on the next menu open only if the previous attempt failed.
    private func fetchPublicNetworkInfo() {
        isFetchingPublicNetworkInfo = true
        networkInfoItem.title = "Looking up…"

        PublicNetworkInfo.fetch { [weak self] info in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isFetchingPublicNetworkInfo = false
                self.publicNetworkInfo = info
                if let info {
                    self.applyPublicNetworkInfo(info)
                } else {
                    self.networkInfoItem.title = "Unavailable"
                }
            }
        }
    }

    /// "{ISP name} {public IP}", e.g. "VNPT Corp 14.161.12.83".
    private func applyPublicNetworkInfo(_ info: PublicNetworkInfo.Info) {
        let isp = info.ispName ?? "Unknown ISP"
        networkInfoItem.title = "\(isp) \(info.ip)"
    }

    /// (Re)creates the polling timer at SpeedMeterSettingsStore's current
    /// refreshInterval. Called at launch and again whenever the Speed
    /// Meter settings pane changes that interval, since a running Timer's
    /// own interval can't be changed in place.
    private func restartUpdateTimer() {
        updateTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: SpeedMeterSettingsStore.refreshInterval, repeats: true) { [weak self] _ in
            self?.refreshSpeed()
        }
        RunLoop.main.add(timer, forMode: .common)
        updateTimer = timer
    }

    /// Called after any Speed Meter setting changes (from the Settings
    /// window) to apply it immediately rather than waiting for the next
    /// scheduled poll.
    private func applySpeedMeterSettingsChange() {
        restartUpdateTimer()
        refreshSpeed()
    }

    /// Called after any Scrolling setting changes. Unlike launch, this is
    /// a direct user action, so a missing Accessibility permission is
    /// worth surfacing right here instead of silently doing nothing.
    private func applyScrollSettingsChange() {
        guard scrollDirectionManager.apply() == .needsAccessibility else { return }

        // Shows macOS's own prompt (which offers to open the right
        // settings pane); the manager keeps polling and starts by itself
        // once permission lands, so there's nothing more to do here.
        guard !scrollDirectionManager.requestAccessibilityPermission() else { return }

        let alert = NSAlert()
        alert.messageText = "Accessibility Permission Needed"
        alert.informativeText = "Tide needs Accessibility access to change scroll direction per device.\n\nEnable Tide in System Settings > Privacy & Security > Accessibility. Reversing starts as soon as it's granted — no restart needed."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Called after the volume key setting changes. Same shape as
    /// applyScrollSettingsChange: a direct user action, so a missing
    /// Accessibility permission is worth surfacing right away.
    private func applyVolumeKeySettingsChange() {
        guard volumeKeyManager.apply() == .needsAccessibility else { return }
        guard !volumeKeyManager.requestAccessibilityPermission() else { return }

        let alert = NSAlert()
        alert.messageText = "Accessibility Permission Needed"
        alert.informativeText = "Tide needs Accessibility access to catch the volume keys before macOS does.\n\nEnable Tide in System Settings > Privacy & Security > Accessibility. The keys start working as soon as it's granted — no restart needed."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Called after the copy sound setting changes. Same shape as
    /// applyVolumeKeySettingsChange.
    private func applyCopySoundSettingsChange() {
        guard copySoundManager.apply() == .needsAccessibility else { return }
        guard !copySoundManager.requestAccessibilityPermission() else { return }

        let alert = NSAlert()
        alert.messageText = "Accessibility Permission Needed"
        alert.informativeText = "Tide needs Accessibility access to hear ⌘C in other apps.\n\nEnable Tide in System Settings > Privacy & Security > Accessibility. The sound starts as soon as it's granted — no restart needed."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// macOS sometimes only hands a running process its new Accessibility
    /// privilege after a relaunch, which leaves the app trusted but with
    /// no working tap — the one situation the retry loop can't solve on
    /// its own.
    private func offerRelaunchForAccessibility() {
        let alert = NSAlert()
        alert.messageText = "Relaunch Tide to Finish"
        alert.informativeText = "Accessibility access is granted, but macOS only applies it to Tide after a restart."
        alert.addButton(withTitle: "Relaunch")
        alert.addButton(withTitle: "Later")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }

    private func refreshSpeed() {
        guard let sample = networkMonitor.poll() else { return }

        let showUpload = SpeedMeterSettingsStore.showUpload
        let showDownload = SpeedMeterSettingsStore.showDownload
        guard SpeedMeterSettingsStore.isEnabled, showUpload || showDownload else {
            lastSpeedImage = Self.placeholderImage(font: statusFont)
            guard !isShowingCaptureFeedback else { return }
            statusItem.button?.image = lastSpeedImage
            return
        }

        let unit = SpeedMeterSettingsStore.unit
        var lines: [(icon: String, value: String)] = []
        if showUpload {
            lines.append(("↑", SpeedFormatter.format(bytesPerSecond: sample.uploadBytesPerSecond, unit: unit)))
        }
        if showDownload {
            lines.append(("↓", SpeedFormatter.format(bytesPerSecond: sample.downloadBytesPerSecond, unit: unit)))
        }
        lastSpeedImage = Self.stackedImage(lines: lines, font: statusFont)

        // Don't stomp on the capture confirmation while it's showing.
        guard !isShowingCaptureFeedback else { return }
        statusItem.button?.image = lastSpeedImage
    }

    /// A static bolt glyph shown instead of live numbers when the speed
    /// meter is off (or both its lines are hidden) — the menu bar item
    /// itself always stays, since it's the only way to reach the app.
    private static func placeholderImage(font: NSFont) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        let image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "Tide")?
            .withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = true
        return image
    }

    /// Draws 1 or 2 stacked "{icon} {value}" lines as a single template
    /// image: arrow icons fixed on the left, values right-aligned to a
    /// shared right edge so the digits don't jump around as their width
    /// changes. NSButton's automatic title layout doesn't reliably center
    /// a two-line NSAttributedString within the menu bar's fixed row
    /// height either (it clips the top and bottom), so the whole thing is
    /// rasterized by hand instead.
    private static func stackedImage(lines: [(icon: String, value: String)], font: NSFont) -> NSImage {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
        ]
        let rendered = lines.map { line in
            (
                icon: NSAttributedString(string: line.icon, attributes: attributes),
                value: NSAttributedString(string: " \(line.value)", attributes: attributes)
            )
        }
        guard !rendered.isEmpty else { return NSImage() }

        let iconWidth = ceil(rendered.map { $0.icon.size().width }.max() ?? 0)
        let valueWidth = ceil(rendered.map { $0.value.size().width }.max() ?? 0)
        let lineHeight = ceil(rendered.map { $0.icon.size().height }.max() ?? 0)
        let height = lineHeight * CGFloat(rendered.count)

        let image = NSImage(size: NSSize(width: iconWidth + valueWidth, height: height))
        image.lockFocus()
        for (index, line) in rendered.enumerated() {
            // Top line first: AppKit's y grows upward, so line 0 sits at
            // the highest y and later lines descend from there.
            let y = height - CGFloat(index + 1) * lineHeight
            line.icon.draw(at: NSPoint(x: 0, y: y))
            line.value.draw(at: NSPoint(x: iconWidth + (valueWidth - line.value.size().width), y: y))
        }
        image.unlockFocus()
        image.isTemplate = true
        return image
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        // Off because the slider rows carry no action of their own: with
        // automatic enabling on, AppKit disables any item without a
        // target/action, and a disabled item's custom view never sees the
        // mouse — the sliders would draw but refuse to be dragged. Every
        // item here sets its own isEnabled instead.
        menu.autoenablesItems = false

        networkInfoItem = makeItem("—", action: nil, symbol: "network")
        networkInfoItem.isEnabled = false
        menu.addItem(networkInfoItem)

        menu.addItem(.separator())

        menu.addItem(makeSectionHeader("Screenshot"))

        let selectedAreaItem = makeCaptureItem(.selectedArea, symbol: "crop")
        let windowItem = makeCaptureItem(.window, symbol: "macwindow")
        let fullScreenItem = makeCaptureItem(.fullScreen, symbol: "rectangle.dashed")
        captureMenuItems = [.selectedArea: selectedAreaItem, .window: windowItem, .fullScreen: fullScreenItem]
        menu.addItem(selectedAreaItem)
        menu.addItem(windowItem)
        menu.addItem(fullScreenItem)

        menu.addItem(.separator())

        menu.addItem(makeItem("Settings…", action: #selector(openSettingsWindow), key: ",", symbol: "gearshape"))

        menu.addItem(.separator())
        // Default keyEquivalentModifierMask is .command, so this reads as Cmd+Q.
        menu.addItem(makeItem("Quit Tide", action: #selector(quit), key: "q", symbol: "xmark.circle"))

        refreshShortcutMenuItems()
        return menu
    }

    /// Shows each capture action's currently assigned shortcut as the
    /// standard macOS key-equivalent hint on its menu item (e.g. "⌃⇧4").
    /// Purely cosmetic — the item still fires the same action either way,
    /// and the real global trigger is HotKeyManager's Carbon registration.
    private func refreshShortcutMenuItems() {
        for (action, item) in captureMenuItems {
            guard let combo = ShortcutStore.combo(for: action),
                  let character = combo.menuEquivalentCharacter
            else {
                item.keyEquivalent = ""
                item.keyEquivalentModifierMask = []
                continue
            }
            item.keyEquivalent = character
            item.keyEquivalentModifierMask = combo.modifierFlags.intersection(.deviceIndependentFlagsMask)
        }
    }

    /// Rebuilds the "Displays" block in place, between the network info
    /// line and the Screenshot block.
    ///
    /// Rebuilt rather than updated because the shape changes, not just the
    /// values: a monitor arriving adds rows, and one leaving takes its
    /// rows with it. The rest of the menu is left untouched so the
    /// screenshot shortcuts and their menu items survive.
    private func rebuildDisplaySection() {
        guard let menu = statusItem.menu else { return }

        for item in displayMenuItems {
            menu.removeItem(item)
        }
        displayMenuItems.removeAll()
        brightnessSliders.removeAll()
        displayModeMenus.removeAll()
        colorProfileMenus.removeAll()

        let displays = displayController.displays
        guard !displays.isEmpty else { return }

        // Straight after the network info line and its separator.
        var insertionIndex = menu.index(of: networkInfoItem) + 2
        func insert(_ item: NSMenuItem) {
            menu.insertItem(item, at: insertionIndex)
            displayMenuItems.append(item)
            insertionIndex += 1
        }

        insert(makeSectionHeader("Displays"))

        for display in displays {
            // With one display the sliders are unambiguous; naming it
            // would just be a line of noise.
            if displays.count > 1 {
                insert(makeDisplayNameItem(display.info.name))
            }

            let id = display.info.id
            let brightnessItem = makeSliderItem(
                symbolName: "sun.max.fill",
                accessibilityLabel: "\(display.info.name) brightness",
                value: display.brightness
            ) { [weak self] value in
                self?.displayController.setBrightness(value, forDisplayID: id)
            }
            brightnessSliders[id] = brightnessItem.view as? MenuSliderView
            insert(brightnessItem)

            // Only shown when the monitor actually answered a volume
            // query — most panels have no speakers to control.
            if display.supportsVolume {
                insert(makeSliderItem(
                    symbolName: "speaker.wave.2.fill",
                    accessibilityLabel: "\(display.info.name) volume",
                    value: display.volume
                ) { [weak self] value in
                    self?.displayController.setVolume(value, forDisplayID: id)
                })
            }

            let modeMenu = DisplayModeMenu(info: display.info, controller: displayModeController)
            displayModeMenus.append(modeMenu)
            modeMenu.items.forEach(insert)
            if !display.info.isBuiltIn {
                let profileMenu = ColorProfileMenu(info: display.info)
                colorProfileMenus.append(profileMenu)
                insert(profileMenu.item)
            }
            insert(makeColorMatchItem(
                for: display.info,
                others: displays.map(\.info).filter { !$0.isBuiltIn && $0.id != display.info.id }
            ))
        }

        insert(.separator())
    }

    private struct ColorMatchChoice {
        let info: DisplayInfo
        /// nil for the MacBook.
        let reference: DisplayInfo?
    }

    /// A monitor gets matched, to a MacBook or to one of the `others`; a
    /// MacBook's own screen is only ever what the rest are matched to,
    /// including monitors on another Mac.
    private func makeColorMatchItem(for info: DisplayInfo, others: [DisplayInfo]) -> NSMenuItem {
        guard !info.isBuiltIn else {
            return makeItem("Show Color Reference", action: #selector(showColorReference), symbol: "paintpalette")
        }
        func choice(_ title: String, _ reference: DisplayInfo?, symbol: String? = nil) -> NSMenuItem {
            let item = makeItem(title, action: #selector(matchColors(_:)), symbol: symbol)
            item.representedObject = ColorMatchChoice(info: info, reference: reference)
            return item
        }

        let item: NSMenuItem
        if others.isEmpty {
            item = choice("Match Colors to MacBook…", nil, symbol: "paintpalette")
        } else {
            item = makeItem("Match Colors", action: nil, symbol: "paintpalette")
            let submenu = NSMenu()
            submenu.items = others.map { choice("To “\($0.name)”…", $0) } + [choice("To MacBook…", nil)]
            item.submenu = submenu
        }
        if displayController.colorMatch(for: info) != .neutral { item.state = .on }
        return item
    }

    @objc private func matchColors(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? ColorMatchChoice else { return }
        colorMatchController.begin(on: choice.info, matching: choice.reference)
    }

    @objc private func showColorReference() {
        colorMatchController.showReference()
    }

    /// A non-clickable section title ("Displays", "Screenshot"), lined up
    /// with the icon column rather than with the items' text.
    ///
    /// Drawn by its own view because AppKit's title indent depends on what
    /// else is in the section — see MenuSectionHeaderView.
    private func makeSectionHeader(_ title: String) -> NSMenuItem {
        let item = NSMenuItem()
        item.view = MenuSectionHeaderView(title: title)
        item.isEnabled = false
        return item
    }

    private func makeDisplayNameItem(_ name: String) -> NSMenuItem {
        let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor
        ])
        return item
    }

    private func makeSliderItem(
        symbolName: String,
        accessibilityLabel: String,
        value: Float,
        onChange: @escaping (Float) -> Void
    ) -> NSMenuItem {
        let item = NSMenuItem()
        item.view = MenuSliderView(
            symbolName: symbolName,
            accessibilityLabel: accessibilityLabel,
            value: value,
            onChange: onChange
        )
        return item
    }

    private func makeItem(_ title: String, action: Selector?, key: String = "", symbol: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if let symbol {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        }
        return item
    }

    private func makeCaptureItem(_ action: ShortcutAction, symbol: String) -> NSMenuItem {
        let item = makeItem(action.displayName, action: #selector(handleMenuCapture(_:)), symbol: symbol)
        item.representedObject = action
        return item
    }

    @objc private func handleMenuCapture(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? ShortcutAction else { return }
        performCapture(action)
    }

    /// Captures using whichever destinations are currently enabled for this
    /// action (Save to Desktop and/or Copy to Clipboard, independently
    /// toggled in Settings). If neither is on, this is a no-op.
    private func performCapture(_ action: ShortcutAction) {
        var destinations: ScreenshotManager.Destinations = []
        if CaptureSettingsStore.isSaveEnabled(for: action) { destinations.insert(.file) }
        if CaptureSettingsStore.isCopyEnabled(for: action) { destinations.insert(.clipboard) }
        guard !destinations.isEmpty else { return }

        screenshotManager.capture(mode: action.captureMode, destinations: destinations) { [weak self] result in
            switch result {
            case .success(.captured):
                self?.showCaptureConfirmation(destinations: destinations)
            case .success(.cancelled):
                break
            case .failure(let error):
                NSLog("Tide: screenshot capture failed: \(error)")
            }
        }
    }

    /// Briefly flashes a confirmation ("✓ Saved", "✓ Copied", or "✓ Saved &
    /// Copied") in the menu bar with a short sound, then reverts to the
    /// current speed reading.
    private func showCaptureConfirmation(destinations: ScreenshotManager.Destinations) {
        flashStatusMessage(Self.confirmationLabel(for: destinations))

        if let captureSound {
            captureSound.stop()
            captureSound.play()
        }
    }

    /// Briefly replaces the speed reading in the menu bar with `message`,
    /// then puts the speed back.
    private func flashStatusMessage(_ message: String) {
        feedbackResetWorkItem?.cancel()
        isShowingCaptureFeedback = true
        statusItem.button?.image = nil
        statusItem.button?.title = message

        let resetWorkItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isShowingCaptureFeedback = false
            self.statusItem.button?.title = ""
            self.statusItem.button?.image = self.lastSpeedImage
        }
        feedbackResetWorkItem = resetWorkItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.statusFlashDuration, execute: resetWorkItem)
    }

    private static let statusFlashDuration: TimeInterval = 1.2

    private static func confirmationLabel(for destinations: ScreenshotManager.Destinations) -> String {
        switch (destinations.contains(.file), destinations.contains(.clipboard)) {
        case (true, true): return "✓ Saved & Copied"
        case (true, false): return "✓ Saved"
        case (false, true): return "✓ Copied"
        case (false, false): return "✓ Done"
        }
    }

    /// Builds the settings window controller if it doesn't exist yet.
    /// Building it (buildContent(), all three panes, table view, icon
    /// PNGs read from disk, the whole Auto Layout pass) is real work done
    /// synchronously — cheap once already built (showWindow on an
    /// existing window is near-instant), but a visible hitch the first
    /// time it happens. Called both from a pre-warm shortly after launch
    /// and, as a fallback, from openSettingsWindow itself in case that
    /// pre-warm hasn't run yet (e.g. the user opens Settings within the
    /// first second after launch).
    @discardableResult
    /// The bare minimum for the app's spell as a regular, Dock-visible
    /// app: an app menu and a window menu, so the standard shortcuts work
    /// while the Settings window is up.
    private func buildMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Hide Tide", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Tide", action: #selector(quit), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        return mainMenu
    }

    private func makeSettingsWindowControllerIfNeeded() -> SettingsWindowController {
        if let existing = settingsWindowController {
            return existing
        }
        let controller = SettingsWindowController()
        controller.applyShortcutChange = { [weak self] action, combo in
            self?.applyShortcutChange(action: action, combo: combo) ?? false
        }
        controller.checkForUpdates = { [weak self] in
            self?.checkForUpdates(silent: false)
        }
        controller.onSpeedMeterSettingsChanged = { [weak self] in
            self?.applySpeedMeterSettingsChange()
        }
        controller.onScrollSettingsChanged = { [weak self] in
            self?.applyScrollSettingsChange()
        }
        controller.isScrollReversingActive = { [weak self] in
            self?.scrollDirectionManager.isRunning ?? false
        }
        controller.onVolumeKeySettingsChanged = { [weak self] in
            self?.applyVolumeKeySettingsChange()
        }
        controller.isVolumeKeyTapActive = { [weak self] in
            self?.volumeKeyManager.isRunning ?? false
        }
        controller.onCopySoundSettingsChanged = { [weak self] in
            self?.applyCopySoundSettingsChange()
        }
        controller.isCopySoundActive = { [weak self] in
            self?.copySoundManager.isRunning ?? false
        }
        controller.onKeyRemapSettingsChanged = { [weak self] in
            self?.keyRemapper.apply()
            self?.updateLockScreenHotKey()
        }
        controller.keyRemapStatus = { [weak self] in
            self?.keyRemapper.status ?? .off
        }
        controller.connectedKeyboards = { [weak self] in
            self?.keyRemapper.connectedKeyboards ?? []
        }
        controller.keyboardForSenderID = { [weak self] senderID in
            self?.keyRemapper.keyboard(forSenderID: senderID)
        }
        controller.setKeyRemapSuspended = { [weak self] isSuspended in
            self?.keyRemapper.isSuspended = isSuspended
        }
        controller.onWindowClose = {
            // Back to menu-bar-only once Settings is gone — but only on
            // the next run loop pass: windowWillClose fires while the
            // window is still on screen and the app still frontmost, and
            // switching policy at that point leaves the Dock tile behind
            // until something else happens to deactivate the app.
            // Deactivating right after is what actually retires the tile.
            DispatchQueue.main.async {
                NSApp.setActivationPolicy(.accessory)
                NSApp.deactivate()
            }
        }
        settingsWindowController = controller
        return controller
    }

    @objc private func openSettingsWindow() {
        let controller = makeSettingsWindowControllerIfNeeded()
        // Permission may have been granted (or revoked) since the window
        // was last open.
        controller.refreshScrollStatus()
        controller.refreshVolumeKeyStatus()
        controller.refreshCopySoundStatus()
        controller.refreshKeyboardPane()
        // The app is LSUIElement, so it normally has no Dock icon and no
        // menu bar at all. While Settings is open it becomes a regular
        // app: the window then shows up in the Dock and in ⌘-Tab like any
        // other, instead of being reachable only from the menu bar item.
        // Reverted in the window's onWindowClose.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// `silent`: on launch, say nothing if already up to date (no need to
    /// interrupt startup with an "up to date" alert). From a manual "Check
    /// for Updates…" click, always report the result either way.
    private func checkForUpdates(silent: Bool) {
        UpdateChecker.checkForUpdate { [weak self] update in
            DispatchQueue.main.async {
                guard self != nil else { return }

                guard let update else {
                    if !silent {
                        let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
                        let alert = NSAlert()
                        alert.messageText = "You're up to date"
                        alert.informativeText = "Tide \(currentVersion) is the latest version."
                        NSApp.activate(ignoringOtherApps: true)
                        alert.runModal()
                    }
                    return
                }

                let alert = NSAlert()
                alert.messageText = "Update Available"
                alert.informativeText = "Tide \(update.version) is available. Download and install now? Tide will quit and reopen automatically."
                alert.addButton(withTitle: "Update Now")
                alert.addButton(withTitle: "Later")
                NSApp.activate(ignoringOtherApps: true)
                guard alert.runModal() == .alertFirstButtonReturn else { return }

                UpdateInstaller.downloadAndInstall(from: update.downloadURL) { result in
                    DispatchQueue.main.async {
                        guard case .failure(let error) = result else { return } // success quits the app itself
                        let errorAlert = NSAlert()
                        errorAlert.messageText = "Update Failed"
                        errorAlert.informativeText = error.localizedDescription
                        errorAlert.runModal()
                    }
                }
            }
        }
    }

    /// (Re)registers the global hotkey currently stored for `action`, if any.
    @discardableResult
    private func registerHotKey(for action: ShortcutAction) -> Bool {
        if let id = hotKeyIDs.removeValue(forKey: action) {
            hotKeyManager.unregister(id: id)
        }

        guard let combo = ShortcutStore.combo(for: action) else { return true } // no shortcut assigned

        guard let id = hotKeyManager.register(combo: combo, handler: { [weak self] in
            self?.performCapture(action)
        }) else {
            return false
        }

        hotKeyIDs[action] = id
        return true
    }

    /// Applies a shortcut change requested from Settings: unregisters the
    /// old hotkey, tries to register the new one, and only persists it if
    /// that succeeds. On failure, restores whatever was previously
    /// registered.
    private func applyShortcutChange(action: ShortcutAction, combo: KeyCombo?) -> Bool {
        if let id = hotKeyIDs.removeValue(forKey: action) {
            hotKeyManager.unregister(id: id)
        }

        guard let combo else {
            ShortcutStore.setCombo(nil, for: action)
            refreshShortcutMenuItems()
            return true
        }

        guard let id = hotKeyManager.register(combo: combo, handler: { [weak self] in
            self?.performCapture(action)
        }) else {
            registerHotKey(for: action) // restore the previously active shortcut
            return false
        }

        hotKeyIDs[action] = id
        ShortcutStore.setCombo(combo, for: action)
        refreshShortcutMenuItems()
        return true
    }

    /// A key set to Lock Screen reaches the system as F20 (see
    /// RemappableKey.lockScreen), caught here with a plain Carbon hot key —
    /// no modifier, no Accessibility permission. Only claimed while some
    /// key is actually set to lock, so F20 is left alone otherwise.
    private func updateLockScreenHotKey() {
        let isWanted = KeyRemapStore.isEnabled && KeyRemapStore.hasLockScreenRemap
        if isWanted, lockScreenHotKeyID == nil {
            let standIn = KeyCombo(keyCode: RemappableKey.lockScreenStandInKeyCode, modifierFlags: [])
            lockScreenHotKeyID = hotKeyManager.register(combo: standIn) {
                ScreenLocker.lock()
            }
        } else if !isWanted, let id = lockScreenHotKeyID {
            hotKeyManager.unregister(id: id)
            lockScreenHotKeyID = nil
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
