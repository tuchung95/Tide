import AppKit
import UniformTypeIdentifiers

/// The Color Profile item of one monitor in the menu bar menu: bring in a
/// profile made by measuring it, and switch between that and its own.
final class ColorProfileMenu: NSObject {

    let item = NSMenuItem(title: "Color Profile", action: nil, keyEquivalent: "")

    private let info: DisplayInfo

    init(info: DisplayInfo) {
        self.info = info
        super.init()
        item.image = NSImage(systemSymbolName: "swatchpalette", accessibilityDescription: item.title)
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        item.submenu = submenu
        refresh()
    }

    /// Called whenever the menu opens: System Settings can change this too.
    func refresh() {
        let current = DisplayProfile.custom(for: info.id)
        var choices = [makeChoice("macOS Default", isOn: current == nil, action: #selector(useDefault))]
        if let imported {
            choices.append(makeChoice(
                imported.deletingPathExtension().lastPathComponent,
                isOn: current?.path == imported.path,
                action: #selector(useImported)
            ))
        }
        choices.append(.separator())
        choices.append(makeChoice("Import…", isOn: false, action: #selector(importProfile)))
        item.submenu?.items = choices
    }

    /// The last profile imported for this monitor, if it's still there.
    private var imported: URL? {
        DisplaySettingsStore.importedProfile(for: info.persistenceKey)
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    private func makeChoice(_ title: String, isOn: Bool, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = isOn ? .on : .off
        return item
    }

    // MARK: - Actions

    @objc private func useDefault() {
        if !DisplayProfile.setCustom(nil, for: info.id) { report(ColorProfile.ImportError.notApplied) }
    }

    @objc private func useImported() {
        guard let imported else { return }
        if !DisplayProfile.setCustom(imported, for: info.id) { report(ColorProfile.ImportError.notApplied) }
    }

    @objc private func importProfile() {
        let simplify = NSButton(checkboxWithTitle: "Leave out the lookup table (recommended)", target: nil, action: nil)
        simplify.state = .on
        simplify.toolTip = "Some detailed profiles don’t display correctly in macOS. This keeps their calibration and measured colors in a simpler form."
        let options = NSStackView(views: [simplify])
        options.edgeInsets = NSEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)

        let panel = NSOpenPanel()
        panel.message = "Choose a color profile for “\(info.name)”: an .icc or .icm file, or a .zip from DisplayCAL."
        panel.prompt = "Import"
        panel.allowedContentTypes = ["icc", "icm", "zip"].compactMap { UTType(filenameExtension: $0) }
        panel.accessoryView = options
        panel.isAccessoryViewDisclosed = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let file = panel.url else { return }

        do {
            let profile = try ColorProfile(contentsOf: file)
            if profile.isForAnotherModel(than: info), !confirmOtherModel(profile) { return }
            let saved = try profile.install(simplified: simplify.state == .on)
            guard DisplayProfile.setCustom(saved, for: info.id) else { throw ColorProfile.ImportError.notApplied }
            DisplaySettingsStore.setImportedProfile(saved, for: info.persistenceKey)
        } catch {
            report(error)
        }
    }

    private func confirmOtherModel(_ profile: ColorProfile) -> Bool {
        let alert = NSAlert()
        alert.messageText = "This profile was made for another monitor"
        alert.informativeText = "“\(profile.name)” doesn’t match “\(info.name)”, so its colors will probably be off."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Use Anyway")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func report(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn’t use this color profile"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
