import ColorSync
import CoreGraphics
import Foundation
import simd

/// The light a display puts out at full signal, as its colour profile
/// describes it.
///
/// Only as true as the profile. One made by measuring the display is; the
/// one macOS makes up for itself repeats what the monitor claims about its
/// own colours, which is often just "standard".
struct DisplayLight {

    /// Full red, green and blue in XYZ, one per column. They add up to the
    /// display's white.
    let primaries: simd_double3x3

    init?(displayID: CGDirectDisplayID) {
        guard let profile = ColorSyncProfileCreateWithDisplayID(displayID)?.takeRetainedValue() else { return nil }
        self.init(profile: profile)
    }

    init?(profile: ColorSyncProfile) {
        guard let red = Self.numbers(3, in: "rXYZ", of: profile),
              let green = Self.numbers(3, in: "gXYZ", of: profile),
              let blue = Self.numbers(3, in: "bXYZ", of: profile),
              let toD50 = Self.adaptation(of: profile), abs(toD50.determinant) > 1e-6
        else { return nil }
        primaries = toD50.inverse * simd_double3x3(columns: (simd_double3(red), simd_double3(green), simd_double3(blue)))
        guard abs(primaries.determinant) > 1e-6 else { return nil }
    }

    private static let d50 = simd_double3(0.9642, 1, 0.8249)
    private static let bradford = simd_double3x3(rows: [
        simd_double3(0.8951, 0.2664, -0.1614),
        simd_double3(-0.7502, 1.7135, 0.0367),
        simd_double3(0.0389, -0.0685, 1.0296)
    ])

    /// Profiles store colours as if the display's white were D50. This is
    /// the step that took them there: spelled out in newer profiles, and
    /// worked out from the white point in older ones.
    private static func adaptation(of profile: ColorSyncProfile) -> simd_double3x3? {
        if let chad = numbers(9, in: "chad", of: profile) {
            return simd_double3x3(rows: (0..<3).map { simd_double3(Array(chad[($0 * 3)..<($0 * 3 + 3)])) })
        }
        // Already D50 and no word on how: the real white isn't in there.
        guard let white = numbers(3, in: "wtpt", of: profile).map({ simd_double3($0) }),
              simd_distance(white, d50) > 0.01
        else { return nil }
        let scale = (bradford * d50) / (bradford * white)
        return bradford.inverse * simd_double3x3(diagonal: scale) * bradford
    }

    /// The fixed-point numbers of an XYZ or matrix tag.
    private static func numbers(_ count: Int, in tag: String, of profile: ColorSyncProfile) -> [Double]? {
        guard let data = ColorSyncProfileCopyTag(profile, tag as CFString)?.takeRetainedValue() as Data?,
              data.count >= 8 + count * 4
        else { return nil }
        return (0..<count).map { index in
            let bits = data.dropFirst(8 + index * 4).prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            return Double(Int32(bitPattern: bits)) / 65536
        }
    }
}

extension ColorMatch {

    /// The match that should give `display` the white of `reference`, with
    /// `referenceMatch` being what the reference itself is adjusted by. A
    /// starting point for the eye rather than an answer — see DisplayLight.
    static func estimate(
        for display: DisplayLight, like reference: DisplayLight, adjustedBy referenceMatch: ColorMatch = .neutral
    ) -> ColorMatch? {
        let scales = referenceMatch.channelScales.map { pow(Double($0), 2.2) }
        let light = display.primaries.inverse * (reference.primaries * simd_double3(scales))
        guard light.min() > 0 else { return nil }

        // channelScales the other way around.
        let red = log2(light.x), green = log2(light.y), blue = log2(light.z)
        func limited(_ value: Double) -> Float { Float(min(max(value, -1), 1)) }
        return ColorMatch(
            warmth: limited((red - blue) / 1.2),
            tint: limited(((red + blue) / 2 - green) / 0.4)
        )
    }
}
