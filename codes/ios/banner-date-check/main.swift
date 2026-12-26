import Foundation

// swiftc -swift-version 5 \
//   codes/ios/Shared/BannerDateText.swift \
//   codes/ios/banner-date-check/main.swift \
//   -o /tmp/banner-date-check && /tmp/banner-date-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { failures.append(message) }
}

func shanghai(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

let saturday = shanghai(2026, 12, 26)
check(BannerDateText.solarLine(saturday) == "12月26日 周六", "solar line uses the real Shanghai day and short weekday, got \(BannerDateText.solarLine(saturday))")
check(BannerDateText.lunarLine(saturday) == "农历冬月十八", "2026-12-26 is lunar 冬月十八, got \(BannerDateText.lunarLine(saturday))")

let friday = shanghai(2026, 12, 25)
check(BannerDateText.solarLine(friday) == "12月25日 周五", "weekday follows the real day")
check(BannerDateText.lunarLine(friday) == "农历冬月十七", "the day before is lunar 冬月十七")

let newYear = shanghai(2026, 2, 17)
check(BannerDateText.lunarLine(newYear) == "农历正月初一", "lunar new year is 正月初一, got \(BannerDateText.lunarLine(newYear))")

let leap = shanghai(2025, 8, 1)
check(BannerDateText.lunarLine(leap) == "农历闰六月初八", "2025-08-01 is leap sixth month day 8, got \(BannerDateText.lunarLine(leap))")

let sunday = shanghai(2026, 12, 27)
check(BannerDateText.solarLine(sunday) == "12月27日 周日", "Sunday writes 周日")

// Just after Shanghai midnight is already the next civil day.
let justAfterMidnight = shanghai(2026, 12, 27, 0)
check(BannerDateText.solarLine(justAfterMidnight) == "12月27日 周日", "Shanghai midnight starts the next banner day")

check(BannerWeatherSymbol.name(code: 0) == "sun.max.fill", "clear sky uses the sun")
check(BannerWeatherSymbol.name(code: 2) == "cloud.sun.fill", "partly cloudy uses sun and cloud")
check(BannerWeatherSymbol.name(code: 3) == "cloud.fill", "overcast uses cloud")
check(BannerWeatherSymbol.name(code: 61) == "cloud.rain.fill", "rain uses rain cloud")
check(BannerWeatherSymbol.name(code: 71) == "cloud.snow.fill", "snow uses snow cloud")
check(BannerWeatherSymbol.name(code: 95) == "cloud.bolt.fill", "thunderstorm uses bolt")
check(BannerWeatherSymbol.name(code: nil) == nil, "missing weather code draws no icon")

let current = """
{"current":{"weather_code":2}}
""".data(using: .utf8)!
check(BannerWeatherSymbol.code(from: current) == 2, "current Open-Meteo payload yields the weather code")
check(BannerWeatherSymbol.code(from: Data("{}".utf8)) == nil, "a payload without current weather yields no code")
check(
    BannerWeatherSymbol.keptCode(current: 2, fetched: nil, cancelled: true) == 2,
    "a cancelled weather fetch keeps the code already shown"
)
check(
    BannerWeatherSymbol.keptCode(current: 2, fetched: 0, cancelled: false) == 0,
    "a finished weather fetch replaces the shown code"
)
check(
    BannerWeatherSymbol.keptCode(current: 2, fetched: nil, cancelled: false) == nil,
    "a finished fetch with no code clears the icon"
)

if failures.isEmpty {
    print("banner-date-check: ok")
} else {
    fputs("banner-date-check failed:\n", stderr)
    for failure in failures { fputs("  \(failure)\n", stderr) }
    exit(1)
}
