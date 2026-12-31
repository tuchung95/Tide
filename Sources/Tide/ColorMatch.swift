import Foundation

/// How an external display's colours are shifted to look like a MacBook's
/// screen. Each value is -1…1, with 0 meaning "leave it alone".
///
/// These act on the signal sent to the monitor, so they can line up white,
/// greys and contrast — which is most of what makes two screens look
/// different — but can't add colours the panel is unable to show.
struct ColorMatch: Equatable {

    /// Blue (-1) to amber (1).
    var warmth: Float = 0
    /// Green (-1) to magenta (1).
    var tint: Float = 0
    /// Darker (-1) to lighter (1) greys, with black and white held still.
    var midtones: Float = 0

    static let neutral = ColorMatch()

    /// Red, green and blue multipliers for the video signal.
    ///
    /// Worked out in light and then converted to signal, since that's what
    /// the eye compares. The strongest channel always stays at 1: a
    /// channel can only be turned down, never past what the panel does at
    /// full signal. Full warmth is roughly 6500K down to 4500K.
    var channelScales: [Float] {
        let stops = [0.6 * warmth + 0.2 * tint, -0.2 * tint, -0.6 * warmth + 0.2 * tint]
        let strongest = stops.max() ?? 0
        return stops.map { pow(2, ($0 - strongest) / 2.2) }
    }

    var exponent: Float { pow(2, -0.5 * midtones) }
}
