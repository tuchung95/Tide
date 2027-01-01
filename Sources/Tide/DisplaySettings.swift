import Foundation

/// Persisted display settings — same shape as ScrollSettingsStore and
/// SpeedMeterSettingsStore.
///
/// Deliberately narrow: of the brightness and volume values, only the
/// *software-dimmed* brightness is stored.
/// The built-in panel's brightness is remembered by macOS, and a DDC
/// monitor keeps brightness and volume in its own firmware, so saving
/// those here and re-applying them at launch would do nothing useful and
/// actively fight the keyboard's brightness keys and the monitor's own
/// buttons. A gamma ramp is the one thing that genuinely evaporates when
/// the app quits or the display is replugged.
///
/// Keyed by DisplayInfo.persistenceKey rather than CGDirectDisplayID,
/// which is only stable within one boot (see DisplayInfo).
enum DisplaySettingsStore {

    private static let defaults = UserDefaults.standard
    private static let isEnabledKey = "Display.isEnabled"
    private static let forceGammaKey = "Display.forceGamma"
    private static let useVolumeKeysKey = "Display.useVolumeKeys"
    private static let gammaBrightnessKeyPrefix = "Display.brightness."
    private static let colorMatchKeyPrefix = "Display.colorMatch."
    private static let importedProfileKeyPrefix = "Display.importedProfile."
    private static let virtualHiDPIKeyPrefix = "Display.hiDPI."

    /// Master switch for the whole Displays section of the menu. On by
    /// default: unlike the scroll reversal, nothing here needs a
    /// permission grant, so there's no reason to make the user opt in.
    static var isEnabled: Bool {
        get { defaults.object(forKey: isEnabledKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: isEnabledKey) }
    }

    /// Whether the keyboard's volume keys should drive an external
    /// monitor's speakers when macOS can't (see MonitorVolumeKeyManager).
    ///
    /// Off by default: it needs the Accessibility permission, so — like
    /// ScrollSettingsStore.isEnabled — the app only asks once the user has
    /// actually asked for the feature.
    static var useVolumeKeys: Bool {
        get { defaults.object(forKey: useVolumeKeysKey) as? Bool ?? false }
        set { defaults.set(newValue, forKey: useVolumeKeysKey) }
    }

    /// Debug escape hatch: routes every external display through the gamma
    /// dimmer even when DDC works, so the fallback path can be exercised
    /// on a machine that has a well-behaved monitor attached (or, on a
    /// laptop-only machine, so it can be tested at all).
    ///
    ///     defaults write com.tide.menubar Display.forceGamma -bool YES
    static var forceGamma: Bool {
        defaults.bool(forKey: forceGammaKey)
    }

    /// Last software-dimmed brightness for this display, 0…1, or nil if it
    /// has never been dimmed — in which case the display is left alone.
    static func gammaBrightness(for key: String) -> Float? {
        guard let value = defaults.object(forKey: gammaBrightnessKeyPrefix + key) as? Double else { return nil }
        return Float(min(max(value, 0), 1))
    }

    static func setGammaBrightness(_ value: Float, for key: String) {
        defaults.set(Double(min(max(value, 0), 1)), forKey: gammaBrightnessKeyPrefix + key)
    }

    /// The colour match made for this display, stored for the same reason
    /// as the gamma value: it's part of the same ramp.
    static func colorMatch(for key: String) -> ColorMatch {
        guard let saved = defaults.dictionary(forKey: colorMatchKeyPrefix + key) as? [String: Double] else {
            return .neutral
        }
        func value(_ name: String) -> Float { Float(min(max(saved[name] ?? 0, -1), 1)) }
        return ColorMatch(warmth: value("warmth"), tint: value("tint"), midtones: value("midtones"))
    }

    static func setColorMatch(_ match: ColorMatch, for key: String) {
        guard match != .neutral else { return defaults.removeObject(forKey: colorMatchKeyPrefix + key) }
        defaults.set([
            "warmth": Double(match.warmth), "tint": Double(match.tint), "midtones": Double(match.midtones)
        ], forKey: colorMatchKeyPrefix + key)
    }

    /// The colour profile last imported for this display, so the menu can
    /// offer it again. Whether it's in use is macOS's to remember.
    static func importedProfile(for key: String) -> URL? {
        defaults.string(forKey: importedProfileKeyPrefix + key).map { URL(fileURLWithPath: $0) }
    }

    static func setImportedProfile(_ url: URL, for key: String) {
        defaults.set(url.path, forKey: importedProfileKeyPrefix + key)
    }

    /// The HiDPI setup Tide has to recreate for this display, or nil if it
    /// has none. Stored for the same reason as the gamma value: it goes
    /// away with the app (see DisplayModeController). Modes the monitor
    /// offers by itself are remembered by macOS.
    static func virtualHiDPI(for key: String) -> (size: DisplaySize, refreshRate: Double)? {
        guard let saved = defaults.dictionary(forKey: virtualHiDPIKeyPrefix + key),
              let width = saved["width"] as? Int, let height = saved["height"] as? Int,
              width > 0, height > 0, let refreshRate = saved["refreshRate"] as? Double
        else { return nil }
        return (DisplaySize(width: width, height: height), refreshRate)
    }

    static func setVirtualHiDPI(_ value: (size: DisplaySize, refreshRate: Double)?, for key: String) {
        defaults.set(value.map {
            ["width": $0.size.width, "height": $0.size.height, "refreshRate": $0.refreshRate] as [String: Any]
        }, forKey: virtualHiDPIKeyPrefix + key)
    }
}
