import AppKit

/// A desktop size in points — what System Settings calls "looks like".
struct DisplaySize: Hashable {
    let width: Int
    let height: Int

    var label: String { "\(width) × \(height)" }

    /// The aspect ratio under the name it's sold as. Matched loosely
    /// because the names are loose: 1366×768 is "16:9" and 3440×1440 is
    /// "21:9", though neither divides out to that.
    var aspectLabel: String {
        let ratio = Double(max(width, height)) / Double(min(width, height))
        let known: [(Int, Int)] = [(16, 9), (16, 10), (4, 3), (5, 4), (3, 2), (21, 9), (32, 9), (17, 9)]
        let error = { (pair: (Int, Int)) in abs(ratio / (Double(pair.0) / Double(pair.1)) - 1) }
        guard let best = known.min(by: { error($0) < error($1) }), error(best) < 0.025 else {
            return String(format: width >= height ? "%.2f:1" : "1:%.2f", ratio)
        }
        return width >= height ? "\(best.0):\(best.1)" : "\(best.1):\(best.0)"
    }
}

/// Resolution, refresh rate and HiDPI for each display.
///
/// Anything the monitor offers by itself is an ordinary mode switch that
/// macOS remembers. HiDPI at a size it doesn't offer goes through a
/// VirtualDisplay instead, which only lasts as long as the app does — so
/// that choice is saved here and re-applied at launch and on reconnect.
///
/// Main thread only.
final class DisplayModeController {

    struct State {
        let size: DisplaySize
        let refreshRate: Double
        let isHiDPI: Bool
        let canChangeHiDPI: Bool
        let sizes: [DisplaySize]
        let refreshRates: [Double]
    }

    private struct Canvas {
        let virtual: VirtualDisplay
        let name: String
        let size: DisplaySize
        let refreshRate: Double
        /// What the monitor offers by itself, from before it started
        /// mirroring — see ownModes(of:).
        let monitorModes: [CGDisplayMode]
    }

    /// Virtual displays in use, by the real monitor showing each one.
    /// Static so DisplayInfo can tell them apart from real displays.
    private static var canvases: [CGDirectDisplayID: Canvas] = [:]

    static func isVirtual(_ id: CGDirectDisplayID) -> Bool {
        canvases.values.contains { $0.virtual.id == id }
    }

    /// The monitor's own name while it's showing a virtual display. A
    /// mirroring monitor has no NSScreen to ask.
    static func nameOfMonitorShowingVirtualDisplay(_ id: CGDirectDisplayID) -> String? {
        canvases[id]?.name
    }

    /// True while a virtual display is being brought up or taken down.
    private var isBusy = false
    /// Monitors HiDPI couldn't be restored on. Left alone until they're
    /// reconnected or the user asks again: every attempt changes the
    /// screen setup, which would trigger the next attempt.
    private var failedRestores: Set<CGDirectDisplayID> = []
    private var screenChangeObserver: NSObjectProtocol?
    private var reconcileWorkItem: DispatchWorkItem?

    // MARK: - Lifecycle

    func start() {
        guard DisplaySettingsStore.isEnabled else { return }
        screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleReconcile()
        }
        reconcile()
    }

    func shutDown() {
        reconcileWorkItem?.cancel()
        Self.canvases.removeAll()
    }

    private func scheduleReconcile() {
        reconcileWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in self?.reconcile() }
        reconcileWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: workItem)
    }

    /// Brings the virtual displays in line with what's plugged in.
    private func reconcile() {
        guard !isBusy else { return scheduleReconcile() }

        let online = Self.onlineDisplayIDs()
        failedRestores.formIntersection(online)

        for (id, canvas) in Self.canvases {
            if !online.contains(id) {
                // Left behind, it would be an invisible extra screen for
                // windows to get lost on.
                Self.canvases[id] = nil
            } else if CGDisplayMirrorsDisplay(id) != canvas.virtual.id, !mirror(canvas.virtual.id, on: id) {
                Self.canvases[id] = nil
                failedRestores.insert(id)
            }
        }

        // One at a time: bringing one up changes the screen setup, which
        // leads back here for the next.
        for info in DisplayInfo.onlineDisplays() where Self.canvases[info.id] == nil {
            guard !failedRestores.contains(info.id), supportsVirtualHiDPI(info),
                  let saved = DisplaySettingsStore.virtualHiDPI(for: info.persistenceKey)
            else { continue }
            showVirtualDisplay(on: info, size: saved.size, refreshRate: saved.refreshRate) { [weak self] succeeded in
                if !succeeded { self?.failedRestores.insert(info.id) }
                self?.scheduleReconcile()
            }
            return
        }
    }

    // MARK: - Reading

    func state(of info: DisplayInfo) -> State? {
        let modes = Self.ownModes(of: info.id)
        let canChangeHiDPI = supportsVirtualHiDPI(info)

        if let canvas = Self.canvases[info.id] {
            return State(
                size: canvas.size,
                refreshRate: canvas.refreshRate,
                isHiDPI: true,
                canChangeHiDPI: canChangeHiDPI,
                sizes: Self.sizes(in: modes),
                refreshRates: Self.rates(in: Self.panelModes(modes))
            )
        }

        guard let current = CGDisplayCopyDisplayMode(info.id) else { return nil }
        return State(
            size: current.size,
            refreshRate: current.refreshRate,
            isHiDPI: current.isHiDPI,
            canChangeHiDPI: canChangeHiDPI,
            // With HiDPI off, a size that only exists as HiDPI would
            // quietly turn it back on.
            sizes: Self.sizes(in: current.isHiDPI || !canChangeHiDPI ? modes : modes.filter { !$0.isHiDPI }),
            refreshRates: Self.rates(in: modes.filter {
                $0.size == current.size && $0.pixelWidth == current.pixelWidth
            })
        )
    }

    // MARK: - Changing

    func setSize(_ size: DisplaySize, of info: DisplayInfo) {
        guard let state = state(of: info), size != state.size else { return }
        change(info, size: size, refreshRate: state.refreshRate, hiDPI: state.isHiDPI, confirm: false)
    }

    func setRefreshRate(_ rate: Double, of info: DisplayInfo) {
        guard let state = state(of: info), !Self.isSameRate(rate, state.refreshRate) else { return }
        change(info, size: state.size, refreshRate: rate, hiDPI: state.isHiDPI, confirm: true)
    }

    func setHiDPI(_ isOn: Bool, of info: DisplayInfo) {
        guard let state = state(of: info), isOn != state.isHiDPI else { return }
        change(info, size: state.size, refreshRate: state.refreshRate, hiDPI: isOn, confirm: isOn)
    }

    /// - Parameter confirm: ask whether the picture is all right, and go
    ///   back unless the answer is yes — for the changes that can leave a
    ///   monitor or cable showing nothing.
    private func change(_ info: DisplayInfo, size: DisplaySize, refreshRate: Double, hiDPI: Bool, confirm: Bool) {
        guard !isBusy, let previous = state(of: info) else { return }
        failedRestores.remove(info.id)

        let finish: (Bool) -> Void = { [weak self] succeeded in
            guard let self else { return }
            guard succeeded else {
                self.apply(info, size: previous.size, refreshRate: previous.refreshRate, hiDPI: previous.isHiDPI) { _ in }
                self.reportFailure(on: info)
                return
            }
            guard confirm else { return self.save(info) }
            self.askToKeep(on: info) { keep in
                if keep {
                    self.save(info)
                } else {
                    self.apply(
                        info, size: previous.size, refreshRate: previous.refreshRate, hiDPI: previous.isHiDPI
                    ) { _ in self.save(info) }
                }
            }
        }
        apply(info, size: size, refreshRate: refreshRate, hiDPI: hiDPI, completion: finish)
    }

    private func save(_ info: DisplayInfo) {
        let canvas = Self.canvases[info.id]
        DisplaySettingsStore.setVirtualHiDPI(
            canvas.map { (size: $0.size, refreshRate: $0.refreshRate) },
            for: info.persistenceKey
        )
    }

    private func apply(
        _ info: DisplayInfo,
        size: DisplaySize,
        refreshRate: Double,
        hiDPI: Bool,
        completion: @escaping (Bool) -> Void
    ) {
        let hasOwnMode = Self.ownModes(of: info.id).contains { $0.size == size && $0.isHiDPI == hiDPI }
        if !hasOwnMode, hiDPI, supportsVirtualHiDPI(info) {
            showVirtualDisplay(on: info, size: size, refreshRate: refreshRate, completion: completion)
            return
        }

        removeCanvas(of: info.id) { [weak self] in
            guard let self else { return }
            self.wait(until: {
                self.setMode(of: info.id, closestTo: refreshRate) { modes in
                    let matching = modes.filter { $0.size == size && $0.isHiDPI == hiDPI }
                    if !matching.isEmpty { return matching }
                    // Turning HiDPI off at a size that only exists as
                    // HiDPI lands on the panel's own resolution.
                    return hiDPI ? modes.filter { $0.size == size } : Self.panelModes(modes)
                }
            }, then: completion)
        }
    }

    // MARK: - Virtual displays

    /// Not for the built-in panel, which is Retina already, nor for a
    /// rotated monitor, where mirroring brings its own rotation along.
    private func supportsVirtualHiDPI(_ info: DisplayInfo) -> Bool {
        !info.isBuiltIn && VirtualDisplay.isAvailable && CGDisplayRotation(info.id) == 0
    }

    private func showVirtualDisplay(
        on info: DisplayInfo,
        size: DisplaySize,
        refreshRate: Double,
        completion: @escaping (Bool) -> Void
    ) {
        // Read before the old canvas goes: a monitor halfway out of a
        // mirroring setup reports no modes at all.
        let modes = Self.ownModes(of: info.id)
        guard let panelMode = Self.closest(to: refreshRate, in: Self.panelModes(modes)) else { return completion(false) }
        let rate = panelMode.refreshRate > 0 ? panelMode.refreshRate : 60

        removeCanvas(of: info.id) { [weak self] in
            guard let self, let virtual = VirtualDisplay(
                name: info.name,
                size: size,
                refreshRate: rate,
                millimeters: CGDisplayScreenSize(info.id),
                serial: info.vendorNumber &* 31 &+ info.modelNumber &* 17 &+ info.serialNumber &+ 1
            ) else { return completion(false) }

            Self.canvases[info.id] = Canvas(
                virtual: virtual, name: info.name, size: size, refreshRate: rate, monitorModes: modes
            )
            self.wait(until: {
                Self.onlineDisplayIDs().contains(virtual.id)
                    && self.setMode(of: info.id, closestTo: rate, from: Self.panelModes)
                    && self.mirror(virtual.id, on: info.id)
            }) { succeeded in
                if !succeeded { Self.canvases[info.id] = nil }
                completion(succeeded)
            }
        }
    }

    /// Switches a monitor to the best of the modes `pick` leaves over.
    ///
    /// The modes are looked up on every call: macOS rejects changes made
    /// too soon after a mirroring setup, so this gets retried (see `wait`),
    /// and modes from before the change may no longer be valid.
    private func setMode(
        of id: CGDirectDisplayID,
        closestTo rate: Double,
        from pick: ([CGDisplayMode]) -> [CGDisplayMode]
    ) -> Bool {
        guard let mode = Self.closest(to: rate, in: pick(Self.usableModes(of: id))) else { return false }
        if let current = CGDisplayCopyDisplayMode(id), current.size == mode.size,
           current.isHiDPI == mode.isHiDPI, Self.isSameRate(current.refreshRate, mode.refreshRate) {
            return true
        }
        return configure(.permanently) { CGConfigureDisplayWithDisplayMode($0, id, mode, nil) }
    }

    /// Takes down the virtual display a monitor is showing, if any, and
    /// carries on once the monitor stands on its own again.
    private func removeCanvas(of id: CGDirectDisplayID, then next: @escaping () -> Void) {
        guard let virtualID = Self.canvases[id]?.virtual.id else { return next() }
        Self.canvases[id] = nil
        wait(until: {
            !Self.onlineDisplayIDs().contains(virtualID)
                && CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay
                && !Self.usableModes(of: id).isEmpty
        }) { _ in next() }
    }

    /// The window server applies display changes in its own time, so
    /// `isReady` — a check, or the change itself — is tried until it works.
    /// Gives up after three seconds, reporting false.
    ///
    /// A timer rather than the main queue, so the modal question that may
    /// follow doesn't hold the main queue up.
    private func wait(until isReady: @escaping () -> Bool, then next: @escaping (Bool) -> Void) {
        isBusy = true
        var attemptsLeft = 30
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] timer in
            attemptsLeft -= 1
            let ready = isReady()
            guard ready || attemptsLeft <= 0 else { return }
            timer.invalidate()
            self?.isBusy = false
            next(ready)
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Puts the virtual display where the monitor was — so the main display
    /// stays the main one — and has the monitor show it. For this app only:
    /// a leftover mirroring setup should never outlive Tide.
    private func mirror(_ virtualID: CGDirectDisplayID, on id: CGDirectDisplayID) -> Bool {
        let origin = CGDisplayBounds(id).origin
        return configure(.forAppOnly) { config in
            let moved = CGConfigureDisplayOrigin(config, virtualID, Int32(origin.x), Int32(origin.y))
            guard moved == .success else { return moved }
            return CGConfigureDisplayMirrorOfDisplay(config, id, virtualID)
        }
    }

    private func configure(_ option: CGConfigureOption, _ body: (CGDisplayConfigRef) -> CGError) -> Bool {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        let status = body(config)
        guard status == .success else {
            CGCancelDisplayConfiguration(config)
            NSLog("Tide: display configuration rejected (\(status.rawValue))")
            return false
        }
        let completed = CGCompleteDisplayConfiguration(config, option)
        if completed != .success { NSLog("Tide: display configuration failed (\(completed.rawValue))") }
        return completed == .success
    }

    // MARK: - Asking

    private static let confirmationSeconds = 15

    private func askToKeep(on info: DisplayInfo, completion: @escaping (Bool) -> Void) {
        // Off the main queue for the same reason as the timer above, and
        // after the menu that started this has closed.
        RunLoop.main.perform {
            var secondsLeft = Self.confirmationSeconds
            let alert = NSAlert()
            alert.messageText = "Keep these display settings?"
            let updateText = {
                alert.informativeText = "“\(info.name)” goes back to its previous settings in \(secondsLeft) seconds."
            }
            updateText()
            // Going back is the default, so Return is safe on a screen
            // that can't be read.
            alert.addButton(withTitle: "Revert")
            alert.addButton(withTitle: "Keep")

            let timer = Timer(timeInterval: 1, repeats: true) { _ in
                secondsLeft -= 1
                if secondsLeft <= 0 { NSApp.abortModal() } else { updateText() }
            }
            RunLoop.main.add(timer, forMode: .common)
            NSApp.activate(ignoringOtherApps: true)
            let response = alert.runModal()
            timer.invalidate()
            completion(response == .alertSecondButtonReturn)
        }
    }

    private func reportFailure(on info: DisplayInfo) {
        RunLoop.main.perform {
            let alert = NSAlert()
            alert.messageText = "Couldn’t change “\(info.name)”"
            alert.informativeText = "macOS didn’t accept these display settings, so the previous ones were put back."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    // MARK: - Modes

    private static func onlineDisplayIDs() -> Set<CGDirectDisplayID> {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Set(ids.prefix(Int(count)))
    }

    /// What a monitor offers by itself. While it's mirroring, macOS adds
    /// the virtual display's mode to its list, which would pass for a HiDPI
    /// mode of its own that vanishes once the mirroring stops.
    private static func ownModes(of id: CGDirectDisplayID) -> [CGDisplayMode] {
        canvases[id]?.monitorModes ?? usableModes(of: id)
    }

    private static func usableModes(of id: CGDirectDisplayID) -> [CGDisplayMode] {
        // Without this option the list leaves out the 1x or 2x twin of a
        // size that exists as both.
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        let modes = CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] ?? []
        return modes.filter { $0.isUsableForDesktopGUI() }
    }

    /// The modes at the panel's own resolution, pixel for pixel.
    private static func panelModes(_ modes: [CGDisplayMode]) -> [CGDisplayMode] {
        let plain = modes.filter { !$0.isHiDPI }
        let native = plain.filter { $0.ioFlags & UInt32(kDisplayModeNativeFlag) != 0 }
        let pool = native.isEmpty ? plain : native
        guard let size = pool.map(\.size).max(by: { $0.width * $0.height < $1.width * $1.height }) else { return [] }
        return plain.filter { $0.size == size }
    }

    /// Largest first.
    private static func sizes(in modes: [CGDisplayMode]) -> [DisplaySize] {
        Set(modes.map(\.size)).sorted { ($0.width, $0.height) > ($1.width, $1.height) }
    }

    /// Fastest first.
    private static func rates(in modes: [CGDisplayMode]) -> [Double] {
        modes.map(\.refreshRate).filter { $0 > 0 }.sorted(by: >).reduce(into: []) { result, rate in
            if let last = result.last, isSameRate(last, rate) { return }
            result.append(rate)
        }
    }

    private static func closest(to rate: Double, in modes: [CGDisplayMode]) -> CGDisplayMode? {
        modes.min { abs($0.refreshRate - rate) < abs($1.refreshRate - rate) }
    }

    /// Tight enough to keep 59.94 and 60 apart.
    static func isSameRate(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.02 }
}

private extension CGDisplayMode {
    var size: DisplaySize { DisplaySize(width: width, height: height) }
    var isHiDPI: Bool { pixelWidth > width }
}
