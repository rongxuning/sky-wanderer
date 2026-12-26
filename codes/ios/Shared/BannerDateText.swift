import Foundation

/// Banner date lines. Civil day and weekday use Asia/Shanghai.
/// Lunar month and day use the Chinese calendar in that same zone.
enum BannerDateText {
    static var shanghai: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }

    private static let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    private static let lunarMonths = ["正月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "冬月", "腊月"]
    private static let lunarDays = [
        "初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十",
        "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十",
        "廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十"
    ]

    /// Example: `12月26日 周六`.
    static func solarLine(_ date: Date, calendar: Calendar = shanghai) -> String {
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let weekday = calendar.component(.weekday, from: date)
        let name = weekdays[(weekday - 1 + 7) % 7]
        return "\(month)月\(day)日 \(name)"
    }

    /// Example: `农历冬月十八`. A leap month writes `闰` before the month name.
    static func lunarLine(_ date: Date, timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current) -> String {
        var calendar = Calendar(identifier: .chinese)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.month, .day, .isLeapMonth], from: date)
        let month = parts.month ?? 1
        let day = parts.day ?? 1
        let monthName: String
        if month >= 1 && month <= lunarMonths.count {
            monthName = lunarMonths[month - 1]
        } else {
            monthName = "\(month)月"
        }
        let dayName: String
        if day >= 1 && day <= lunarDays.count {
            dayName = lunarDays[day - 1]
        } else {
            dayName = "\(day)"
        }
        let leap = parts.isLeapMonth == true ? "闰" : ""
        return "农历\(leap)\(monthName)\(dayName)"
    }
}

/// Current-condition icon for the analysis banner. Codes are WMO weather codes.
enum BannerWeatherSymbol {
    static func name(code: Int?) -> String? {
        guard let code else { return nil }
        switch code {
        case 0, 1:
            return "sun.max.fill"
        case 2:
            return "cloud.sun.fill"
        case 3:
            return "cloud.fill"
        case 45, 48:
            return "cloud.fog.fill"
        case 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82:
            return "cloud.rain.fill"
        case 71, 73, 75, 77, 85, 86:
            return "cloud.snow.fill"
        case 95, 96, 99:
            return "cloud.bolt.fill"
        default:
            return "cloud.fill"
        }
    }

    /// Reads `current.weather_code` from an Open-Meteo forecast payload.
    static func code(from data: Data) -> Int? {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let current = root["current"] as? [String: Any]
        else { return nil }
        if let code = current["weather_code"] as? Int { return code }
        if let code = current["weather_code"] as? Double { return Int(code) }
        return nil
    }

    /// A cancelled fetch must not replace the weather already on the banner.
    /// Location updates cancel the Shanghai fallback request, and that request returns nil.
    static func keptCode(current: Int?, fetched: Int?, cancelled: Bool) -> Int? {
        cancelled ? current : fetched
    }
}
