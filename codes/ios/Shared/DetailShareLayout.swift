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
