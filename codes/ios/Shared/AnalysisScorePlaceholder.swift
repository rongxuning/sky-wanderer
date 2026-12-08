import Foundation

/// Framework sample for the analysis radar outline.
///
/// `compositeScore` and `series` give the eight axes a shape. They are not a
/// training formula. `AnalysisPeriodScore` scales that outline by the selected
/// period's training score and draws the bars from the workouts in that period.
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

/// One sample on a dimension's three-month line. The score is a placeholder, not a formula.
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
    /// True while the radar outline still comes from `AnalysisScorePlaceholder`.
    var isFrameworkPlaceholder: Bool
    /// Shown in primary next to 「综合评分」.
    var composite: Int
    /// Current score for each radar axis.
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
    /// The type is a stand-in. Callers should not treat `card(now:)` as a measured score.
    static let isFrameworkPlaceholder = true
    /// Hand-picked sample. Not the mean of the eight axes and not a load formula.
    static let compositeScore = 73
    static let sampleCount = 13

    /// Thirteen points from the start of the three-month window to `now`.
    /// Each line is a different shape so the radar is not a regular octagon and the
    /// sparklines are not flat. Still not derived from workouts.
    static let series: [AnalysisScoreDimension: [Int]] = [
        .stamina: [42, 45, 48, 52, 55, 58, 61, 64, 66, 69, 72, 75, 78],
        .strength: [70, 68, 66, 69, 73, 71, 67, 64, 68, 72, 74, 73, 71],
        .power: [38, 44, 72, 41, 49, 80, 46, 53, 76, 50, 43, 68, 62],
        .variety: [28, 31, 34, 36, 40, 43, 47, 49, 52, 55, 58, 61, 64],
        .technique: [84, 86, 85, 82, 79, 76, 80, 83, 87, 86, 84, 86, 88],
        .experience: [46, 48, 49, 51, 52, 54, 55, 57, 58, 60, 62, 64, 67],
        .will: [74, 68, 60, 52, 44, 40, 47, 55, 63, 69, 73, 75, 77],
        .recovery: [61, 74, 52, 70, 48, 66, 57, 73, 51, 69, 60, 76, 64]
    ]

    /// Stable sample for `now`. The same instant always returns the same card.
    /// There is no `workouts` argument: this does not read training records.
    static func card(now: Date = Date(), calendar: Calendar = AnalysisScoreCalendar.shanghai) -> AnalysisScoreCardModel {
        let window = AnalysisScoreWindow.lastThreeMonths(ending: now, calendar: calendar)
        let dates = sampleDates(in: window)
        let trends = AnalysisScoreDimension.allCases.map { dimension in
            let values = series[dimension] ?? Array(repeating: 0, count: sampleCount)
            let samples = zip(dates, values).map { AnalysisScoreSample(date: $0, score: $1) }
            return AnalysisScoreTrend(dimension: dimension, samples: samples)
        }
        var current: [AnalysisScoreDimension: Int] = [:]
        for trend in trends {
            current[trend.dimension] = trend.samples.last?.score ?? 0
        }
        return AnalysisScoreCardModel(
            isFrameworkPlaceholder: true,
            composite: compositeScore,
            current: current,
            trends: trends,
            window: window,
            chartSamples: trends.first?.samples ?? []
        )
    }

    /// Current scores in radar order. A missing axis is 0 so the polygon still has eight vertices.
    static func orderedScores(_ current: [AnalysisScoreDimension: Int]) -> [Int] {
        AnalysisScoreDimension.allCases.map { current[$0] ?? 0 }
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
    /// Training score for `window`, plus bars across that same range.
    var score: AnalysisScoreCardModel
}

enum AnalysisPageFrame {
    /// Changing `window` changes `stats` and the score cards together.
    static func snapshot(
        workouts: [WorkoutRecord],
        window: StatsWindow,
        now: Date = Date()
    ) -> AnalysisPageSnapshot {
        AnalysisPageSnapshot(
            stats: RecordStats.make(workouts: workouts, window: window, now: now),
            score: AnalysisPeriodScore.card(workouts: workouts, window: window, anchor: now)
        )
    }
}

/// 「综合评分」 and the bar chart under it, for the analysis period on screen.
///
/// The number and the bars are the same training score as the summary
/// （心率 / 180，上限 100，按经过时间加权）. Buckets follow the period:
/// days in a week or month, months in a year, years across 总.
/// The radar outline is still the framework sample, scaled by that score,
/// until each axis has its own formula. An empty period scores 0.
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
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> AnalysisScoreCardModel {
        let matched = RecordStats.matching(workouts, window: window, now: anchor)
        let composite = Int(RecordStats.trainingScore(of: matched).rounded())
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
        return AnalysisScoreCardModel(
            isFrameworkPlaceholder: false,
            composite: composite,
            current: scaledRadar(score: composite),
            trends: [AnalysisScoreTrend(dimension: .stamina, samples: samples)],
            window: scoreWindow,
            chartSamples: samples
        )
    }

    /// Framework axis shape, scaled so the outline tracks this period's training score.
    private static func scaledRadar(score: Int) -> [AnalysisScoreDimension: Int] {
        guard score > 0, AnalysisScorePlaceholder.compositeScore > 0 else {
            return Dictionary(uniqueKeysWithValues: AnalysisScoreDimension.allCases.map { ($0, 0) })
        }
        let factor = Double(score) / Double(AnalysisScorePlaceholder.compositeScore)
        var current: [AnalysisScoreDimension: Int] = [:]
        for dimension in AnalysisScoreDimension.allCases {
            let sample = AnalysisScorePlaceholder.series[dimension]?.last ?? 0
            current[dimension] = min(100, max(0, Int((Double(sample) * factor).rounded())))
        }
        return current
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
