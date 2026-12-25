import Foundation

/// The 24 solar terms, ordered by the sun’s apparent ecliptic longitude.
/// Each term starts when that longitude is reached and lasts until the next term.
enum SolarTerm: Int, CaseIterable, Equatable {
    case springEquinox = 0
    case pureBrightness
    case grainRain
    case startOfSummer
    case grainBuds
    case grainInEar
    case summerSolstice
    case lesserHeat
    case greaterHeat
    case startOfAutumn
    case endOfHeat
    case whiteDew
    case autumnEquinox
    case coldDew
    case frostDescent
    case startOfWinter
    case lesserSnow
    case greaterSnow
    case winterSolstice
    case lesserCold
    case greaterCold
    case startOfSpring
    case rainWater
    case awakeningOfInsects

    /// Start longitude in degrees. 春分 is 0°, each later term adds 15°.
    var startLongitude: Double {
        Double(rawValue) * 15
    }

    var displayName: String {
        switch self {
        case .springEquinox: return "春分"
        case .pureBrightness: return "清明"
        case .grainRain: return "谷雨"
        case .startOfSummer: return "立夏"
        case .grainBuds: return "小满"
        case .grainInEar: return "芒种"
        case .summerSolstice: return "夏至"
        case .lesserHeat: return "小暑"
        case .greaterHeat: return "大暑"
        case .startOfAutumn: return "立秋"
        case .endOfHeat: return "处暑"
        case .whiteDew: return "白露"
        case .autumnEquinox: return "秋分"
        case .coldDew: return "寒露"
        case .frostDescent: return "霜降"
        case .startOfWinter: return "立冬"
        case .lesserSnow: return "小雪"
        case .greaterSnow: return "大雪"
        case .winterSolstice: return "冬至"
        case .lesserCold: return "小寒"
        case .greaterCold: return "大寒"
        case .startOfSpring: return "立春"
        case .rainWater: return "雨水"
        case .awakeningOfInsects: return "惊蛰"
        }
    }

    /// Asset catalog name for this term’s top-bar banner. Nil keeps the current solid fill.
    /// Add another term by returning its imageset name here.
    var topBarBannerAssetName: String? {
        switch self {
        case .winterSolstice:
            return "WinterSolsticeBanner"
        default:
            return nil
        }
    }

    var next: SolarTerm {
        SolarTerm(rawValue: (rawValue + 1) % SolarTerm.allCases.count) ?? .springEquinox
    }
}

/// Solar-term windows in Asia/Shanghai.
///
/// 交节 is the instant the sun’s apparent longitude reaches the term’s start.
/// 冬至 runs from that instant up to, but not including, 小寒.
enum SolarTermCalendar {
    static let timeZone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600)!

    static var shanghai: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = timeZone
        return calendar
    }

    static func term(at date: Date) -> SolarTerm {
        let longitude = apparentSolarLongitude(at: date)
        let index = Int(floor(longitude / 15.0)) % SolarTerm.allCases.count
        return SolarTerm(rawValue: index) ?? .springEquinox
    }

    static func bannerAssetName(at date: Date) -> String? {
        term(at: date).topBarBannerAssetName
    }

    /// Instant the given term starts in `year`, searched in Asia/Shanghai.
    /// 小寒 and the other January terms belong to that civil year.
    static func start(of term: SolarTerm, year: Int) -> Date? {
        let calendar = shanghai
        guard let yearStart = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let yearEnd = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1))
        else {
            return nil
        }
        return crossing(longitude: term.startLongitude, from: yearStart, to: yearEnd)
    }

    /// Sun apparent ecliptic longitude in degrees, 0..<360. NOAA solar calculator.
    static func apparentSolarLongitude(at date: Date) -> Double {
        let jd = date.timeIntervalSince1970 / 86400.0 + 2440587.5
        let t = (jd - 2451545.0) / 36525.0
        return wrap360(sunApparentLong(t))
    }

    private static func crossing(longitude target: Double, from start: Date, to end: Date) -> Date? {
        var low = start
        var high = end
        let startLon = apparentSolarLongitude(at: start)
        // Walk forward until the longitude has passed the target, handling the 360→0 wrap.
        let steps = 400
        let span = end.timeIntervalSince(start)
        var previous = start
        var previousLon = startLon
        for step in 1...steps {
            let sample = start.addingTimeInterval(span * Double(step) / Double(steps))
            let lon = apparentSolarLongitude(at: sample)
            if crossed(previousLon, lon, target: target) {
                low = previous
                high = sample
                break
            }
            previous = sample
            previousLon = lon
            if step == steps {
                return nil
            }
        }
        for _ in 0..<40 {
            let mid = Date(timeIntervalSince1970: (low.timeIntervalSince1970 + high.timeIntervalSince1970) / 2)
            if crossed(apparentSolarLongitude(at: low), apparentSolarLongitude(at: mid), target: target)
                || longitudeDistance(apparentSolarLongitude(at: mid), target) < 1e-6 {
                high = mid
            } else {
                low = mid
            }
        }
        // Binary search can land a fraction of a second before the longitude is reached.
        var result = high
        var nudges = 0
        while !hasReached(apparentSolarLongitude(at: result), target: target), nudges < 180 {
            result = result.addingTimeInterval(1)
            nudges += 1
        }
        return result
    }

    /// True once longitude is at `target` or has moved past it by less than 180°.
    private static func hasReached(_ longitude: Double, target: Double) -> Bool {
        wrap360(longitude - target) < 180
    }

    private static func crossed(_ from: Double, _ to: Double, target: Double) -> Bool {
        let startGap = longitudeDistance(from, target)
        if startGap < 1e-4 { return true }
        let delta = wrap360(to - from)
        let toTarget = wrap360(target - from)
        return delta > 0 && toTarget <= delta + 1e-6
    }

    private static func longitudeDistance(_ a: Double, _ b: Double) -> Double {
        let delta = abs(wrap360(a) - wrap360(b))
        return min(delta, 360 - delta)
    }

    private static func wrap360(_ value: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: 360)
        return remainder < 0 ? remainder + 360 : remainder
    }

    private static func geomMeanLongSun(_ t: Double) -> Double {
        wrap360(280.46646 + t * (36000.76983 + t * 0.0003032))
    }

    private static func geomMeanAnomalySun(_ t: Double) -> Double {
        357.52911 + t * (35999.05029 - 0.0001537 * t)
    }

    private static func eccentricity(_ t: Double) -> Double {
        0.016708634 - t * (0.000042037 + 0.0000001267 * t)
    }

    private static func sunEqOfCenter(_ t: Double) -> Double {
        let anomaly = geomMeanAnomalySun(t) * .pi / 180
        return sin(anomaly) * (1.914602 - t * (0.004817 + 0.000014 * t))
            + sin(2 * anomaly) * (0.019993 - 0.000101 * t)
            + sin(3 * anomaly) * 0.000289
    }

    private static func sunApparentLong(_ t: Double) -> Double {
        let omega = 125.04 - 1934.136 * t
        return geomMeanLongSun(t) + sunEqOfCenter(t) - 0.00569 - 0.00478 * sin(omega * .pi / 180)
    }
}
