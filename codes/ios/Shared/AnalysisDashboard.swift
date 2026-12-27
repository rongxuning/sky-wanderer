import Foundation

/// Dashboard math for the analysis tab.
///
/// Every number is derived from stored `WorkoutRecord` rows. Empty inputs stay
/// empty: the UI writes 「暂无数据」 instead of a stand-in score. HRV, sleep, and
/// resting heart rate are not inferred from workout count or calories.
enum AnalysisDashboard {
    static let missing = "暂无数据"

    // MARK: - Period

    /// Inclusive start and exclusive end of the selected 周 / 月 / 年 / 总.
    /// 总 starts at the earliest workout, or at `anchor` when the history is empty.
    static func bounds(
        window: StatsWindow,
        anchor: Date,
        earliestWorkout: Date?,
        now: Date = Date(),
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> (start: Date, end: Date) {
        switch window {
        case .week:
            let start = AnalysisCalendarLayout.startOfWeek(containing: anchor, calendar: calendar)
            let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start
            return (start, end)
        case .month:
            let start = calendar.date(from: calendar.dateComponents([.year, .month], from: anchor)) ?? anchor
            let end = calendar.date(byAdding: .month, value: 1, to: start) ?? start
            return (start, end)
        case .year:
            let year = calendar.component(.year, from: anchor)
            let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? anchor
            let end = calendar.date(byAdding: .year, value: 1, to: start) ?? start
            return (start, end)
        case .all:
            let start = calendar.startOfDay(for: earliestWorkout ?? anchor)
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            return (start, end)
        }
    }

    /// Previous 周 / 月 / 年. 总 has no previous period.
    static func previousAnchor(
        window: StatsWindow,
        anchor: Date,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Date? {
        AnalysisPeriodAnchor.page(anchor: anchor, window: window, by: -1, calendar: calendar)
    }

    static func workouts(
        _ workouts: [WorkoutRecord],
        window: StatsWindow,
        anchor: Date
    ) -> [WorkoutRecord] {
        RecordStats.matching(workouts, window: window, now: anchor)
    }

    // MARK: - Overview

    static func overview(
        workouts: [WorkoutRecord],
        window: StatsWindow,
        anchor: Date,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> AnalysisOverview {
        let current = RecordStats.make(workouts: workouts, window: window, now: anchor)
        let previous: TrainingStats?
        if let previousAnchor = previousAnchor(window: window, anchor: anchor, calendar: calendar) {
            previous = RecordStats.make(workouts: workouts, window: window, now: previousAnchor)
        } else {
            previous = nil
        }
        let duration = Self.workouts(workouts, window: window, anchor: anchor)
            .reduce(0.0) { $0 + $1.trainingDuration }
        let previousDuration: Double?
        if let previousAnchor = previousAnchor(window: window, anchor: anchor, calendar: calendar) {
            previousDuration = Self.workouts(workouts, window: window, anchor: previousAnchor)
                .reduce(0.0) { $0 + $1.trainingDuration }
        } else {
            previousDuration = nil
        }
        let matched = Self.workouts(workouts, window: window, anchor: anchor)
        return AnalysisOverview(
            distanceMeters: current.distanceMeters,
            durationSeconds: duration,
            energyKilocalories: current.totalEnergyKilocalories,
            trainingScore: current.trainingScore,
            count: current.count,
            elevationGainMeters: current.elevationGainMeters,
            totalLoad: current.totalSessionLoad,
            averageHeartRate: current.averageHeartRate,
            averageCadence: current.averageCadence,
            averageStrideMeters: current.averageStrideMeters,
            averageVerticalOscillationCm: durationWeighted(matched) { seriesMean($0.verticalOscillation) / 10 },
            averageGroundContactMs: durationWeighted(matched) { seriesMean($0.groundContact) },
            distanceDelta: delta(current.distanceMeters, previous: previous?.distanceMeters, rule: .higherBetter),
            durationDelta: delta(duration, previous: previousDuration, rule: .higherBetter),
            energyDelta: delta(current.totalEnergyKilocalories, previous: previous?.totalEnergyKilocalories, rule: .higherBetter),
            scoreDelta: delta(current.trainingScore, previous: previous?.trainingScore, rule: .higherBetter)
        )
    }

    /// Mean of positive samples. Empty series stays 0 so the page can say 暂无数据.
    private static func seriesMean(_ points: [SeriesPoint]) -> Double {
        let values = points.map(\.value).filter { $0.isFinite && $0 > 0 }
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }

    private static func durationWeighted(
        _ workouts: [WorkoutRecord],
        value: (WorkoutRecord) -> Double
    ) -> Double {
        let pool = workouts.filter { value($0) > 0 && $0.trainingDuration > 0 }
        let duration = pool.reduce(0) { $0 + $1.trainingDuration }
        guard duration > 0 else { return 0 }
        return pool.reduce(0) { $0 + value($1) * $1.trainingDuration } / duration
    }

    /// Percent change versus the previous period. Nil when there is no previous
    /// period, or when the previous value is 0 and a percent would divide by zero.
    static func delta(
        _ current: Double,
        previous: Double?,
        rule: AnalysisDeltaRule
    ) -> AnalysisDelta? {
        guard let previous else { return nil }
        guard previous.isFinite, current.isFinite else { return nil }
        if previous == 0 {
            if current == 0 { return AnalysisDelta(percent: 0, tone: .flat) }
            return nil
        }
        let percent = (current - previous) / abs(previous) * 100
        guard percent.isFinite else { return nil }
        let tone: AnalysisDeltaTone
        if abs(percent) < 0.5 {
            tone = .flat
        } else {
            switch rule {
            case .higherBetter:
                tone = percent > 0 ? .positive : .negative
            case .lowerBetter:
                tone = percent < 0 ? .positive : .negative
            case .neutral:
                tone = .neutral
            }
        }
        return AnalysisDelta(percent: percent, tone: tone)
    }

    // MARK: - Trend

    static func trend(
        workouts: [WorkoutRecord],
        window: StatsWindow,
        anchor: Date,
        metric: AnalysisTrendMetric,
        comparePrevious: Bool,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> AnalysisTrendSeries {
        let currentPoints = bucketPoints(
            workouts: workouts,
            window: window,
            anchor: anchor,
            metric: metric,
            calendar: calendar
        )
        let previousPoints: [AnalysisTrendPoint]
        if comparePrevious, let previous = previousAnchor(window: window, anchor: anchor, calendar: calendar) {
            previousPoints = bucketPoints(
                workouts: workouts,
                window: window,
                anchor: previous,
                metric: metric,
                calendar: calendar
            )
        } else {
            previousPoints = []
        }
        let values = currentPoints.map(\.value)
        let average = values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
        let peak = values.max() ?? 0
        return AnalysisTrendSeries(
            metric: metric,
            points: currentPoints,
            previousPoints: previousPoints,
            average: average,
            peak: peak
        )
    }

    private static func bucketPoints(
        workouts: [WorkoutRecord],
        window: StatsWindow,
        anchor: Date,
        metric: AnalysisTrendMetric,
        calendar: Calendar
    ) -> [AnalysisTrendPoint] {
        let matched = RecordStats.matching(workouts, window: window, now: anchor)
        let buckets = trendBuckets(window: window, anchor: anchor, matched: matched, calendar: calendar)
        return buckets.map { bucket in
            let inside = matched.filter { $0.start >= bucket.start && $0.start < bucket.end }
            return AnalysisTrendPoint(
                date: bucket.start,
                value: metricValue(inside, metric: metric),
                label: bucket.label
            )
        }
    }

    private static func metricValue(_ workouts: [WorkoutRecord], metric: AnalysisTrendMetric) -> Double {
        switch metric {
        case .distance:
            return workouts.reduce(0) { $0 + $1.distanceMeters } / 1000
        case .duration:
            return workouts.reduce(0) { $0 + $1.trainingDuration } / 60
        case .energy:
            return workouts.reduce(0) { $0 + $1.energyKilocalories }
        case .count:
            return Double(workouts.count)
        case .score:
            return RecordStats.trainingScore(of: workouts)
        case .load:
            return Double(workouts.reduce(0) { $0 + $1.sessionLoad })
        case .climb:
            return workouts.reduce(0) { $0 + $1.elevationGainMeters }
        case .heartRate:
            return durationWeighted(workouts) { $0.resolvedAverageHeartRate }
        case .cadence:
            return durationWeighted(workouts) { $0.resolvedAverageCadence }
        case .stride:
            return durationWeighted(workouts) { $0.averageStrideMeters }
        case .oscillation:
            return durationWeighted(workouts) { seriesMean($0.verticalOscillation) / 10 }
        case .groundContact:
            return durationWeighted(workouts) { seriesMean($0.groundContact) }
        }
    }

    private struct TrendBucket {
        var start: Date
        var end: Date
        var label: String
    }

    private static func trendBuckets(
        window: StatsWindow,
        anchor: Date,
        matched: [WorkoutRecord],
        calendar: Calendar
    ) -> [TrendBucket] {
        switch window {
        case .week:
            let start = AnalysisCalendarLayout.startOfWeek(containing: anchor, calendar: calendar)
            return (0..<7).compactMap { offset in
                guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                      let end = calendar.date(byAdding: .day, value: 1, to: day)
                else { return nil }
                let weekday = AnalysisCalendarLayout.weekdayTitles[offset]
                let dayNumber = calendar.component(.day, from: day)
                let month = calendar.component(.month, from: day)
                return TrendBucket(start: day, end: end, label: "\(month)/\(dayNumber)\n周\(weekday)")
            }
        case .month:
            guard let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: anchor)),
                  let days = calendar.range(of: .day, in: .month, for: monthStart)
            else { return [] }
            return (0..<days.count).compactMap { offset in
                guard let day = calendar.date(byAdding: .day, value: offset, to: monthStart),
                      let end = calendar.date(byAdding: .day, value: 1, to: day)
                else { return nil }
                let dayNumber = calendar.component(.day, from: day)
                return TrendBucket(start: day, end: end, label: "\(dayNumber)")
            }
        case .year:
            let year = calendar.component(.year, from: anchor)
            return (1...12).compactMap { month in
                guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                      let end = calendar.date(byAdding: .month, value: 1, to: start)
                else { return nil }
                return TrendBucket(start: start, end: end, label: "\(month)月")
            }
        case .all:
            let years = matched.map { calendar.component(.year, from: $0.start) }
            guard let low = years.min(), let high = years.max() else {
                let day = calendar.startOfDay(for: anchor)
                let end = calendar.date(byAdding: .day, value: 1, to: day) ?? day
                return [TrendBucket(start: day, end: end, label: "")]
            }
            if low == high {
                guard let start = calendar.date(from: DateComponents(year: low, month: 1, day: 1)) else { return [] }
                return (0..<12).compactMap { offset in
                    guard let month = calendar.date(byAdding: .month, value: offset, to: start),
                          let end = calendar.date(byAdding: .month, value: 1, to: month)
                    else { return nil }
                    return TrendBucket(
                        start: month,
                        end: end,
                        label: "\(calendar.component(.month, from: month))月"
                    )
                }
            }
            return (low...high).compactMap { year in
                guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
                      let end = calendar.date(byAdding: .year, value: 1, to: start)
                else { return nil }
                return TrendBucket(start: start, end: end, label: "\(year)")
            }
        }
    }

    /// Y-axis ceiling. Empty or all-zero series still gets a small positive top
    /// so the plot does not collapse. The top is padded about 15% above the peak.
    static func axisMaximum(_ values: [Double]) -> Double {
        let peak = values.filter(\.isFinite).max() ?? 0
        guard peak > 0 else { return 1 }
        let padded = peak * 1.15
        if padded >= 100 { return (padded / 10).rounded(.up) * 10 }
        if padded >= 10 { return (padded / 2).rounded(.up) * 2 }
        return (padded * 10).rounded(.up) / 10
    }

    // MARK: - Sport mix

    /// One slice per `SportKind` that actually appears. Types with zero sessions
    /// are omitted so the chart does not invent HYROX / CrossFit / 有氧 / 间歇.
    static func sportMix(_ workouts: [WorkoutRecord]) -> [AnalysisSportSlice] {
        let total = workouts.count
        guard total > 0 else { return [] }
        return SportKind.allCases.compactMap { sport in
            let rows = workouts.filter { $0.sport == sport }
            guard !rows.isEmpty else { return nil }
            return AnalysisSportSlice(
                sport: sport,
                count: rows.count,
                durationSeconds: rows.reduce(0) { $0 + $1.trainingDuration },
                energyKilocalories: rows.reduce(0) { $0 + $1.energyKilocalories },
                share: Double(rows.count) / Double(total)
            )
        }
    }

    // MARK: - Ability

    static func ability(
        workouts: [WorkoutRecord],
        window: StatsWindow,
        anchor: Date,
        now: Date = Date(),
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> AnalysisAbilityReport {
        let matched = RecordStats.matching(workouts, window: window, now: anchor)
        let current = AnalysisPeriodScore.card(
            workouts: workouts,
            window: window,
            anchor: anchor,
            now: now,
            calendar: calendar
        )
        let previous: AnalysisScoreCardModel?
        if let previousAnchor = previousAnchor(window: window, anchor: anchor, calendar: calendar) {
            previous = AnalysisPeriodScore.card(
                workouts: workouts,
                window: window,
                anchor: previousAnchor,
                now: now,
                calendar: calendar
            )
        } else {
            previous = nil
        }
        let currentAsOf = scoreAsOf(window: window, anchor: anchor, earliestWorkout: workouts.map(\.start).min(), now: now, calendar: calendar)
        let axes = AnalysisScoreDimension.allCases.map { dimension in
            let supported = supports(dimension, workouts: matched, asOf: currentAsOf, calendar: calendar)
            let score = supported ? current.current[dimension] : nil
            let previousScore: Int?
            if let previous, let previousAnchor = previousAnchor(window: window, anchor: anchor, calendar: calendar) {
                let previousMatched = RecordStats.matching(workouts, window: window, now: previousAnchor)
                let previousAsOf = scoreAsOf(
                    window: window,
                    anchor: previousAnchor,
                    earliestWorkout: workouts.map(\.start).min(),
                    now: now,
                    calendar: calendar
                )
                previousScore = supports(dimension, workouts: previousMatched, asOf: previousAsOf, calendar: calendar)
                    ? previous.current[dimension]
                    : nil
            } else {
                previousScore = nil
            }
            return AnalysisAbilityAxis(
                dimension: dimension,
                score: score,
                previousScore: previousScore,
                note: explanation(dimension)
            )
        }
        let supportedScores = axes.filter { $0.score != nil }
        let composite: Int?
        if supportedScores.isEmpty {
            composite = nil
        } else {
            let weight = supportedScores.reduce(0.0) { $0 + (AnalysisScore.weights[$1.dimension] ?? 0) }
            let raw = supportedScores.reduce(0.0) { partial, axis in
                partial + (AnalysisScore.weights[axis.dimension] ?? 0) * Double(axis.score ?? 0)
            }
            composite = weight > 0 ? Int((raw / weight).rounded()) : nil
        }
        return AnalysisAbilityReport(
            composite: composite,
            axes: axes,
            trends: current.trends
        )
    }

    /// Instant `AnalysisScore` uses when scoring this period: now, or the last
    /// moment of a period that has already ended.
    static func scoreAsOf(
        window: StatsWindow,
        anchor: Date,
        earliestWorkout: Date?,
        now: Date = Date(),
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Date {
        let range = bounds(window: window, anchor: anchor, earliestWorkout: earliestWorkout, now: now, calendar: calendar)
        return range.end > now ? now : range.end.addingTimeInterval(-1)
    }

    /// A dimension is supported only when `AnalysisScore` would actually read
    /// that signal. Strength, power, variety, and technique look at the last
    /// 28 days before `asOf`; 意志 looks at 84 days. A computed 0 with no
    /// signal is not a score.
    static func supports(
        _ dimension: AnalysisScoreDimension,
        workouts: [WorkoutRecord],
        asOf: Date,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Bool {
        let seen = workouts.filter { $0.start <= asOf }
        guard !seen.isEmpty else { return false }
        let recentStart = calendar.date(
            byAdding: .day,
            value: -(AnalysisScore.recentDays - 1),
            to: calendar.startOfDay(for: asOf)
        ) ?? asOf
        let willStart = calendar.date(
            byAdding: .day,
            value: -(AnalysisScore.willDays - 1),
            to: calendar.startOfDay(for: asOf)
        ) ?? asOf
        let recent = seen.filter { $0.start >= recentStart }
        let willing = seen.filter { $0.start >= willStart }
        switch dimension {
        case .stamina:
            return seen.contains { $0.resolvedAverageHeartRate > 0 }
        case .strength:
            return recent.contains { $0.sport == .functionalStrength || $0.elevationGainMeters >= 30 }
        case .power:
            return recent.contains { workout in
                if workout.sport == .hiit { return true }
                return AnalysisScore.impulse(of: workout).anaerobic > 0
            }
        case .variety:
            return !recent.isEmpty
        case .technique:
            return recent.contains { workout in
                guard workout.sport.isRunFamily else { return false }
                if workout.resolvedAverageCadence > 0 { return true }
                if workout.groundContact.contains(where: { $0.value > 0 }) { return true }
                if workout.verticalOscillation.contains(where: { $0.value > 0 }) { return true }
                return workout.paceSeries.filter { $0.value > 0 }.count >= 5
            }
        case .experience:
            return true
        case .will:
            return !willing.isEmpty
        case .recovery:
            return seen.contains { workout in
                workout.resolvedAverageHeartRate > 0
                    || workout.sport == .hiit
                    || workout.aerobicRecoveryHeartRate > 0
            }
        }
    }

    static func explanation(_ dimension: AnalysisScoreDimension) -> String {
        switch dimension {
        case .stamina:
            return "看近一段时间有氧心率负荷（Z1–Z3）。没有可用心率时不计。"
        case .strength:
            return "看力量训练分钟和爬升。没有这两项时不计。"
        case .power:
            return "看 Z4–Z5 负荷，或综合训练次数。没有高强度信号时不计。"
        case .variety:
            return "看运动类型数量和每日负荷是否单一。"
        case .technique:
            return "看跑步步频、触地、垂直振幅和配速平稳度。缺的信号不记成 0。"
        case .experience:
            return "看累计训练次数，停训会按半衰期回落。"
        case .will:
            return "看连续出勤周数，以及长距离和高强度次数。"
        case .recovery:
            return "看急性与慢性负荷比。有结束后一分钟心率下降时再计入。没有心率和综合训练时不计。这不是 HRV 或睡眠评分。"
        }
    }

    // MARK: - Performance

    static func performance(
        workouts: [WorkoutRecord],
        window: StatsWindow,
        anchor: Date,
        sport: SportKind?,
        compare: AnalysisCompareTarget,
        now: Date = Date(),
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> AnalysisPerformanceReport {
        let scope = compareScope(window: window, anchor: anchor, compare: compare, now: now, calendar: calendar)
        var currentRows = filtered(workouts, window: scope.currentWindow, anchor: scope.currentAnchor, sport: sport)
        var baselineRows: [WorkoutRecord]
        if let baselineAnchor = scope.baselineAnchor {
            baselineRows = filtered(workouts, window: scope.baselineWindow, anchor: baselineAnchor, sport: sport)
        } else {
            baselineRows = []
        }
        // A week that starts in the displayed month or year can run past its end.
        // 上周 from those pages keeps only the days the page is showing, and the
        // previous week keeps the same weekdays so the two sides stay the same length.
        if compare == .lastWeek, window == .month || window == .year,
           let ranges = alignedLastWeekRanges(
            currentAnchor: scope.currentAnchor,
            window: window,
            periodAnchor: anchor,
            calendar: calendar
           ) {
            currentRows = currentRows.filter { ranges.current.contains($0.start) }
            baselineRows = baselineRows.filter { ranges.baseline.contains($0.start) }
        }
        let family: AnalysisPerformanceFamily
        if let sport {
            family = sport.isRunFamily || sport.listShowsRouteMetrics ? .route : .mixed
        } else if currentRows.contains(where: { $0.sport.isRunFamily || $0.sport.listShowsRouteMetrics }) {
            family = currentRows.allSatisfy({ $0.sport.listShowsRouteMetrics || $0.sport.isRunFamily }) ? .route : .mixed
        } else {
            family = .mixed
        }
        return AnalysisPerformanceReport(
            family: family,
            metrics: family == .route
                ? routeMetrics(current: currentRows, baseline: baselineRows, hasBaseline: scope.baselineAnchor != nil)
                : mixedMetrics(current: currentRows, baseline: baselineRows, hasBaseline: scope.baselineAnchor != nil),
            zoneShares: zoneShares(currentRows)
        )
    }

    /// 上期 keeps the page window. 上周 always compares week with week.
    /// 上月 always compares month with month, so a week total is never set
    /// against a whole month.
    ///
    /// Year mode stores January 1, and a month opened from the year calendar
    /// stores day 1. 上周 / 上月 therefore resolve against the period on screen,
    /// not against that stored day.
    private static func compareScope(
        window: StatsWindow,
        anchor: Date,
        compare: AnalysisCompareTarget,
        now: Date,
        calendar: Calendar
    ) -> (currentWindow: StatsWindow, currentAnchor: Date, baselineWindow: StatsWindow, baselineAnchor: Date?) {
        switch compare {
        case .previous:
            return (
                window,
                anchor,
                window,
                previousAnchor(window: window, anchor: anchor, calendar: calendar)
            )
        case .lastWeek:
            let current = weekAnchor(for: window, anchor: anchor, now: now, calendar: calendar)
            return (
                .week,
                current,
                .week,
                calendar.date(byAdding: .day, value: -7, to: current)
            )
        case .lastMonth:
            let current = monthAnchor(for: window, anchor: anchor, now: now, calendar: calendar)
            return (
                .month,
                current,
                .month,
                calendar.date(byAdding: .month, value: -1, to: current)
            )
        }
    }

    /// The week 上周 should treat as current for the page on screen.
    private static func weekAnchor(
        for window: StatsWindow,
        anchor: Date,
        now: Date,
        calendar: Calendar
    ) -> Date {
        switch window {
        case .week:
            return anchor
        case .month:
            let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: anchor)) ?? anchor
            let monthEnd = calendar.date(byAdding: .month, value: 1, to: monthStart) ?? monthStart
            let lastInstant = monthEnd.addingTimeInterval(-1)
            if now >= monthStart && now < monthEnd { return min(now, lastInstant) }
            return lastInstant
        case .year, .all:
            let year = calendar.component(.year, from: window == .all ? now : anchor)
            let nowYear = calendar.component(.year, from: now)
            if year == nowYear { return now }
            return calendar.date(from: DateComponents(year: year, month: 12, day: 31)) ?? anchor
        }
    }

    /// The month 上月 should treat as current for the page on screen.
    private static func monthAnchor(
        for window: StatsWindow,
        anchor: Date,
        now: Date,
        calendar: Calendar
    ) -> Date {
        switch window {
        case .week, .month:
            return anchor
        case .year:
            let year = calendar.component(.year, from: anchor)
            let nowYear = calendar.component(.year, from: now)
            if year == nowYear { return now }
            return calendar.date(from: DateComponents(year: year, month: 12, day: 1)) ?? anchor
        case .all:
            return now
        }
    }

    /// Days of the current week that fall inside the displayed month or year,
    /// and the same span one week earlier.
    private static func alignedLastWeekRanges(
        currentAnchor: Date,
        window: StatsWindow,
        periodAnchor: Date,
        calendar: Calendar
    ) -> (current: Range<Date>, baseline: Range<Date>)? {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: currentAnchor) else { return nil }
        let periodStart: Date
        let periodEnd: Date
        switch window {
        case .month:
            let parts = calendar.dateComponents([.year, .month], from: periodAnchor)
            guard let start = calendar.date(from: parts),
                  let end = calendar.date(byAdding: .month, value: 1, to: start) else { return nil }
            periodStart = start
            periodEnd = end
        case .year:
            let parts = calendar.dateComponents([.year], from: periodAnchor)
            guard let start = calendar.date(from: parts),
                  let end = calendar.date(byAdding: .year, value: 1, to: start) else { return nil }
            periodStart = start
            periodEnd = end
        case .week, .all:
            return nil
        }
        let currentStart = max(week.start, periodStart)
        let currentEnd = min(week.end, periodEnd)
        guard currentEnd > currentStart,
              let baselineStart = calendar.date(byAdding: .day, value: -7, to: currentStart),
              let baselineEnd = calendar.date(byAdding: .day, value: -7, to: currentEnd) else { return nil }
        return (currentStart..<currentEnd, baselineStart..<baselineEnd)
    }

    private static func filtered(
        _ workouts: [WorkoutRecord],
        window: StatsWindow,
        anchor: Date,
        sport: SportKind?
    ) -> [WorkoutRecord] {
        let matched = RecordStats.matching(workouts, window: window, now: anchor)
        guard let sport else { return matched }
        return matched.filter { $0.sport == sport }
    }

    private static func routeMetrics(
        current: [WorkoutRecord],
        baseline: [WorkoutRecord],
        hasBaseline: Bool
    ) -> [AnalysisMetricCell] {
        let stats = RecordStats.make(workouts: current, window: .all)
        let previous = hasBaseline ? RecordStats.make(workouts: baseline, window: .all) : nil
        let bestPace = current.map(\.averagePaceSecPerKm).filter { $0 > 0 }.min()
        let previousBest = baseline.map(\.averagePaceSecPerKm).filter { $0 > 0 }.min()
        let maxHeart = current.compactMap(maxHeartRate).max()
        let previousMaxHeart = baseline.compactMap(maxHeartRate).max()
        return [
            cell("总距离", value: stats.distanceMeters > 1 ? String(format: "%.1f km", stats.distanceMeters / 1000) : nil,
                 current: stats.distanceMeters, previous: previous?.distanceMeters, rule: .higherBetter),
            cell("平均配速", value: stats.averagePaceSecPerKm > 0 ? Format.pace(stats.averagePaceSecPerKm) : nil,
                 current: stats.averagePaceSecPerKm, previous: previous?.averagePaceSecPerKm, rule: .lowerBetter),
            cell("最佳配速", value: bestPace.map { Format.pace($0) },
                 current: bestPace ?? 0, previous: previousBest, rule: .lowerBetter),
            cell("平均心率", value: stats.averageHeartRate > 0 ? "\(Int(stats.averageHeartRate.rounded())) bpm" : nil,
                 current: stats.averageHeartRate, previous: previous?.averageHeartRate, rule: .neutral),
            cell("最大心率", value: maxHeart.map { "\(Int($0.rounded())) bpm" },
                 current: maxHeart ?? 0, previous: previousMaxHeart, rule: .neutral),
            cell("平均步频", value: stats.averageCadence > 0 ? "\(Int(stats.averageCadence.rounded()))" : nil,
                 current: stats.averageCadence, previous: previous?.averageCadence, rule: .higherBetter),
            cell("平均步幅", value: stats.averageStrideMeters > 0 ? "\(Int((stats.averageStrideMeters * 100).rounded())) cm" : nil,
                 current: stats.averageStrideMeters, previous: previous?.averageStrideMeters, rule: .higherBetter),
            cell("总爬升", value: stats.elevationGainMeters > 0 ? "\(Int(stats.elevationGainMeters.rounded())) m" : nil,
                 current: stats.elevationGainMeters, previous: previous?.elevationGainMeters, rule: .higherBetter)
        ]
    }

    private static func mixedMetrics(
        current: [WorkoutRecord],
        baseline: [WorkoutRecord],
        hasBaseline: Bool
    ) -> [AnalysisMetricCell] {
        let stats = RecordStats.make(workouts: current, window: .all)
        let previous = hasBaseline ? RecordStats.make(workouts: baseline, window: .all) : nil
        let duration = current.reduce(0.0) { $0 + $1.trainingDuration }
        let previousDuration = hasBaseline ? baseline.reduce(0.0) { $0 + $1.trainingDuration } : nil
        let intensity = stats.trainingScore
        return [
            cell("训练时长", value: duration > 0 ? Format.clock(duration) : nil,
                 current: duration, previous: previousDuration, rule: .higherBetter),
            cell("平均心率", value: stats.averageHeartRate > 0 ? "\(Int(stats.averageHeartRate.rounded())) bpm" : nil,
                 current: stats.averageHeartRate, previous: previous?.averageHeartRate, rule: .neutral),
            cell("训练强度", value: intensity > 0 ? "\(Int(intensity.rounded()))" : nil,
                 current: intensity, previous: previous?.trainingScore, rule: .neutral),
            cell("卡路里", value: stats.totalEnergyKilocalories > 0 ? "\(Int(stats.totalEnergyKilocalories.rounded())) kcal" : nil,
                 current: stats.totalEnergyKilocalories, previous: previous?.totalEnergyKilocalories, rule: .higherBetter),
            cell("训练负荷", value: stats.totalSessionLoad > 0 ? "\(Int(stats.totalSessionLoad.rounded()))" : nil,
                 current: stats.totalSessionLoad, previous: previous?.totalSessionLoad, rule: .neutral)
        ]
    }

    private static func cell(
        _ title: String,
        value: String?,
        current: Double,
        previous: Double?,
        rule: AnalysisDeltaRule
    ) -> AnalysisMetricCell {
        AnalysisMetricCell(
            title: title,
            value: value ?? missing,
            delta: value == nil ? nil : delta(current, previous: previous, rule: rule)
        )
    }

    static func maxHeartRate(_ workout: WorkoutRecord) -> Double? {
        let series = workout.heartRate.map(\.value).filter { $0.isFinite && $0 > 0 }
        if let peak = series.max() { return peak }
        let average = workout.resolvedAverageHeartRate
        return average > 0 ? average : nil
    }

    static func zoneShares(_ workouts: [WorkoutRecord]) -> [ZoneShare] {
        let bands = HeartRateZoneMath.bands(HeartRateZoneStore.persisted())
        var seconds = Array(repeating: 0.0, count: bands.count)
        for workout in workouts {
            let shares = ZoneDwell.shares(points: workout.heartRate, bands: bands)
            if shares.contains(where: { $0.seconds > 0 }) {
                for (index, share) in shares.enumerated() where index < seconds.count {
                    seconds[index] += share.seconds
                }
            } else if workout.resolvedAverageHeartRate > 0, !bands.isEmpty {
                let bpm = workout.resolvedAverageHeartRate
                let index = bands.firstIndex(where: { $0.contains(bpm) })
                    ?? (bpm < (bands[0].upper) ? 0 : bands.count - 1)
                if seconds.indices.contains(index) {
                    seconds[index] += max(0, workout.trainingDuration)
                }
            }
        }
        let total = seconds.reduce(0, +)
        guard total > 0 else { return [] }
        return zip(bands, seconds).map { band, value in
            ZoneShare(name: band.name, range: band.range, seconds: value, fraction: value / total)
        }
    }

    // MARK: - Load

    /// Daily Edwards load, weekly sum, and acute / chronic EWMA using the same
    /// 7-day and 42-day constants as `AnalysisScore`.
    static func load(
        workouts: [WorkoutRecord],
        window: StatsWindow,
        anchor: Date,
        now: Date = Date(),
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> AnalysisLoadReport {
        let range = bounds(window: window, anchor: anchor, earliestWorkout: workouts.map(\.start).min(), now: now, calendar: calendar)
        let asOf = min(now, range.end.addingTimeInterval(-1))
        let history = workouts.filter { $0.start <= asOf }
        let daily = dailyLoads(history, from: range.start, through: asOf, calendar: calendar)
        let weekStart = AnalysisCalendarLayout.startOfWeek(containing: asOf, calendar: calendar)
        let weekly = history.filter { $0.start >= weekStart && $0.start <= asOf }.reduce(0) { $0 + $1.sessionLoad }
        let seriesStart = history.map(\.start).min().map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: asOf)
        let fullDaily = dailyLoads(history, from: seriesStart, through: asOf, calendar: calendar).map(\.value)
        let acute = ewma(fullDaily, timeConstant: AnalysisScore.acuteDays)
        let chronic = ewma(fullDaily, timeConstant: AnalysisScore.chronicDays)
        let hasLoad = history.contains { $0.sessionLoad > 0 }
        let loadScore: Int?
        let fatigue: String?
        let recovery: String?
        if hasLoad, chronic >= AnalysisScore.unprovenChronicLoad {
            let ratio = acute / chronic
            loadScore = Int(min(100, max(0, AnalysisScore.recovery(acuteToChronic: ratio))).rounded())
            if ratio >= 1.5 {
                fatigue = "负荷偏高"
                recovery = "恢复压力较大"
            } else if ratio >= 1.3 {
                fatigue = "负荷上升"
                recovery = "注意恢复"
            } else if ratio < 0.8 {
                fatigue = "负荷偏低"
                recovery = "恢复空间充足"
            } else {
                fatigue = "负荷平稳"
                recovery = "恢复状态良好"
            }
        } else if hasLoad {
            loadScore = nil
            fatigue = "训练基数尚未形成"
            recovery = missing
        } else {
            loadScore = nil
            fatigue = nil
            recovery = nil
        }
        return AnalysisLoadReport(
            daily: daily,
            weeklyLoad: Double(weekly),
            acute: hasLoad ? acute : nil,
            chronic: hasLoad ? chronic : nil,
            loadScore: loadScore,
            fatigue: fatigue,
            recovery: recovery
        )
    }

    private static func dailyLoads(
        _ workouts: [WorkoutRecord],
        from start: Date,
        through end: Date,
        calendar: Calendar
    ) -> [AnalysisTrendPoint] {
        var day = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        var points: [AnalysisTrendPoint] = []
        while day <= last {
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            let load = workouts.filter { $0.start >= day && $0.start < next }.reduce(0) { $0 + $1.sessionLoad }
            let month = calendar.component(.month, from: day)
            let dayNumber = calendar.component(.day, from: day)
            points.append(AnalysisTrendPoint(date: day, value: Double(load), label: "\(month)/\(dayNumber)"))
            if next <= day { break }
            day = next
        }
        return points
    }

    private static func ewma(_ loads: [Double], timeConstant: Double) -> Double {
        guard timeConstant > 0 else { return 0 }
        let alpha = 1 / timeConstant
        var value = 0.0
        for load in loads {
            value += (load - value) * alpha
        }
        return value
    }

    // MARK: - Records

    static func records(
        workouts: [WorkoutRecord],
        window: StatsWindow,
        anchor: Date,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> [AnalysisPersonalRecord] {
        let matched = RecordStats.matching(workouts, window: window, now: anchor)
        let longestDistance = matched.filter { $0.distanceMeters > 1 }.max { $0.distanceMeters < $1.distanceMeters }
        let fastestPace = matched.filter { $0.sport.isRunFamily && $0.averagePaceSecPerKm > 0 }
            .min { $0.averagePaceSecPerKm < $1.averagePaceSecPerKm }
        let maxClimb = matched.filter { $0.elevationGainMeters > 0 }.max { $0.elevationGainMeters < $1.elevationGainMeters }
        let longestTime = matched.max { $0.trainingDuration < $1.trainingDuration }
        let bestScore = matched
            .map { ($0, RecordStats.trainingScore(of: [$0])) }
            .filter { $0.1 > 0 }
            .max { $0.1 < $1.1 }
        let streak = longestStreak(matched, calendar: calendar)
        let bestSplit = matched.flatMap { workout in
            workout.splits.filter { !$0.partial && $0.paceSecPerKm > 0 }.map { (workout, $0) }
        }.min { $0.1.paceSecPerKm < $1.1.paceSecPerKm }

        return [
            AnalysisPersonalRecord(
                title: "最长距离",
                value: longestDistance.map { String(format: "%.2f km", $0.distanceMeters / 1000) } ?? missing,
                workoutID: longestDistance?.id
            ),
            AnalysisPersonalRecord(
                title: "最快配速",
                value: fastestPace.map { Format.pace($0.averagePaceSecPerKm) } ?? missing,
                workoutID: fastestPace?.id
            ),
            AnalysisPersonalRecord(
                title: "最大爬升",
                value: maxClimb.map { "\(Int($0.elevationGainMeters.rounded())) m" } ?? missing,
                workoutID: maxClimb?.id
            ),
            AnalysisPersonalRecord(
                title: "最长训练时间",
                value: longestTime.map { Format.clock($0.trainingDuration) } ?? missing,
                workoutID: longestTime?.id
            ),
            AnalysisPersonalRecord(
                title: "最佳训练评分",
                value: bestScore.map { "\(Int($0.1.rounded()))" } ?? missing,
                workoutID: bestScore?.0.id
            ),
            AnalysisPersonalRecord(
                title: "连续训练天数",
                value: streak > 0 ? "\(streak) 天" : missing,
                workoutID: nil
            ),
            AnalysisPersonalRecord(
                title: "个人最佳成绩",
                value: bestSplit.map { "1 km \(Format.pace($0.1.paceSecPerKm))" } ?? missing,
                workoutID: bestSplit?.0.id
            )
        ]
    }

    static func longestStreak(_ workouts: [WorkoutRecord], calendar: Calendar = AnalysisPeriodCalendar.shanghai) -> Int {
        let days = Set(workouts.map { calendar.startOfDay(for: $0.start) }).sorted()
        guard !days.isEmpty else { return 0 }
        var best = 1
        var current = 1
        for index in 1..<days.count {
            let gap = calendar.dateComponents([.day], from: days[index - 1], to: days[index]).day ?? 0
            if gap == 1 {
                current += 1
                best = max(best, current)
            } else if gap > 1 {
                current = 1
            }
        }
        return best
    }

    /// Mean asleep hours per night. Overlap is clipped to `[start, end)`.
    /// HealthKit stores one night as separate stage samples, so stages whose
    /// gap is at most three hours belong to the same night. Only asleep time
    /// is summed; awake gaps stay out. The night is counted on the wake day.
    static func averageSleepHours(
        samples: [(start: Date, end: Date)],
        start: Date,
        end: Date,
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> Double? {
        guard end > start else { return nil }
        var clipped: [(start: Date, end: Date)] = []
        for sample in samples {
            let overlapStart = max(sample.start, start)
            let overlapEnd = min(sample.end, end)
            guard overlapEnd > overlapStart else { continue }
            clipped.append((overlapStart, overlapEnd))
        }
        guard !clipped.isEmpty else { return nil }
        clipped.sort { $0.start < $1.start }
        let mergeGap: TimeInterval = 3 * 60 * 60
        var nights: [[(start: Date, end: Date)]] = []
        for sample in clipped {
            // Use the latest end already in the night. A nested stage can end
            // earlier than a longer sample that started before it.
            if let lastNight = nights.last, let nightEnd = lastNight.map(\.end).max(),
               sample.start.timeIntervalSince(nightEnd) <= mergeGap {
                nights[nights.count - 1].append(sample)
            } else {
                nights.append([sample])
            }
        }
        var byDay: [Date: TimeInterval] = [:]
        for night in nights {
            let seconds = asleepSeconds(night)
            guard seconds > 0, let wake = night.map(\.end).max() else { continue }
            let wakeDay = calendar.startOfDay(for: wake.addingTimeInterval(-1))
            byDay[wakeDay, default: 0] += seconds
        }
        guard !byDay.isEmpty else { return nil }
        let total = byDay.values.reduce(0, +)
        return (total / Double(byDay.count)) / 3600
    }

    /// Daily or bucketed HRV, resting heart rate, sleep, and VO2 max for the
    /// selected analysis period. A bucket with no sample stays on the axis and
    /// is marked missing, so later samples keep their place in the period.
    /// HRV and resting heart rate average the samples in the bucket. Sleep is
    /// the night that ends on that day, then the average night in a longer bucket.
    /// VO2 max keeps the latest sample in the bucket. Zero and non-finite values
    /// are ignored. Workout count is never used as a stand-in.
    static func recoverySeries(
        hrv: [(Date, Double)],
        restingHeartRate: [(Date, Double)],
        sleepSamples: [(start: Date, end: Date)],
        vo2Max: [(Date, Double)],
        window: StatsWindow,
        anchor: Date,
        earliestWorkout: Date?,
        now: Date = Date(),
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) -> AnalysisRecoverySeries {
        let range = bounds(
            window: window,
            anchor: anchor,
            earliestWorkout: earliestWorkout,
            now: now,
            calendar: calendar
        )
        let buckets = healthBuckets(
            window: window,
            anchor: anchor,
            earliestWorkout: earliestWorkout,
            now: now,
            calendar: calendar
        )
        let nights = nightlySleepHours(
            samples: sleepSamples,
            start: range.start,
            end: range.end,
            calendar: calendar
        )
        return AnalysisRecoverySeries(
            hrv: plottedOrEmpty(quantityPoints(hrv, buckets: buckets, calendar: calendar, combine: average)),
            restingHeartRate: plottedOrEmpty(quantityPoints(restingHeartRate, buckets: buckets, calendar: calendar, combine: average)),
            sleepHours: plottedOrEmpty(sleepPoints(nights, buckets: buckets, calendar: calendar)),
            vo2Max: plottedOrEmpty(quantityPoints(vo2Max, buckets: buckets, calendar: calendar, combine: latest))
        )
    }

    /// Average, high, low, and first-to-last trend of the plotted buckets.
    /// Missing buckets stay off the stats. One plotted bucket has no trend.
    static func healthPeriodStats(_ points: [AnalysisTrendPoint]) -> AnalysisHealthPeriodStats {
        let values = points.filter { !$0.missing && $0.value.isFinite }.map(\.value)
        guard let first = values.first, let last = values.last else {
            return AnalysisHealthPeriodStats(average: nil, maximum: nil, minimum: nil, trend: .unknown)
        }
        let trend: AnalysisHealthTrend
        if values.count < 2 {
            trend = .unknown
        } else if last > first {
            trend = .up
        } else if last < first {
            trend = .down
        } else {
            trend = .flat
        }
        return AnalysisHealthPeriodStats(
            average: values.reduce(0, +) / Double(values.count),
            maximum: values.max(),
            minimum: values.min(),
            trend: trend
        )
    }

    /// Union of asleep intervals. Overlapping stages are not counted twice.
    private static func asleepSeconds(_ samples: [(start: Date, end: Date)]) -> TimeInterval {
        let ordered = samples.sorted { $0.start < $1.start }
        var merged: [(start: Date, end: Date)] = []
        for sample in ordered {
            if let last = merged.last, sample.start <= last.end {
                merged[merged.count - 1].end = max(last.end, sample.end)
            } else {
                merged.append(sample)
            }
        }
        return merged.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
    }

    private static func healthBuckets(
        window: StatsWindow,
        anchor: Date,
        earliestWorkout: Date?,
        now: Date,
        calendar: Calendar
    ) -> [TrendBucket] {
        switch window {
        case .week, .month, .year:
            return trendBuckets(window: window, anchor: anchor, matched: [], calendar: calendar)
        case .all:
            let start = earliestWorkout ?? anchor
            let low = calendar.component(.year, from: start)
            let high = calendar.component(.year, from: now)
            if low == high {
                guard let yearStart = calendar.date(from: DateComponents(year: low, month: 1, day: 1)) else { return [] }
                return (0..<12).compactMap { offset in
                    guard let month = calendar.date(byAdding: .month, value: offset, to: yearStart),
                          let end = calendar.date(byAdding: .month, value: 1, to: month)
                    else { return nil }
                    return TrendBucket(
                        start: month,
                        end: end,
                        label: "\(calendar.component(.month, from: month))月"
                    )
                }
            }
            return (low...high).compactMap { year in
                guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
                      let end = calendar.date(byAdding: .year, value: 1, to: start)
                else { return nil }
                return TrendBucket(start: start, end: end, label: "\(year)")
            }
        }
    }

    private static func nightlySleepHours(
        samples: [(start: Date, end: Date)],
        start: Date,
        end: Date,
        calendar: Calendar
    ) -> [(day: Date, hours: Double)] {
        guard end > start else { return [] }
        var clipped: [(start: Date, end: Date)] = []
        for sample in samples {
            let overlapStart = max(sample.start, start)
            let overlapEnd = min(sample.end, end)
            guard overlapEnd > overlapStart else { continue }
            clipped.append((overlapStart, overlapEnd))
        }
        guard !clipped.isEmpty else { return [] }
        clipped.sort { $0.start < $1.start }
        let mergeGap: TimeInterval = 3 * 60 * 60
        var nights: [[(start: Date, end: Date)]] = []
        for sample in clipped {
            if let lastNight = nights.last, let nightEnd = lastNight.map(\.end).max(),
               sample.start.timeIntervalSince(nightEnd) <= mergeGap {
                nights[nights.count - 1].append(sample)
            } else {
                nights.append([sample])
            }
        }
        var byDay: [Date: TimeInterval] = [:]
        for night in nights {
            let seconds = asleepSeconds(night)
            guard seconds > 0, let wake = night.map(\.end).max() else { continue }
            let wakeDay = calendar.startOfDay(for: wake.addingTimeInterval(-1))
            byDay[wakeDay, default: 0] += seconds
        }
        return byDay.keys.sorted().map { day in
            (day, (byDay[day] ?? 0) / 3600)
        }
    }

    private static func quantityPoints(
        _ samples: [(Date, Double)],
        buckets: [TrendBucket],
        calendar: Calendar,
        combine: ([(Date, Double)]) -> Double?
    ) -> [AnalysisTrendPoint] {
        buckets.map { bucket in
            let matched = samples.filter { sample in
                sample.0 >= bucket.start && sample.0 < bucket.end && sample.1.isFinite && sample.1 > 0
            }
            if let value = combine(matched) {
                return AnalysisTrendPoint(date: bucket.start, value: value, label: bucket.label)
            }
            return AnalysisTrendPoint(date: bucket.start, value: 0, label: bucket.label, missing: true)
        }
    }

    private static func sleepPoints(
        _ nights: [(day: Date, hours: Double)],
        buckets: [TrendBucket],
        calendar: Calendar
    ) -> [AnalysisTrendPoint] {
        buckets.map { bucket in
            let matched = nights.filter { night in
                night.day >= bucket.start && night.day < bucket.end && night.hours > 0
            }
            guard !matched.isEmpty else {
                return AnalysisTrendPoint(date: bucket.start, value: 0, label: bucket.label, missing: true)
            }
            let value = matched.map(\.hours).reduce(0, +) / Double(matched.count)
            return AnalysisTrendPoint(date: bucket.start, value: value, label: bucket.label)
        }
    }

    private static func plottedOrEmpty(_ points: [AnalysisTrendPoint]) -> [AnalysisTrendPoint] {
        points.contains { !$0.missing } ? points : []
    }

    private static func average(_ samples: [(Date, Double)]) -> Double? {
        guard !samples.isEmpty else { return nil }
        return samples.map(\.1).reduce(0, +) / Double(samples.count)
    }

    private static func latest(_ samples: [(Date, Double)]) -> Double? {
        samples.max { $0.0 < $1.0 }?.1
    }
}

enum AnalysisTrendMetric: String, CaseIterable, Identifiable {
    case distance = "距离"
    case duration = "时长"
    case energy = "消耗"
    case count = "次数"
    case score = "评分"
    case load = "负荷"
    case climb = "爬升"
    case heartRate = "心率"
    case cadence = "步频"
    case stride = "步幅"
    case oscillation = "振幅"
    case groundContact = "触地"

    var id: String { rawValue }

    var unit: String {
        switch self {
        case .distance: return "km"
        case .duration: return "分钟"
        case .energy: return "kcal"
        case .count: return "次"
        case .score, .load: return ""
        case .climb: return "m"
        case .heartRate: return "次/分"
        case .cadence: return "步/分"
        case .stride: return "m"
        case .oscillation: return "cm"
        case .groundContact: return "ms"
        }
    }

    var usesIntegerAxis: Bool { self == .count }
}

enum AnalysisDeltaRule {
    case higherBetter
    case lowerBetter
    case neutral
}

enum AnalysisDeltaTone {
    case positive
    case negative
    case flat
    case neutral
}

struct AnalysisDelta: Equatable {
    var percent: Double
    var tone: AnalysisDeltaTone
}

struct AnalysisOverview: Equatable {
    var distanceMeters: Double
    var durationSeconds: TimeInterval
    var energyKilocalories: Double
    var trainingScore: Double
    var count: Int
    var elevationGainMeters: Double
    var totalLoad: Double
    var averageHeartRate: Double
    var averageCadence: Double
    var averageStrideMeters: Double
    var averageVerticalOscillationCm: Double
    var averageGroundContactMs: Double
    var distanceDelta: AnalysisDelta?
    var durationDelta: AnalysisDelta?
    var energyDelta: AnalysisDelta?
    var scoreDelta: AnalysisDelta?
}

struct AnalysisTrendPoint: Equatable, Identifiable {
    var date: Date
    var value: Double
    var label: String
    /// True when this bucket stays on the axis but has no sample to plot.
    var missing: Bool = false
    var id: TimeInterval { date.timeIntervalSince1970 }
}

struct AnalysisTrendSeries: Equatable {
    var metric: AnalysisTrendMetric
    var points: [AnalysisTrendPoint]
    var previousPoints: [AnalysisTrendPoint]
    var average: Double
    var peak: Double
}

struct AnalysisSportSlice: Equatable, Identifiable {
    var sport: SportKind
    var count: Int
    var durationSeconds: TimeInterval
    var energyKilocalories: Double
    var share: Double
    var id: SportKind { sport }
}

struct AnalysisAbilityAxis: Equatable, Identifiable {
    var dimension: AnalysisScoreDimension
    var score: Int?
    var previousScore: Int?
    var note: String
    var id: AnalysisScoreDimension { dimension }
}

struct AnalysisAbilityReport: Equatable {
    var composite: Int?
    var axes: [AnalysisAbilityAxis]
    var trends: [AnalysisScoreTrend]
}

enum AnalysisPerformanceFamily {
    case route
    case mixed
}

enum AnalysisCompareTarget: String, CaseIterable, Identifiable {
    case previous = "上期"
    case lastWeek = "上周"
    case lastMonth = "上月"
    var id: String { rawValue }
}

struct AnalysisMetricCell: Equatable, Identifiable {
    var title: String
    var value: String
    var delta: AnalysisDelta?
    var id: String { title }
}

struct AnalysisPerformanceReport: Equatable {
    var family: AnalysisPerformanceFamily
    var metrics: [AnalysisMetricCell]
    var zoneShares: [ZoneShare]
}

struct AnalysisLoadReport: Equatable {
    var daily: [AnalysisTrendPoint]
    var weeklyLoad: Double
    var acute: Double?
    var chronic: Double?
    var loadScore: Int?
    var fatigue: String?
    var recovery: String?
}

struct AnalysisPersonalRecord: Equatable, Identifiable {
    var title: String
    var value: String
    var workoutID: UUID?
    var id: String { title }
}

enum AnalysisHealthTrend: Equatable {
    case up
    case down
    case flat
    case unknown
}

/// Period stats for one health chart. Nil numbers mean the period has no sample.
struct AnalysisHealthPeriodStats: Equatable {
    var average: Double?
    var maximum: Double?
    var minimum: Double?
    var trend: AnalysisHealthTrend
}

/// Chart points for HRV, resting heart rate, sleep, and VO2 max.
/// Empty arrays mean HealthKit had no sample in that period.
struct AnalysisRecoverySeries: Equatable {
    var hrv: [AnalysisTrendPoint]
    var restingHeartRate: [AnalysisTrendPoint]
    var sleepHours: [AnalysisTrendPoint]
    var vo2Max: [AnalysisTrendPoint]

    static let empty = AnalysisRecoverySeries(hrv: [], restingHeartRate: [], sleepHours: [], vo2Max: [])
}

/// HealthKit recovery readings for the analysis period. Nil means HealthKit
/// had no sample. These fields are never filled from workout count or calories.
/// `sleepHours` is the average night, not the period sum.
struct AnalysisRecoveryHealth: Equatable {
    var hrvMilliseconds: Double?
    var restingHeartRate: Double?
    var sleepHours: Double?
    var series: AnalysisRecoverySeries = .empty

    static let empty = AnalysisRecoveryHealth(hrvMilliseconds: nil, restingHeartRate: nil, sleepHours: nil)

    var hasAnySample: Bool {
        hrvMilliseconds != nil || restingHeartRate != nil || sleepHours != nil
    }
}
