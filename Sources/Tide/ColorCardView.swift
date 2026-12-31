import AppKit

/// The screenful of samples shown on both displays while matching their
/// colours: white, a row of greys and a row of everyday colours, above a
/// dark strip that holds the text and controls.
///
/// Drawn in sRGB, so macOS converts it through each display's own profile
/// like any other picture. Whatever still differs between the two screens
/// is what the profiles don't account for — the part worth correcting.
final class ColorCardView: NSView {

    static let footerHeight: CGFloat = 230

    private static let greys: [CGFloat] = [0.85, 0.7, 0.5, 0.3, 0.15]
    private static let colors: [(CGFloat, CGFloat, CGFloat)] = [
        (0.95, 0.80, 0.70), // light skin
        (0.55, 0.36, 0.26), // dark skin
        (0.80, 0.22, 0.20), // red
        (0.93, 0.75, 0.22), // yellow
        (0.30, 0.60, 0.32), // green
        (0.20, 0.38, 0.72)  // blue
    ]

    init(footer: NSView) {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        footer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(footer)
        NSLayoutConstraint.activate([
            footer.centerXAnchor.constraint(equalTo: centerXAnchor),
            footer.centerYAnchor.constraint(equalTo: bottomAnchor, constant: -Self.footerHeight / 2)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0.13, green: 0.13, blue: 0.13, alpha: 1).setFill()
        bounds.fill()

        // White gets the most room: it's where a mismatch shows first.
        let samples = NSRect(
            x: 0, y: Self.footerHeight, width: bounds.width, height: max(bounds.height - Self.footerHeight, 0)
        )
        let (white, rest) = samples.divided(atDistance: samples.height * 0.46, from: .maxYEdge)
        let (greyRow, colorRow) = rest.divided(atDistance: rest.height * 0.5, from: .maxYEdge)
        NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1).setFill()
        white.fill()
        fill(greyRow, with: Self.greys.map { ($0, $0, $0) })
        fill(colorRow, with: Self.colors)
    }

    private func fill(_ row: NSRect, with colors: [(CGFloat, CGFloat, CGFloat)]) {
        for (index, color) in colors.enumerated() {
            NSColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1).setFill()
            // Whole-point edges, or a seam of the background shows through.
            let left = (row.width * CGFloat(index) / CGFloat(colors.count)).rounded()
            let right = (row.width * CGFloat(index + 1) / CGFloat(colors.count)).rounded()
            NSRect(x: row.minX + left, y: row.minY.rounded(), width: right - left, height: row.height.rounded(.up)).fill()
        }
    }
}
