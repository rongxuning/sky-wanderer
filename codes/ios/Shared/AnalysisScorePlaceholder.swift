import Foundation

/// Axes, window, and chart geometry for the analysis score card.
///
/// The radar numbers come from `AnalysisScore`, using the workouts in the
/// period selected on the analysis page. `isFrameworkPlaceholder` stays on the
/// model so a card still says it was measured from workouts.
enum AnalysisScoreDimension: String, CaseIterable, Identifiable, Equatable {
    /// Clockwise from the top of the radar.
    case stamina = "体力"
    case strength = "力量"
    case power = "爆发"
    case variety = "多样"
    case technique = "技术"
    case experience = "经验"
    case will = "意志"
    case recovery = "恢复"

    var id: String { rawValue }
    var title: String { rawValue }
}

/// One point on a score chart. The score is 0...100.
struct AnalysisScoreSample: Equatable {
    var date: Date
    /// 0...100 on the sparkline axis.
    var score: Int
}

struct AnalysisScoreTrend: Equatable {
    var dimension: AnalysisScoreDimension
    var samples: [AnalysisScoreSample]
}

/// Inclusive range drawn under 「近三个月」. Always three calendar months, ending at `end`.
struct AnalysisScoreWindow: Equatable {
    var start: Date
    var end: Date

    /// `end` minus three calendar months, in `calendar`. A short destination month clamps
    /// to its last day (May 31 minus three months is February 28 or 29). This is not 90 days.
    static func lastThreeMonths(ending now: Date, calendar: Calendar = AnalysisScoreCalendar.shanghai) -> AnalysisScoreWindow {
        let start = calendar.date(byAdding: .month, value: -3, to: now) ?? now
        return AnalysisScoreWindow(start: start, end: now)
    }
}

enum AnalysisScoreCalendar {
    static var shanghai: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }
}

/// What the score card draws.
struct AnalysisScoreCardModel: Equatable {
    /// False. Kept so a card still says whether it came from the old sample generator.
    var isFrameworkPlaceholder: Bool
    /// Weighted sum of the eight axis integers. Shown next to 「综合评分」.
    var composite: Int
    /// Current score for each axis, from the workouts in the selected period.
    var current: [AnalysisScoreDimension: Int]
    var trends: [AnalysisScoreTrend]
    var window: AnalysisScoreWindow
    /// Bars under the score module. Period cards use one training-score sample per bucket.
    var chartSamples: [AnalysisScoreSample]
}

/// y is up. Radar vertices and sparkline samples both use this.
struct AnalysisChartPoint: Equatable {
    var x: Double
    var y: Double
}

enum AnalysisRadarLayout {
    static let vertexCount = 8
    static let scoreMaximum = 100
    /// Primary fill under the radar line. Stays inside 0.12...0.20. Not a second palette.
    static let fillOpacity = 0.16
    /// Grid rings at 25, 50, 75, and 100.
    static let ringFractions: [Double] = [0.25, 0.5, 0.75, 1]

    /// Unit vertex, clockwise from the top. Index 0 is 体力.
    static func unitVertex(index: Int) -> AnalysisChartPoint {
        let count = Double(vertexCount)
        let angle = Double.pi / 2 - (Double(index) * 2 * Double.pi / count)
        return AnalysisChartPoint(x: cos(angle), y: sin(angle))
    }

    /// Score 0 is the origin. Score 100 is the unit vertex. Values outside 0...100 clamp.
    static func point(index: Int, score: Int) -> AnalysisChartPoint {
        let clamped = min(scoreMaximum, max(0, score))
        let scale = Double(clamped) / Double(scoreMaximum)
        let unit = unitVertex(index: index)
        return AnalysisChartPoint(x: unit.x * scale, y: unit.y * scale)
    }

    /// `scores` follows `AnalysisScoreDimension.allCases`, clockwise from the top.
    static func polygon(scores: [Int]) -> [AnalysisChartPoint] {
        scores.enumerated().map { point(index: $0.offset, score: $0.element) }
    }
}

enum AnalysisSparklineLayout {
    static let axisMinimum = 0
    static let axisMaximum = 100

    /// x is 0...1 across `window`. y is 0...1 where 0 is the axis minimum and 1 is 100.
    /// Samples outside the window are left out. Scores outside 0...100 clamp onto the axis.
    /// A window that is a single instant still draws that sample at the trailing edge.
    static func normalized(samples: [AnalysisScoreSample], window: AnalysisScoreWindow) -> [AnalysisChartPoint] {
        let span = window.end.timeIntervalSince(window.start)
        return samples.compactMap { sample in
            guard sample.date >= window.start, sample.date <= window.end else { return nil }
            let x: Double
            if span > 0 {
                x = min(1, max(0, sample.date.timeIntervalSince(window.start) / span))
            } else {
                x = 1
            }
            let clamped = min(axisMaximum, max(axisMinimum, sample.score))
            let y = Double(clamped - axisMinimum) / Double(axisMaximum - axisMinimum)
            return AnalysisChartPoint(x: x, y: y)
        }
    }
}

enum AnalysisScorePlaceholder {
    /// Thirteen points from the start of the three-month window to `now`.
    static let sampleCount = AnalysisScore.trendSampleCount

    /// Current scores in radar order. A missing axis is 0 so the polygon still has eight vertices.
    static func orderedScores(_ current: [AnalysisScoreDimension: Int]) -> [Int] {
        AnalysisScore.orderedScores(current)
    }

    static func sampleDates(in window: AnalysisScoreWindow) -> [Date] {
        guard sampleCount > 1 else { return [window.end] }
        let span = window.end.timeIntervalSince(window.start)
        return (0..<sampleCount).map { index in
            if index == 0 { return window.start }
            if index == sampleCount - 1 { return window.end }
            let fraction = Double(index) / Double(sampleCount - 1)
            return window.start.addingTimeInterval(span * fraction)
        }
    }
}

/// Analysis page data. `window` selects both the summary and the score cards.
struct AnalysisPageSnapshot {
    var stats: TrainingStats
    /// Eight-axis score for `window`, plus training-score bars across that same range.
    var score: AnalysisScoreCardModel
}

enum AnalysisPageFrame {
    /// Changing `window` changes `stats` and recomputes the eight axes from that period.
    static func snapshot(
        workouts: [WorkoutRecord],
        window: StatsWindow,
        now: Date = Date()
    ) -> AnalysisPageSnapshot {
        AnalysisPageSnapshot(
            stats: RecordStats.make(workouts: workouts, window: window, now: now),
            score: AnalysisPeriodScore.card(workouts: workouts, window: window, anchor: now, now: now)
        )
    }
}

/// 「综合评分」 and the bar chart under it, for the analysis period on screen.
///
/// The radar and the composite use `AnalysisScore` on the workouts in this
/// period only. 周 / 月 / 年 / 总 therefore recompute the eight axes. The bars
/// stay the summary's training score (心率 / 180，上限 100，按经过时间加权),
/// one sample per day, month, or year. An empty period scores 0.
enum AnalysisPeriodScore {
    static func title(for window: StatsWindow) -> String {
        switch window {
        case .week: return "本周"
        case .month: return "本月"
        case .year: return "本年"
        case .all: return "全部"
        }
    }

    static func card(
        workouts: [WorkoutRecord],
        window: StatsWindow,
        anchor: Date,
        now: Date = Date(),
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> AnalysisScoreCardModel {
        let matched = RecordStats.matching(workouts, window: window, now: anchor)
        let buckets = buckets(window: window, anchor: anchor, matched: matched, calendar: calendar)
        let samples = buckets.map { bucket in
            let inside = matched.filter { $0.start >= bucket.start && $0.start < bucket.end }
            let score = Int(RecordStats.trainingScore(of: inside).rounded())
            return AnalysisScoreSample(date: bucket.start, score: score)
        }
        // Inclusive, and only as far as the last bucket that belongs to this period.
        // `bucket.end` is the next day, month, or year, which the chart would draw as a tick.
        let scoreWindow = AnalysisScoreWindow(
            start: buckets.first?.start ?? anchor,
            end: samples.last?.date ?? buckets.first?.start ?? anchor
        )
        let periodEnd = buckets.last?.end ?? anchor
        // Score the whole period, but not days that have not happened yet.
        let asOf = periodEnd > now ? now : periodEnd.addingTimeInterval(-1)
        let axes = AnalysisScore.card(workouts: matched, now: asOf, calendar: calendar)
        return AnalysisScoreCardModel(
            isFrameworkPlaceholder: false,
            composite: axes.composite,
            current: axes.current,
            trends: axes.trends,
            window: scoreWindow,
            chartSamples: samples
        )
    }

    private struct Bucket {
        var start: Date
        var end: Date
    }

    private static func buckets(
        window: StatsWindow,
        anchor: Date,
        matched: [WorkoutRecord],
        calendar: Calendar
    ) -> [Bucket] {
        switch window {
        case .week:
            let start = AnalysisCalendarLayout.startOfWeek(containing: anchor, calendar: calendar)
            return dayBuckets(from: start, count: 7, calendar: calendar)
        case .month:
            guard let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: anchor)),
                  let days = calendar.range(of: .day, in: .month, for: monthStart)
            else { return dayBuckets(from: anchor, count: 1, calendar: calendar) }
            return dayBuckets(from: monthStart, count: days.count, calendar: calendar)
        case .year:
            let year = calendar.component(.year, from: anchor)
            return (1...12).compactMap { month in
                guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                      let end = calendar.date(byAdding: .month, value: 1, to: start)
                else { return nil }
                return Bucket(start: start, end: end)
            }
        case .all:
            let years = matched.map { calendar.component(.year, from: $0.start) }
            guard let low = years.min(), let high = years.max() else {
                return dayBuckets(from: calendar.startOfDay(for: anchor), count: 1, calendar: calendar)
            }
            if low == high {
                guard let start = calendar.date(from: DateComponents(year: low, month: 1, day: 1)) else {
                    return dayBuckets(from: anchor, count: 1, calendar: calendar)
                }
                return monthBuckets(from: start, count: 12, calendar: calendar)
            }
            return (low...high).compactMap { year in
                guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
                      let end = calendar.date(byAdding: .year, value: 1, to: start)
                else { return nil }
                return Bucket(start: start, end: end)
            }
        }
    }

    private static func dayBuckets(from start: Date, count: Int, calendar: Calendar) -> [Bucket] {
        (0..<count).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                  let end = calendar.date(byAdding: .day, value: 1, to: day)
            else { return nil }
            return Bucket(start: day, end: end)
        }
    }

    private static func monthBuckets(from start: Date, count: Int, calendar: Calendar) -> [Bucket] {
        (0..<count).compactMap { offset in
            guard let month = calendar.date(byAdding: .month, value: offset, to: start),
                  let end = calendar.date(byAdding: .month, value: 1, to: month)
            else { return nil }
            return Bucket(start: month, end: end)
        }
    }
}
