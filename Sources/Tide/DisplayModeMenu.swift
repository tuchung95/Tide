import AppKit

/// The HiDPI, Resolution and Refresh Rate items of one display in the
/// menu bar menu.
final class DisplayModeMenu: NSObject {

    let items: [NSMenuItem]

    private let info: DisplayInfo
    private let controller: DisplayModeController
    private let hiDPIItem = NSMenuItem(title: "HiDPI", action: #selector(toggleHiDPI(_:)), keyEquivalent: "")
    private let resolutionItem = NSMenuItem(title: "Resolution", action: nil, keyEquivalent: "")
    private let refreshRateItem = NSMenuItem(title: "Refresh Rate", action: nil, keyEquivalent: "")

    init(info: DisplayInfo, controller: DisplayModeController) {
        self.info = info
        self.controller = controller
        items = [hiDPIItem, resolutionItem, refreshRateItem]
        super.init()

        let symbols = ["textformat.size", "display", "arrow.triangle.2.circlepath"]
        for (item, symbol) in zip(items, symbols) {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: item.title)
        }
        hiDPIItem.target = self
        for item in [resolutionItem, refreshRateItem] {
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            item.submenu = submenu
        }
        refresh()
    }

    /// Called whenever the menu opens: System Settings can change all of
    /// this too.
    func refresh() {
        guard let state = controller.state(of: info) else {
            items.forEach { $0.isHidden = true }
            return
        }

        hiDPIItem.isHidden = !state.canChangeHiDPI
        hiDPIItem.state = state.isHiDPI ? .on : .off

        resolutionItem.isHidden = state.sizes.count < 2
        fillResolutions(state)

        refreshRateItem.isHidden = state.refreshRates.count < 2
        refreshRateItem.submenu?.items = state.refreshRates.map { rate in
            makeChoice(
                Self.label(forRate: rate),
                value: rate,
                isOn: DisplayModeController.isSameRate(rate, state.refreshRate),
                action: #selector(chooseRefreshRate(_:))
            )
        }
    }

    /// Grouped by aspect ratio, the ratio in use first.
    private func fillResolutions(_ state: DisplayModeController.State) {
        let current = state.size.aspectLabel
        var ratios: [String] = []
        for ratio in state.sizes.map(\.aspectLabel) where !ratios.contains(ratio) { ratios.append(ratio) }
        ratios = ratios.filter { $0 == current } + ratios.filter { $0 != current }

        var choices: [NSMenuItem] = []
        for ratio in ratios {
            if !choices.isEmpty { choices.append(.separator()) }
            let header = NSMenuItem(title: ratio, action: nil, keyEquivalent: "")
            header.isEnabled = false
            choices.append(header)
            choices += state.sizes.filter { $0.aspectLabel == ratio }.map { size in
                makeChoice(size.label, value: size, isOn: size == state.size, action: #selector(chooseResolution(_:)))
            }
        }
        resolutionItem.submenu?.items = choices
    }

    private func makeChoice(_ title: String, value: Any, isOn: Bool, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        item.state = isOn ? .on : .off
        return item
    }

    private static func label(forRate rate: Double) -> String {
        let isWhole = abs(rate - rate.rounded()) < 0.005
        return String(format: isWhole ? "%.0f Hz" : "%.2f Hz", rate)
    }

    @objc private func toggleHiDPI(_ sender: NSMenuItem) {
        controller.setHiDPI(sender.state != .on, of: info)
    }

    @objc private func chooseResolution(_ sender: NSMenuItem) {
        guard let size = sender.representedObject as? DisplaySize else { return }
        controller.setSize(size, of: info)
    }

    @objc private func chooseRefreshRate(_ sender: NSMenuItem) {
        guard let rate = sender.representedObject as? Double else { return }
        controller.setRefreshRate(rate, of: info)
    }
}
