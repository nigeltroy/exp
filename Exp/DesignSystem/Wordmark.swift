import SwiftUI
import CoreText
import UIKit

/// The "exp." wordmark, optically centred in whatever frame it's given, the same way as the app icon:
/// horizontally on the ink (not the advance widths, so the "e"'s side bearing and the trailing tracking
/// don't push it right), and vertically on the x-height band, so the "p"'s descender hangs below.
/// Plain `Text("exp.")` centres the font's line box, and Space Grotesk's tall ascender makes it sit low.
struct Wordmark: View {
    var size: CGFloat
    var color: Color = .white
    /// -3% tracking, as on every display title.
    var tracking: CGFloat? = nil
    /// Scale with Dynamic Type relative to this style; nil keeps the size fixed (icons, badges).
    var relativeTo: Font.TextStyle? = nil

    var body: some View {
        let kern = tracking ?? -0.03 * size
        let offset = Self.opticalOffset(size: size, kern: kern)
        Text("exp.")
            .font(relativeTo.map { .custom(FontName.displayBold, size: size, relativeTo: $0) }
                  ?? .custom(FontName.displayBold, fixedSize: size))
            .tracking(kern)
            .foregroundStyle(color)
            .fixedSize()
            .offset(x: offset.width, y: offset.height)
            .accessibilityLabel("exp.")
    }

    /// How far to move the text so its optical centre lands on the frame's centre.
    static func opticalOffset(size: CGFloat, kern: CGFloat) -> CGSize {
        guard let font = UIFont(name: FontName.displayBold, size: size) else { return .zero }
        let ctFont = font as CTFont
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .kern: kern]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "exp.", attributes: attributes))
        let advance = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        // Text lays out the advances (tracking included after the last glyph); centre the ink instead.
        let dx = advance / 2 - ink.midX
        // Text's line box: ascender on top of the baseline, descender below. Centre the x-height band.
        let lineHeight = font.lineHeight
        let xBandMidFromTop = font.ascender - CTFontGetXHeight(ctFont) / 2
        let dy = lineHeight / 2 - xBandMidFromTop
        return CGSize(width: dx, height: dy)
    }
}
