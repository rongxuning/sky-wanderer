import Foundation

// swiftc -swift-version 5 codes/ios/Shared/SolarTermCalendar.swift \
//   codes/ios/Shared/SkySkin.swift \
//   codes/ios/solar-term-check/main.swift \
//   -o /tmp/solar-term-check && /tmp/solar-term-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func shanghai(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    SolarTermCalendar.shanghai.date(
        from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
    )!
}

func formatShanghai(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.calendar = SolarTermCalendar.shanghai
    formatter.timeZone = SolarTermCalendar.timeZone
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter.string(from: date)
}

/// Expected top-bar asset for each term. Every solar term now has a picture.
func expectedTopBarAsset(_ term: SolarTerm) -> String? {
    switch term {
    case .startOfSpring: return "StartOfSpringBanner"
    case .rainWater: return "RainWaterBanner"
    case .awakeningOfInsects: return "AwakeningOfInsectsBanner"
    case .springEquinox: return "SpringEquinoxBanner"
    case .pureBrightness: return "PureBrightnessBanner"
    case .grainRain: return "GrainRainBanner"
    case .startOfSummer: return "StartOfSummerBanner"
    case .grainBuds: return "GrainBudsBanner"
    case .grainInEar: return "GrainInEarBanner"
    case .summerSolstice: return "SummerSolsticeBanner"
    case .lesserHeat: return "LesserHeatBanner"
    case .greaterHeat: return "GreaterHeatBanner"
    case .startOfAutumn: return "StartOfAutumnBanner"
    case .endOfHeat: return "EndOfHeatBanner"
    case .whiteDew: return "WhiteDewBanner"
    case .autumnEquinox: return "AutumnEquinoxBanner"
    case .coldDew: return "ColdDewBanner"
    case .frostDescent: return "FrostDescentBanner"
    case .startOfWinter: return "StartOfWinterBanner"
    case .lesserSnow: return "LesserSnowBanner"
    case .greaterSnow: return "GreaterSnowBanner"
    case .winterSolstice: return "WinterSolsticeBanner"
    case .lesserCold: return "LesserColdBanner"
    case .greaterCold: return "GreaterColdBanner"
    }
}

check(SolarTermCalendar.timeZone.identifier == "Asia/Shanghai", "solar terms use Asia/Shanghai")
check(SolarTerm.allCases.count == 24, "there are 24 solar terms")
check(SolarTerm.winterSolstice.startLongitude == 270, "冬至 starts at 270°")
check(SolarTerm.lesserCold.startLongitude == 285, "小寒 starts at 285°")
check(SolarTerm.winterSolstice.next == .lesserCold, "冬至 is followed by 小寒")
check(SkySkinCatalog.activeFamily == .solarTerm, "the current skin family is solar terms")
check(
    SkySkinCatalog.appearance(at: shanghai(2026, 12, 26, 2, 46)).topBarBackgroundAssetName
        == "WinterSolsticeBanner",
    "冬至 still uses the winter banner"
)
check(
    SkySkinCatalog.backgroundAssetName(for: .topBar, at: shanghai(2026, 12, 26, 2, 46))
        == "WinterSolsticeBanner",
    "冬至 fills the top bar from the skin catalog"
)
check(
    SkySkinCatalog.backgroundAssetName(for: .recordCard, at: shanghai(2026, 12, 26, 2, 46)) == nil,
    "record cards are not skinned yet"
)
check(
    SkySkinCatalog.backgroundAssetName(for: .tabBar, at: shanghai(2026, 12, 26, 2, 46)) == nil,
    "the tab bar is not skinned yet"
)
check(
    SkySkinCatalog.backgroundAssetName(for: .sideNavigation, at: shanghai(2026, 12, 26, 2, 46)) == nil,
    "side navigation is not skinned yet"
)

guard let winterStart = SolarTermCalendar.start(of: .winterSolstice, year: 2026) else {
    fputs("solar-term-check: could not find 2026 冬至\n", stderr)
    exit(1)
}
guard let lesserColdStart = SolarTermCalendar.start(of: .lesserCold, year: 2027) else {
    fputs("solar-term-check: could not find 2027 小寒\n", stderr)
    exit(1)
}

print("2026 冬至 \(formatShanghai(winterStart)) Asia/Shanghai")
print("2027 小寒 \(formatShanghai(lesserColdStart)) Asia/Shanghai")

// Official 紫金山 / 香港天文台 minutes: 2026-12-22 04:50 and 2027-01-05 22:10.
// NOAA apparent longitude is allowed a few hours of slack; the window tests sit well inside.
let officialWinter = shanghai(2026, 12, 22, 4, 50)
let officialLesserCold = shanghai(2027, 1, 5, 22, 10)
check(
    abs(winterStart.timeIntervalSince(officialWinter)) < 3 * 3600,
    "2026 冬至交节 stays within three hours of 04:50 Asia/Shanghai, got \(formatShanghai(winterStart))"
)
check(
    abs(lesserColdStart.timeIntervalSince(officialLesserCold)) < 3 * 3600,
    "2027 小寒交节 stays within three hours of 22:10 Asia/Shanghai, got \(formatShanghai(lesserColdStart))"
)

let beforeWinter = winterStart.addingTimeInterval(-60)
let atWinter = winterStart
let midWinter = shanghai(2026, 12, 26, 2, 46)
let beforeLesserCold = lesserColdStart.addingTimeInterval(-60)
let atLesserCold = lesserColdStart

check(SolarTermCalendar.term(at: beforeWinter) == .greaterSnow, "the minute before 冬至 is still 大雪")
check(SolarTermCalendar.term(at: atWinter) == .winterSolstice, "冬至 starts at 交节")
check(SolarTermCalendar.term(at: midWinter) == .winterSolstice, "2026-12-26 02:46 Asia/Shanghai is 冬至")
check(SolarTermCalendar.term(at: beforeLesserCold) == .winterSolstice, "冬至 lasts until 小寒交节前")
check(SolarTermCalendar.term(at: atLesserCold) == .lesserCold, "小寒 starts at its 交节")

check(
    SkySkinCatalog.backgroundAssetName(for: .topBar, at: midWinter) == "WinterSolsticeBanner",
    "冬至 uses the winter banner"
)
check(
    SkySkinCatalog.backgroundAssetName(for: .topBar, at: shanghai(2026, 12, 21, 12, 0))
        == "GreaterSnowBanner",
    "大雪 uses the greater-snow banner"
)
check(
    SkySkinCatalog.backgroundAssetName(for: .topBar, at: shanghai(2027, 1, 6, 12, 0))
        == "LesserColdBanner",
    "小寒 uses the lesser-cold banner"
)

var picturedCount = 0
var previousAsset: String? = "unset"
for term in SolarTerm.allCases {
    guard let start = SolarTermCalendar.start(of: term, year: 2026) else {
        failures.append("could not find 2026 \(term.displayName)")
        continue
    }
    let sample = start.addingTimeInterval(24 * 3600)
    check(
        SolarTermCalendar.term(at: sample) == term,
        "\(term.displayName) still holds one day after 交节, got \(SolarTermCalendar.term(at: sample).displayName)"
    )
    let asset = SkySkinCatalog.backgroundAssetName(for: .topBar, at: sample)
    let expected = expectedTopBarAsset(term)
    check(
        asset == expected,
        "\(term.displayName) top bar is \(expected ?? "solid"), got \(asset ?? "solid")"
    )
    if expected != nil {
        picturedCount += 1
    }
    if previousAsset != "unset" {
        check(
            asset != previousAsset,
            "\(term.displayName) changes the top bar from the previous term"
        )
    }
    previousAsset = asset

    let before = start.addingTimeInterval(-60)
    let previousTerm = SolarTerm(rawValue: (term.rawValue + SolarTerm.allCases.count - 1) % SolarTerm.allCases.count)!
    check(
        SolarTermCalendar.term(at: before) == previousTerm,
        "the minute before \(term.displayName) is \(previousTerm.displayName)"
    )
    check(
        SkySkinCatalog.backgroundAssetName(for: .topBar, at: before) == expectedTopBarAsset(previousTerm),
        "the minute before \(term.displayName) still uses \(previousTerm.displayName)’s top bar"
    )
    check(
        SkySkinCatalog.backgroundAssetName(for: .topBar, at: start) == expected,
        "\(term.displayName) switches the top bar at 交节"
    )
}

check(picturedCount == 24, "all 24 solar terms have a top-bar picture, got \(picturedCount)")

if failures.isEmpty {
    print("solar-term-check: ok")
} else {
    for failure in failures {
        fputs("FAIL: \(failure)\n", stderr)
    }
    exit(1)
}
