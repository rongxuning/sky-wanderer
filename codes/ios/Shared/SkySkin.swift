import Foundation

/// Skin families the app can resolve. Solar terms are the first family.
/// Later families, such as festivals or campaigns, add a case here.
enum SkySkinFamily: String, CaseIterable, Equatable {
    case solarTerm
}

/// Surfaces a skin may restyle. Only `topBar` is applied today.
/// Record cards, the tab bar, and side navigation are reserved slots.
enum SkySkinSurface: String, CaseIterable, Equatable {
    case topBar
    case recordCard
    case tabBar
    case sideNavigation
}

/// Resolved look for one moment. A nil asset means that surface keeps its current solid style.
struct SkySkinAppearance: Equatable {
    var family: SkySkinFamily
    var solarTerm: SolarTerm?
    var topBarBackgroundAssetName: String?
    var recordCardBackgroundAssetName: String?
    var tabBarBackgroundAssetName: String?
    var sideNavigationBackgroundAssetName: String?

    func backgroundAssetName(for surface: SkySkinSurface) -> String? {
        switch surface {
        case .topBar:
            return topBarBackgroundAssetName
        case .recordCard:
            return recordCardBackgroundAssetName
        case .tabBar:
            return tabBarBackgroundAssetName
        case .sideNavigation:
            return sideNavigationBackgroundAssetName
        }
    }
}

/// Picks the active skin and the assets each surface should use.
///
/// Today the only family is the 24 solar terms, timed in Asia/Shanghai.
/// Every term now has a top-bar picture. A missing picture would leave
/// that surface on the current solid style.
enum SkySkinCatalog {
    /// Later this can follow a user setting or a campaign window.
    static let activeFamily: SkySkinFamily = .solarTerm

    static func appearance(at date: Date) -> SkySkinAppearance {
        switch activeFamily {
        case .solarTerm:
            return solarTermAppearance(at: date)
        }
    }

    static func backgroundAssetName(for surface: SkySkinSurface, at date: Date) -> String? {
        appearance(at: date).backgroundAssetName(for: surface)
    }

    private static func solarTermAppearance(at date: Date) -> SkySkinAppearance {
        let term = SolarTermCalendar.term(at: date)
        return SkySkinAppearance(
            family: .solarTerm,
            solarTerm: term,
            topBarBackgroundAssetName: solarTermTopBarAsset(term),
            recordCardBackgroundAssetName: nil,
            tabBarBackgroundAssetName: nil,
            sideNavigationBackgroundAssetName: nil
        )
    }

    /// Each of the 24 solar terms has its own top-bar picture.
    private static func solarTermTopBarAsset(_ term: SolarTerm) -> String? {
        switch term {
        case .startOfSpring:
            return "StartOfSpringBanner"
        case .rainWater:
            return "RainWaterBanner"
        case .awakeningOfInsects:
            return "AwakeningOfInsectsBanner"
        case .springEquinox:
            return "SpringEquinoxBanner"
        case .pureBrightness:
            return "PureBrightnessBanner"
        case .grainRain:
            return "GrainRainBanner"
        case .startOfSummer:
            return "StartOfSummerBanner"
        case .grainBuds:
            return "GrainBudsBanner"
        case .grainInEar:
            return "GrainInEarBanner"
        case .summerSolstice:
            return "SummerSolsticeBanner"
        case .lesserHeat:
            return "LesserHeatBanner"
        case .greaterHeat:
            return "GreaterHeatBanner"
        case .startOfAutumn:
            return "StartOfAutumnBanner"
        case .endOfHeat:
            return "EndOfHeatBanner"
        case .whiteDew:
            return "WhiteDewBanner"
        case .autumnEquinox:
            return "AutumnEquinoxBanner"
        case .coldDew:
            return "ColdDewBanner"
        case .frostDescent:
            return "FrostDescentBanner"
        case .startOfWinter:
            return "StartOfWinterBanner"
        case .lesserSnow:
            return "LesserSnowBanner"
        case .greaterSnow:
            return "GreaterSnowBanner"
        case .winterSolstice:
            return "WinterSolsticeBanner"
        case .lesserCold:
            return "LesserColdBanner"
        case .greaterCold:
            return "GreaterColdBanner"
        }
    }
}
