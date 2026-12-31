import ColorSync
import CoreGraphics
import Foundation

/// The colour ramp the GPU runs every pixel through on its way to an
/// external display. Two features share it, so both go through here and
/// neither can overwrite the other:
///
/// - Last-resort brightness for displays that don't answer DDC — cheap
///   HDMI panels, most TVs, and anything behind a DisplayPort hub or KVM
///   that eats the I2C channel. The picture gets darker while the panel
///   keeps burning the same amount of light, which costs contrast in the
///   shadows, so it's only used when the real thing isn't available.
/// - The colour match made by eye against a MacBook (see ColorMatch).
enum GammaRamp {

    struct Adjustment: Equatable {
        /// 0…1, in the same units as every other brightness transport.
        var brightness: Float = 1
        var colorMatch = ColorMatch.neutral
    }

    /// What each display is set to. Needed because releasing one display
    /// resets them all — see `release` — and because macOS drops every
    /// ramp by itself when the screen setup changes.
    private static var adjustments: [CGDirectDisplayID: Adjustment] = [:]

    /// A ramp can only scale *down* from what the panel is already
    /// showing, so 100% is "untouched". The floor stops at 25% rather than
    /// 0% because a fully black screen would leave the user with no way to
    /// see the menu they'd need to undo it.
    private static let minimumFactor: Float = 0.25

    static func set(_ adjustment: Adjustment, displayID: CGDirectDisplayID) {
        // A display Tide has never touched stays untouched.
        guard adjustments[displayID] != nil || adjustment != Adjustment() else { return }
        adjustments[displayID] = adjustment
        install(adjustment, displayID: displayID)
    }

    static func setBrightness(_ brightness: Float, displayID: CGDirectDisplayID) {
        var adjustment = adjustments[displayID] ?? Adjustment()
        adjustment.brightness = min(max(brightness, 0), 1)
        set(adjustment, displayID: displayID)
    }

    static func setColorMatch(_ colorMatch: ColorMatch, displayID: CGDirectDisplayID) {
        var adjustment = adjustments[displayID] ?? Adjustment()
        adjustment.colorMatch = colorMatch
        set(adjustment, displayID: displayID)
    }

    /// Puts back ramps macOS has dropped, which it does on every change to
    /// the screen setup and on some wakes.
    static func reapply() {
        for (id, adjustment) in adjustments where CGDisplayIsOnline(id) != 0 {
            install(adjustment, displayID: id)
        }
    }

    /// Puts one display's ramp back to the system's own profile.
    static func release(displayID: CGDirectDisplayID) {
        guard adjustments.removeValue(forKey: displayID) != nil else { return }
        // This has no per-display form: it resets every display, including
        // any others Tide is still adjusting.
        CGDisplayRestoreColorSyncSettings()
        reapply()
    }

    /// Called on quit: a gamma ramp survives the process that set it, so
    /// skipping this would leave the user staring at a permanently dim
    /// screen with no app left to fix it.
    static func releaseAll() {
        guard !adjustments.isEmpty else { return }
        adjustments.removeAll()
        CGDisplayRestoreColorSyncSettings()
    }

    private static func install(_ adjustment: Adjustment, displayID: CGDirectDisplayID) {
        let channels = ramp(for: adjustment, over: profileRamp(displayID: displayID))
        let status = CGSetDisplayTransferByTable(
            displayID, UInt32(sampleCount), channels[0], channels[1], channels[2]
        )
        if status != .success {
            NSLog("Tide: gamma ramp failed for display \(displayID) (status \(status.rawValue))")
        }
    }

    // MARK: - Building the ramp

    private static let sampleCount = 256

    /// Red, green and blue tables for `adjustment`, laid over the ramp the
    /// display's own profile asks for (`base`; nil when it asks for none).
    static func ramp(for adjustment: Adjustment, over base: [[Float]]?) -> [[Float]] {
        let dim = minimumFactor + (1 - minimumFactor) * adjustment.brightness
        let exponent = adjustment.colorMatch.exponent
        return adjustment.colorMatch.channelScales.enumerated().map { channel, scale in
            (0..<sampleCount).map { index in
                let input = pow(Float(index) / Float(sampleCount - 1), exponent)
                let output = base.map { sample($0[channel], at: input) } ?? input
                return min(max(output * scale * dim, 0), 1)
            }
        }
    }

    private static func sample(_ table: [Float], at position: Float) -> Float {
        let exact = position * Float(table.count - 1)
        let lower = min(max(Int(exact), 0), table.count - 1)
        let upper = min(lower + 1, table.count - 1)
        return table[lower] + (table[upper] - table[lower]) * (exact - Float(lower))
    }

    /// The calibration curves stored in the display's ICC profile, if it
    /// has any. macOS normally loads these itself; installing a ramp
    /// replaces them, so they have to be carried along.
    private static func profileRamp(displayID: CGDirectDisplayID) -> [[Float]]? {
        guard let profile = ColorSyncProfileCreateWithDisplayID(displayID)?.takeRetainedValue() else { return nil }
        var count = 0
        guard let data = ColorSyncProfileCreateDisplayTransferTablesFromVCGT(profile, &count)?
                .takeRetainedValue() as Data?,
              count > 1, data.count >= count * 3 * MemoryLayout<Float>.stride
        else { return nil }
        let values = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(count * 3)) }
        return (0..<3).map { Array(values[($0 * count)..<(($0 + 1) * count)]) }
    }
}
