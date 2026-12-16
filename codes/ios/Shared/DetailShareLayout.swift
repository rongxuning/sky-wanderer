import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
typealias DetailShareLength = CGFloat
#else
typealias DetailShareLength = Double
#endif

/// First-screen share layout: how far the summary chrome sits above the dark
/// card, and how far the map must tuck under that chrome when assembling.
///
/// On-screen weather rides the map above the half-raised avatar. Share export
/// lays the weather chip above the half-raised avatar in the summary image,
/// and the assemble overlap covers that chrome plus the sheet corner radius so
/// the map meets the card with no canvas gap. Share rendering locks Dynamic
/// Type to `.large`, so this reserve matches the fixed chip metrics below.
enum DetailShareLayout {
    /// Matches `DetailHeroMetrics.avatar`.
    static let avatarDiameter: DetailShareLength = 72
    /// Matches `DetailHeroMetrics.weatherAboveAvatarGap`.
    static let weatherAboveAvatarGap: DetailShareLength = 8
    /// Footnote line box used by each weather row under share’s locked `.large`.
    static let weatherRowHeight: DetailShareLength = 18
    /// Matches the weather `VStack` spacing.
    static let weatherRowSpacing: DetailShareLength = 4
    /// Matches `.padding(.vertical, 6)` on the weather chip.
    static let weatherVerticalPadding: DetailShareLength = 12
    /// Three readings: 3×row + 2×spacing + vertical padding, plus a small
    /// continuous-corner / glyph buffer so the sheet radius still tucks under.
    static var weatherBlockMaxHeight: DetailShareLength {
        3 * weatherRowHeight + 2 * weatherRowSpacing + weatherVerticalPadding + 6
    }

    /// Half the avatar sits above the card top.
    static var avatarLift: DetailShareLength { avatarDiameter / 2 }

    /// Transparent (and weather) height above the drawn card in the share summary.
    static func summaryTopLift(hasWeather: Bool) -> DetailShareLength {
        guard hasWeather else { return avatarLift }
        return weatherBlockMaxHeight + weatherAboveAvatarGap + avatarLift
    }

    /// Map / summary overlap when assembling a share image.
    /// Covers the summary top lift plus the sheet’s top corner radius so the
    /// map shows through the rounded corners and fills any avatar / weather band.
    static func mapAssembleOverlap(hasWeather: Bool, sheetRadius: DetailShareLength) -> DetailShareLength {
        summaryTopLift(hasWeather: hasWeather) + max(0, sheetRadius)
    }

    /// Clamp a layout overlap to the drawn map / summary bounds only.
    /// Do not apply a fractional cap: weather chrome can exceed 45% of a short
    /// summary plate, and cutting it reopens the canvas gap at the card top.
    static func clampedAssembleOverlap(
        requested: DetailShareLength,
        mapHeight: DetailShareLength,
        summaryHeight: DetailShareLength
    ) -> DetailShareLength {
        min(max(0, requested), max(0, mapHeight), max(0, summaryHeight))
    }
}

/// Pixel budget for a share bitmap.
///
/// `UIGraphicsImageRenderer` and `ImageRenderer` return a solid black image once
/// either side exceeds this many pixels. A full-page share (map, summary, every
/// chart) is several thousand points tall, so a 3× plate crosses the limit and
/// the photo library saves black. Screen-height slices stay on screen so Chart
/// layers paint; one offscreen pass of the whole page does not.
enum DetailShareBitmap {
    static let maxPixelLength: DetailShareLength = 8192

    /// Scale that keeps `pointSize` inside `maxPixel` without exceeding the screen scale.
    /// Prefers 3×, then 2×, then 1×. Longer pages drop below 1× rather than going black.
    static func renderScale(
        pointSize: DetailShareLength,
        screenScale: DetailShareLength,
        maxPixel: DetailShareLength = maxPixelLength
    ) -> DetailShareLength {
        guard pointSize > 1, screenScale > 0, maxPixel > 1 else { return 1 }
        let fit = maxPixel / pointSize
        if screenScale <= fit { return screenScale }
        if fit >= 2 { return 2 }
        if fit >= 1 { return 1 }
        return fit
    }

    /// Tallest strip, in points, that still fits on screen and inside the pixel budget.
    /// A strip as tall as the screen still drops the offscreen part of a chart.
    static func maxSlicePoints(
        screenHeight: DetailShareLength,
        pixelScale: DetailShareLength,
        maxPixel: DetailShareLength = maxPixelLength
    ) -> DetailShareLength {
        let screen = screenHeight > 1 ? screenHeight : 844
        let budget = pixelScale > 0 ? maxPixel / pixelScale : maxPixel
        let onScreen = floor(screen * 85 / 100)
        return max(1, min(onScreen, floor(budget)))
    }

    /// Point heights of each snapshot strip. The sum equals `contentHeight`.
    /// A tail of 1pt or less stays on the previous strip. Capturing that tail
    /// alone yields a 1pt bitmap, which used to abort the whole full-page export.
    static func sliceHeights(
        contentHeight: DetailShareLength,
        maxSlice: DetailShareLength
    ) -> [DetailShareLength] {
        guard contentHeight > 0.5 else { return [] }
        let slice = max(1, maxSlice)
        // One extra point still fits on screen. Splitting it off makes a strip
        // the snapshot rejects.
        if contentHeight <= slice + 1 { return [contentHeight] }
        var heights: [DetailShareLength] = []
        var remaining = contentHeight
        while remaining > 0.5 {
            let height = min(slice, remaining)
            if height <= 1, let last = heights.indices.last {
                heights[last] += height
                break
            }
            heights.append(height)
            remaining -= height
        }
        return heights
    }
}
