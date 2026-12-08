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
/// reserves the same stack in the summary image’s transparent top so the chip
/// is not clipped behind the avatar, and the assemble overlap covers that top
/// plus the sheet corner radius so the map meets the card with no canvas gap.
enum DetailShareLayout {
    /// Matches `DetailHeroMetrics.avatar`.
    static let avatarDiameter: DetailShareLength = 72
    /// Matches `DetailHeroMetrics.weatherAboveAvatarGap`.
    static let weatherAboveAvatarGap: DetailShareLength = 8
    /// Upper bound for a three-reading weather chip (rows + spacing + padding).
    /// Assemble overlap uses this when weather is present so a shorter chip still
    /// keeps the map tucked under the card (visible map may shrink slightly).
    static let weatherBlockMaxHeight: DetailShareLength = 68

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
}
