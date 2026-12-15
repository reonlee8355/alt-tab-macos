import Foundation

class AppearanceTestable {
    /// Keep thumbnail density proportional to the usable shape of the selected display. Physical display
    /// dimensions are deliberately ignored because many monitors omit them or report scaled values.
    static func expandedThumbnailColumns(_ aspectRatio: CGFloat) -> Int {
        if aspectRatio >= 3.0 { return 7 } // 32:9-class super-ultrawide
        if aspectRatio >= 2.1 { return 6 } // 21:9-class ultrawide
        return 5 // built-in Mac displays and conventional 16:9 / 16:10 screens
    }

    /// Row counts the dense grid may use. The count is fractional on purpose: the tile height is one `rows`-th of the
    /// panel, and a bisection over this range picks the largest tiles whose grid still fits without scrolling.
    static let denseRowsRange: ClosedRange<CGFloat> = 3...9

    struct DenseGridMetrics: Equatable {
        var windowPadding: CGFloat
        var edgeInsets: CGFloat
        var cellGap: CGFloat
        var iconSize: CGFloat
        var fontHeight: CGFloat
    }

    /// Mission Control-like spacing: thin margins and gaps, with the title row shrinking as rows are added
    /// so the thumbnails keep most of the tile.
    static func denseGridMetrics(_ rows: CGFloat) -> DenseGridMetrics {
        let compact = rows >= 6
        return DenseGridMetrics(windowPadding: 10, edgeInsets: compact ? 3 : 5, cellGap: compact ? 4 : 6,
            iconSize: compact ? 14 : 18, fontHeight: compact ? 10 : 12)
    }

    /// Where the screen's wallpaper goes inside a panel that covers `visibleFrame`, so it lines up with the real desktop.
    static func wallpaperFrame(screenFrame: CGRect, visibleFrame: CGRect) -> CGRect {
        CGRect(x: screenFrame.minX - visibleFrame.minX, y: screenFrame.minY - visibleFrame.minY,
            width: screenFrame.width, height: screenFrame.height)
    }

    /// How wide should the TilesPanel be, for comfortable viewing?
    /// * a comfortable field-of-view is 50-60 degrees
    /// * people sit at various distances from the screen. We can't know how far they sit
    /// * most people will seat far enough so that they can view the whole width of the screen
    /// * some people use wide-screen or TV monitors. Those people tend to be too close to the screen, since they need to use keyboard and mouse on their desk
    /// Let's use this heuristic: let's assume that people can view 60cm comfortably. Bigger screens can only show parts of AltTab
    /// Let's clamp at 90% like Windows 11
    /// Let's clamp at 45% (value for the biggest, 60" screens)
    static func comfortableWidth(_ physicalWidth: Double?) -> Double {
        if let physicalWidth {
            return min(0.9, max(0.45, 600.0 / physicalWidth))
        }
        return 0.9
    }

    // calculate windowMinWidthInRow and windowMaxWidthInRow such that:
    // * fullscreen windows fill their tile vertically
    // * narrow windows have enough width that a few words can be read from their title
    static func goodValuesForThumbnailsWidthMinMax(_ aspectRatio: CGFloat, _ rowsCount: CGFloat) -> (CGFloat, CGFloat) {
        let minRatio: CGFloat
        let maxRatio: CGFloat
        if aspectRatio >= 1 {
            minRatio = 0.7 / (aspectRatio * rowsCount)
            maxRatio = 1.5 / (aspectRatio * rowsCount)
        } else {
            minRatio = 1.3 / rowsCount
            maxRatio = 2.1 / rowsCount
        }
        // Make sure the values are clamped between some reasonable bounds
        return (max(0.09, minRatio), min(0.30, maxRatio))
    }
}
