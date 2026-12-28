import Foundation

enum Format {
    static func kilometers(_ meters: Double) -> String {
        String(format: "%.2f", meters / 1000)
    }

    /// True when this length still prints as at least 0.01 km.
    /// A shorter tail rounds to 0.00 and is not its own split row.
    static func showsListedKilometer(_ meters: Double) -> Bool {
        guard meters.isFinite, meters > 0 else { return false }
        return kilometers(meters) != kilometers(0)
    }

    static func pace(_ secondsPerKm: Double) -> String {
        guard secondsPerKm.isFinite, secondsPerKm > 0, secondsPerKm < 3_600 else { return "—" }
        let total = Int(secondsPerKm.rounded())
        return String(format: "%d'%02d\"", total / 60, total % 60)
    }

    /// Allowed manual FTPa entry in sec/km (matches `PaceAnchorMath` legal pace).
    static let paceManualSecRange = 120...900

    /// Text for a pace manual field (`5'55"` or empty).
    static func paceInputText(_ secondsPerKm: Double?) -> String {
        guard let secondsPerKm, secondsPerKm.isFinite else { return "" }
        return pace(secondsPerKm)
    }

    /// Parses `5'55"`, `5:55`, or total seconds (e.g. `355`).
    /// When `requireCompleteClock` is true (commit/blur), clock forms need exactly two second digits
    /// so mid-edit `5'5` is not treated as `5'05"`.
    static func parsePaceInput(_ text: String, requireCompleteClock: Bool = false) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        for apostrophe in ["'", "’", "ʼ"] where trimmed.contains(apostrophe) {
            var work = trimmed
            for quote in ["\"", "″", "''"] {
                work = work.replacingOccurrences(of: quote, with: "")
            }
            let parts = work.split(separator: Character(apostrophe), maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            let secondDigits = parts[1].filter(\.isNumber)
            if requireCompleteClock, secondDigits.count != 2 { return nil }
            guard let minutes = Int(parts[0].filter(\.isNumber)),
                  let seconds = Int(secondDigits),
                  seconds >= 0, seconds < 60
            else { return nil }
            return validatedManualPace(minutes * 60 + seconds)
        }

        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            let secondDigits = parts[1].filter(\.isNumber)
            if requireCompleteClock, secondDigits.count != 2 { return nil }
            guard let minutes = Int(parts[0].filter(\.isNumber)),
                  let seconds = Int(secondDigits),
                  seconds >= 0, seconds < 60
            else { return nil }
            return validatedManualPace(minutes * 60 + seconds)
        }

        let digits = trimmed.filter(\.isNumber)
        guard !digits.isEmpty, digits.count == trimmed.count else { return nil }
        guard let total = Int(digits) else { return nil }
        return validatedManualPace(total)
    }

    private static func validatedManualPace(_ totalSeconds: Int) -> Double? {
        guard paceManualSecRange.contains(totalSeconds) else { return nil }
        return Double(totalSeconds)
    }

    static func duration(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded()))
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 {
            return "\(hours) 小时 \(minutes) 分"
        }
        if minutes > 0 {
            return "\(minutes) 分钟"
        }
        return "\(seconds) 秒"
    }

    static func clock(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    /// Always `HH:MM:SS`. Zone share rows use this in front of the percent.
    static func hms(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded()))
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, secs)
    }

    static func dayTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    static func monthTitle(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy年M月"
        return formatter.string(from: date)
    }

    /// Groups newest-first dates into 「yyyy年M月」 spans.
    /// Each span starts at the newest date of that month, so a section header sits above
    /// that record. The title is not delayed until the oldest date in the month.
    static func recordMonthSpans(dates: [Date]) -> [RecordMonthSpan] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy年M月"
        var spans: [RecordMonthSpan] = []
        var index = 0
        while index < dates.count {
            let title = formatter.string(from: dates[index])
            var end = index + 1
            while end < dates.count, formatter.string(from: dates[end]) == title {
                end += 1
            }
            spans.append(RecordMonthSpan(title: title, lowerBound: index, upperBound: end))
            index = end
        }
        return spans
    }

    /// Home record cards. Today and yesterday use Shanghai local days, matching `time`.
    static func relativeDayTime(_ date: Date, now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let clock = time(date)
        if calendar.isDate(date, inSameDayAs: now) {
            return "今天 \(clock)"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 \(clock)"
        }
        return dayTime(date)
    }

    static func number(_ value: Double, digits: Int = 0) -> String {
        guard value > 0 else { return "—" }
        return String(format: "%.\(digits)f", value)
    }

    static func integer(_ value: Double) -> String {
        guard value > 0 else { return "—" }
        return String(Int(value.rounded()))
    }

    /// Detail sheet. Home cards keep `dayTime` and `relativeDayTime`, which omit the year.
    static func dateSpan(from start: Date, to end: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy年M月d日"
        return "\(formatter.string(from: start)) \(time(start))–\(time(end))"
    }

    static func celsius(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.1f°C", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    static func humidity(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0, value <= 100 else { return "—" }
        return "\(Int(value.rounded()))%"
    }

    /// Short Chinese label for a WMO weather code. Nil when the code is missing.
    static func weatherLabel(_ code: Int?) -> String? {
        guard let code else { return nil }
        switch code {
        case 0: return "晴"
        case 1: return "大部晴朗"
        case 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51, 53, 55: return "毛毛雨"
        case 56, 57: return "冻毛毛雨"
        case 61: return "小雨"
        case 63: return "中雨"
        case 65: return "大雨"
        case 66, 67: return "冻雨"
        case 71: return "小雪"
        case 73: return "中雪"
        case 75: return "大雪"
        case 77: return "雪粒"
        case 80, 81: return "阵雨"
        case 82: return "强阵雨"
        case 85, 86: return "阵雪"
        case 95: return "雷雨"
        case 96, 99: return "雷雨冰雹"
        default: return "阴"
        }
    }

    /// Beaufort force from wind speed in km/h. Nil when the speed is missing or negative.
    static func beaufortLevel(_ kmh: Double?) -> Int? {
        guard let kmh, kmh.isFinite, kmh >= 0 else { return nil }
        switch kmh {
        case ..<1: return 0
        case ..<6: return 1
        case ..<12: return 2
        case ..<20: return 3
        case ..<29: return 4
        case ..<39: return 5
        case ..<50: return 6
        case ..<62: return 7
        case ..<75: return 8
        case ..<89: return 9
        case ..<103: return 10
        case ..<118: return 11
        default: return 12
        }
    }

    /// Chinese grades for an AQI number. Bands match the familiar 优/良 scale.
    static func airQualityGrade(_ index: Int) -> String {
        switch index {
        case ..<0:
            return ""
        case 0...50:
            return "优"
        case 51...100:
            return "良"
        case 101...150:
            return "轻度"
        case 151...200:
            return "中度"
        case 201...300:
            return "重度"
        default:
            return "严重"
        }
    }

    static func airQuality(index: Int?, grade: String?) -> String {
        guard let index, index >= 0 else { return "—" }
        let stored = grade?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let label = stored.isEmpty ? airQualityGrade(index) : stored
        if label.isEmpty { return "\(index)" }
        return "\(index) \(label)"
    }

    /// Place name for the detail sheet. Blank or missing → 「—」.
    static func placeLabel(name: String?) -> String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "—" : trimmed
    }

    /// Start coordinate only. Nil when missing or out of range.
    static func coordinates(latitude: Double?, longitude: Double?) -> String? {
        guard let latitude, let longitude,
              latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude),
              (-180...180).contains(longitude) else { return nil }
        return String(
            format: "%.6f, %.6f",
            locale: Locale(identifier: "en_US_POSIX"),
            latitude,
            longitude
        )
    }

    /// Place name plus the start coordinate. No coordinate → 「—」.
    static func startPoint(name: String?, latitude: Double?, longitude: Double?) -> String {
        guard let numbers = coordinates(latitude: latitude, longitude: longitude) else { return "—" }
        let label = placeLabel(name: name)
        if label == "—" { return numbers }
        return "\(label) · \(numbers)"
    }
}

/// One year-month in a newest-first record list. Indexes point into that same date array.
struct RecordMonthSpan: Equatable, Identifiable {
    var title: String
    var lowerBound: Int
    var upperBound: Int

    var id: String { "\(lowerBound)-\(title)" }
    var range: Range<Int> { lowerBound..<upperBound }
}

extension KilometerSplit {
    /// Meters shown in the splits table. A full kilometer is 1000 when an older row
    /// did not store distance. A short last kilometer uses the stored remainder.
    var listedDistanceMeters: Double {
        if distanceMeters > 0 { return distanceMeters }
        return partial ? 0 : 1_000
    }

    /// Moving seconds shown in the time column. A full kilometer saved before
    /// duration existed used `paceSecPerKm` as that time.
    var listedDuration: TimeInterval {
        if durationSeconds > 0 { return durationSeconds }
        if !partial, paceSecPerKm > 0 { return paceSecPerKm }
        if listedDistanceMeters > 0, paceSecPerKm > 0 {
            return paceSecPerKm * (listedDistanceMeters / 1_000)
        }
        return 0
    }

    /// Clock time for this row. The leftover kilometer uses its own duration, not a dash.
    var listedTimeText: String {
        Format.clock(listedDuration)
    }

    /// `1.00` for a full kilometer. The leftover row is its real distance, never 「未满」.
    var listedDistanceText: String {
        if partial {
            return Format.kilometers(listedDistanceMeters)
        }
        return "1.00"
    }
}
