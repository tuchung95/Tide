import AppKit

/// Matching an external display's colours to a MacBook's, or to another
/// external display's, by eye.
///
/// The same card of samples fills both screens, and the sliders on the
/// external one change its colour ramp until the two look alike. It has to
/// be done by eye: nothing in the Mac can see what a monitor really puts
/// out.
///
/// The MacBook doesn't have to be the Mac the monitor is plugged into.
/// Tide on a MacBook standing next to it can show the card by itself — see
/// showReference().
///
/// An external reference that has a profile made by measuring it gives the
/// sliders a head start: see ColorMatch.estimate.
final class ColorMatchController: NSObject {

    /// Fired after the cards are gone, whether or not anything was saved.
    var onFinish: (() -> Void)?

    private struct Session {
        let info: DisplayInfo
        /// nil for the MacBook.
        let reference: DisplayInfo?
        let originalBrightness: Float
        let window: CardWindow
    }

    private let displayController: DisplayController
    private var session: Session?
    private var referenceWindow: CardWindow?
    private var screenChangeObserver: NSObjectProtocol?
    private var previousApp: NSRunningApplication?

    private let brightnessSlider = NSSlider()
    private let warmthSlider = NSSlider()
    private let tintSlider = NSSlider()
    private let midtonesSlider = NSSlider()

    init(displayController: DisplayController) {
        self.displayController = displayController
        super.init()
        for slider in [brightnessSlider, warmthSlider, tintSlider, midtonesSlider] {
            slider.minValue = slider === brightnessSlider ? 0 : -1
            slider.maxValue = 1
            slider.isContinuous = true
            slider.target = self
            slider.action = slider === brightnessSlider ? #selector(brightnessMoved) : #selector(matchMoved)
            slider.widthAnchor.constraint(equalToConstant: 260).isActive = true
        }
    }

    // MARK: - Starting and finishing

    /// Starts matching `info`'s display to `reference`, or to the MacBook
    /// if that's nil.
    func begin(on info: DisplayInfo, matching reference: DisplayInfo? = nil) {
        close()
        guard let screen = Self.screen(showing: info.id),
              let display = displayController.displays.first(where: { $0.info.id == info.id })
        else { return }

        // Only a display without a match yet gets the head start: one made
        // by eye is better than anything worked out.
        let saved = displayController.colorMatch(for: info)
        let estimate = saved == .neutral ? reference.flatMap { self.estimate(for: info, like: $0) } : nil
        let match = estimate ?? saved
        brightnessSlider.floatValue = display.brightness
        warmthSlider.floatValue = match.warmth
        tintSlider.floatValue = match.tint
        midtonesSlider.floatValue = match.midtones

        let controls = makeControls(for: info, matching: reference, isEstimated: estimate != nil)
        let window = CardWindow(footer: controls, takesKeyboard: true)
        session = Session(
            info: info, reference: reference, originalBrightness: display.brightness, window: window
        )
        if estimate != nil { matchMoved() }
        window.cover(screen)
        updateReference()
        takeFocus(window)
    }

    /// Without a measured profile on the reference there's nothing to work
    /// from: what monitors claim about their own colours is no better than
    /// leaving the sliders alone.
    private func estimate(for info: DisplayInfo, like reference: DisplayInfo) -> ColorMatch? {
        guard DisplayProfile.custom(for: reference.id) != nil,
              let light = DisplayLight(displayID: info.id),
              let referenceLight = DisplayLight(displayID: reference.id)
        else { return nil }
        return ColorMatch.estimate(
            for: light, like: referenceLight, adjustedBy: displayController.colorMatch(for: reference)
        )
    }

    /// Fills this MacBook's own screen with the card, to match a monitor on
    /// another Mac against.
    func showReference() {
        close()
        guard let screen = Self.builtInScreen else { return }
        let window = CardWindow(footer: makeReferenceFooter(standsAlone: true), takesKeyboard: true)
        referenceWindow = window
        window.cover(screen)
        takeFocus(window)
    }

    private func takeFocus(_ window: NSWindow) {
        previousApp = NSWorkspace.shared.frontmostApplication
        screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.screensChanged()
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func close() {
        guard session != nil || referenceWindow != nil else { return }
        if let observer = screenChangeObserver { NotificationCenter.default.removeObserver(observer) }
        screenChangeObserver = nil
        session?.window.orderOut(nil)
        session = nil
        referenceWindow?.orderOut(nil)
        referenceWindow = nil
        // Tide has no window of its own to fall back on, so without this
        // the keyboard would be left talking to nothing.
        if let previousApp, previousApp != .current { previousApp.activate(options: []) }
        previousApp = nil
        onFinish?()
    }

    @objc private func save() {
        guard let session else { return }
        displayController.saveColorMatch(currentMatch, for: session.info)
        close()
    }

    @objc private func cancel() {
        if let session, displayController.displays.contains(where: { $0.info.id == session.info.id }) {
            displayController.previewColorMatch(nil, on: session.info)
            if brightnessSlider.floatValue != session.originalBrightness {
                displayController.setBrightness(session.originalBrightness, forDisplayID: session.info.id)
            }
        }
        close()
    }

    // MARK: - Screens

    /// A MacBook's lid opening or closing mid-way, or the reference monitor
    /// coming or going, brings its card along or takes it away; losing the monitor itself ends the match.
    private func screensChanged() {
        if let session {
            guard let screen = Self.screen(showing: session.info.id) else { return cancel() }
            session.window.cover(screen)
            updateReference()
        } else if let screen = Self.builtInScreen {
            referenceWindow?.cover(screen)
        } else {
            close()
        }
    }

    private func updateReference() {
        let screen = session?.reference.map { Self.screen(showing: $0.id) } ?? Self.builtInScreen
        guard let screen else {
            referenceWindow?.orderOut(nil)
            referenceWindow = nil
            return
        }
        let window = referenceWindow
            ?? CardWindow(footer: makeReferenceFooter(standsAlone: false), takesKeyboard: false)
        referenceWindow = window
        window.cover(screen)
    }

    /// While a monitor shows Tide's HiDPI canvas it has no screen of its
    /// own, only the one it mirrors.
    private static func screen(showing id: CGDirectDisplayID) -> NSScreen? {
        let mirrored = CGDisplayMirrorsDisplay(id)
        let shown = mirrored == kCGNullDirectDisplay ? id : mirrored
        return NSScreen.screens.first { displayID(of: $0) == shown }
    }

    private static var builtInScreen: NSScreen? {
        NSScreen.screens.first { displayID(of: $0).map { CGDisplayIsBuiltin($0) != 0 } ?? false }
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    // MARK: - Controls

    private var currentMatch: ColorMatch {
        ColorMatch(
            warmth: warmthSlider.floatValue, tint: tintSlider.floatValue, midtones: midtonesSlider.floatValue
        )
    }

    @objc private func brightnessMoved() {
        guard let session else { return }
        displayController.setBrightness(brightnessSlider.floatValue, forDisplayID: session.info.id)
    }

    @objc private func matchMoved() {
        guard let session else { return }
        displayController.previewColorMatch(currentMatch, on: session.info)
    }

    /// Only the colours: brightness is the display's own setting, and has
    /// no "original" to go back to other than Cancel's.
    @objc private func reset() {
        for slider in [warmthSlider, tintSlider, midtonesSlider] { slider.floatValue = 0 }
        matchMoved()
    }

    private func makeControls(
        for info: DisplayInfo, matching reference: DisplayInfo?, isEstimated: Bool
    ) -> NSView {
        let hint: String
        if let reference {
            hint = (isEstimated ? "Warmth and Tint start from the color profile of “\(reference.name)”. " : "")
                + "Turn off Night Shift first."
        } else {
            hint = "If the MacBook is a separate Mac, choose Show Color Reference in Tide’s menu there. Turn off True Tone and Night Shift first."
        }
        let text = Self.makeText(
            title: "Match “\(info.name)” to \(reference.map { "“\($0.name)”" } ?? "the MacBook")",
            body: "Work from the top slider down until the card looks the same on both screens: brightness and warmth on the white, midtones on the greys.\n\n\(hint)"
        )

        let rows: [(String, String, NSSlider, String)] = [
            ("Brightness", "Darker", brightnessSlider, "Brighter"),
            ("Warmth", "Cooler", warmthSlider, "Warmer"),
            ("Tint", "Greener", tintSlider, "Pinker"),
            ("Midtones", "Darker", midtonesSlider, "Lighter")
        ]
        let grid = NSGridView(views: rows.map { name, low, slider, high in
            slider.setAccessibilityLabel(name)
            return [NSTextField(labelWithString: name), Self.makeEndLabel(low), slider, Self.makeEndLabel(high)]
        })
        grid.rowSpacing = 14
        grid.columnSpacing = 10
        grid.rowAlignment = .none
        grid.column(at: 1).xPlacement = .trailing
        for index in 0..<grid.numberOfRows { grid.row(at: index).yPlacement = .center }
        // Otherwise the text next to it stretches the grid, unevenly.
        grid.setContentHuggingPriority(.required, for: .vertical)

        let done = NSButton(title: "Done", target: self, action: #selector(save))
        done.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let reset = NSButton(title: "Reset Colors", target: self, action: #selector(reset))
        let buttons = NSStackView(views: [done, cancel, reset])
        buttons.orientation = .vertical
        buttons.spacing = 10
        for button in [done, cancel, reset] {
            button.widthAnchor.constraint(equalToConstant: 110).isActive = true
        }

        let footer = NSStackView(views: [text, grid, buttons])
        footer.spacing = 36
        return footer
    }

    private func makeReferenceFooter(standsAlone: Bool) -> NSView {
        let text = Self.makeText(
            title: "Reference",
            body: "Leave this screen as it is and adjust the monitor until the card looks the same on both. Turn off True Tone and Night Shift first."
        )
        guard standsAlone else { return text }
        let close = NSButton(title: "Close", target: self, action: #selector(cancel))
        close.keyEquivalent = "\u{1b}"
        let footer = NSStackView(views: [text, close])
        footer.spacing = 36
        return footer
    }

    private static func makeText(title: String, body: String) -> NSView {
        let titleLabel = NSTextField(wrappingLabelWithString: title)
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        let bodyLabel = NSTextField(wrappingLabelWithString: body)
        bodyLabel.font = .systemFont(ofSize: 12)
        bodyLabel.textColor = .secondaryLabelColor
        for label in [titleLabel, bodyLabel] {
            label.isSelectable = false
            label.widthAnchor.constraint(equalToConstant: 290).isActive = true
        }
        let stack = NSStackView(views: [titleLabel, bodyLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        return stack
    }

    private static func makeEndLabel(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        return label
    }
}

/// A borderless window that covers one whole screen, menu bar and Dock
/// included, so nothing else on it colours the comparison.
private final class CardWindow: NSWindow {

    private let takesKeyboard: Bool

    init(footer: NSView, takesKeyboard: Bool) {
        self.takesKeyboard = takesKeyboard
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .mainMenu + 1
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = ColorCardView(footer: footer)
    }

    override var canBecomeKey: Bool { takesKeyboard }

    func cover(_ screen: NSScreen) {
        setFrame(screen.frame, display: true)
        orderFrontRegardless()
    }
}
