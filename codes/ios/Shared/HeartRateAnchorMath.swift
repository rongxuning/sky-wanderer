import Foundation

/// One running workout that contributed to the lactate-threshold median.
struct HeartRateLTHRCandidate: Codable, Equatable, Hashable {
    var id: UUID
    /// Beats per minute this workout fed into the median.
    var contribution: Double
}

/// Where an automatic anchor came from. Settings can show the counts, the peak
/// workout, and the runs that entered the lactate-threshold median.
struct HeartRateAnchorSources: Codable, Equatable {
    /// Valid daily resting samples, or night/sleep samples when those were the fallback.
    var restingSampleCount: Int
    var restingNote: String
    var maxPeakWorkoutID: UUID?
    var lthrCandidates: [HeartRateLTHRCandidate]
}

/// Resting, max, and lactate-threshold anchors from workouts and heart-rate samples.
///
/// Duration windows are mutually exclusive. A run of exactly 50 minutes is only
/// the half-marathon path (whole-session average × 0.95), never also the last-20 path.
///
/// Automatic LTHR prefers a user-marked threshold test. Unmarked candidates must
/// clear an intensity gate against max HR so easy aerobic runs do not pull the
/// median down; with no max HR and no mark, LTHR stays empty.
enum HeartRateAnchorMath {
    private static let day: TimeInterval = 24 * 60 * 60
    static let restingWindowDays = 14
    static let maxWindowDays = 365
    static let lthrWindowDays = 180
    /// Steady effort heart rate must reach this fraction of max HR to enter the unmarked pool.
    static let lthrIntensityFractionOfMax = 0.85

    static func computeResting(dailyResting: [Double]) -> (value: Double?, note: String) {
        let valid = legalRestingSamples(dailyResting)
        guard let value = median(valid) else {
            return (nil, "没有 35–100 bpm 的静息日样本")
        }
        return (value, "最近静息日样本中位数，有效 \(valid.count) 天")
    }

    /// 10th percentile of night or sleep heart-rate samples (Hyndman-Fan type 7).
    /// Used only when daily resting samples are missing. Result must sit in 35–100.
    static func computeRestingFromNight(_ samples: [Double]) -> (value: Double?, note: String) {
        let finite = samples.filter { $0.isFinite && $0 > 0 }
        guard let raw = percentile(finite, p: 0.10) else {
            return (nil, "没有夜间或睡眠心率样本")
        }
        guard raw >= 35, raw <= 100 else {
            return (nil, "夜间或睡眠心率第 10 百分位不在 35–100")
        }
        return (raw, "夜间或睡眠心率第 10 百分位，样本 \(finite.count) 个")
    }

    /// Daily resting median when valid; otherwise the night/sleep 10th percentile.
    static func resolveResting(
        dailyResting: [Double],
        nightHeartRates: [Double]
    ) -> (value: Double?, note: String) {
        let daily = computeResting(dailyResting: dailyResting)
        if daily.value != nil { return daily }
        return computeRestingFromNight(nightHeartRates)
    }

    /// Unions overlapping or touching date intervals so the same stretch of sleep
    /// is not scanned twice when Watch stages and another asleep source overlap.
    static func mergeTimeIntervals(
        _ intervals: [(start: Date, end: Date)]
    ) -> [(start: Date, end: Date)] {
        let sorted = intervals
            .filter { $0.end > $0.start }
            .sorted { lhs, rhs in
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                return lhs.end < rhs.end
            }
        guard var current = sorted.first else { return [] }
        var merged: [(start: Date, end: Date)] = []
        for next in sorted.dropFirst() {
            if next.start <= current.end {
                if next.end > current.end {
                    current.end = next.end
                }
            } else {
                merged.append(current)
                current = next
            }
        }
        merged.append(current)
        return merged
    }

    /// True when `instant` falls inside any merged interval (`start ≤ instant < end`).
    static func instant(
        _ instant: Date,
        isInside intervals: [(start: Date, end: Date)]
    ) -> Bool {
        intervals.contains { instant >= $0.start && instant < $0.end }
    }

    static func computeMax(
        workouts: [WorkoutRecord],
        now: Date
    ) -> (value: Double?, workoutID: UUID?, note: String) {
        let cutoff = now.addingTimeInterval(-Double(maxWindowDays) * day)
        var best: (peak: Double, id: UUID, start: Date)?
        for workout in workouts {
            guard workout.start >= cutoff, workout.start <= now else { continue }
            guard workout.trainingDuration >= 10 * 60 else { continue }
            guard let peak = peakHeartRate(workout.heartRate) else { continue }
            let average = workout.resolvedAverageHeartRate
            guard average.isFinite, peak >= average + 5 else { continue }
            guard peak >= 120, peak <= 220 else { continue }
            if let current = best {
                let higher = peak > current.peak
                let sameAndNewer = peak == current.peak && workout.start > current.start
                if higher || sameAndNewer {
                    best = (peak, workout.id, workout.start)
                }
            } else {
                best = (peak, workout.id, workout.start)
            }
        }
        guard let best else {
            return (nil, nil, "365 天内没有时长至少 10 分钟、且峰值高于平均 5 bpm 的心率序列")
        }
        return (best.peak, best.id, "365 天内合格峰值")
    }

    /// - Parameter maxHR: Peak max-HR anchor used to gate unmarked efforts. When nil,
    ///   only a marked threshold test can produce LTHR.
    static func computeLTHR(
        workouts: [WorkoutRecord],
        now: Date,
        maxHR: Double? = nil
    ) -> (value: Double?, candidates: [(id: UUID, contribution: Double)], note: String) {
        let cutoff = now.addingTimeInterval(-Double(lthrWindowDays) * day)
        let peak = legalScalar(maxHR, low: 120, high: 220)
        var markedBest: (id: UUID, contribution: Double, start: Date)?
        var found: [(id: UUID, contribution: Double, start: Date)] = []

        for workout in workouts {
            guard workout.sport.isRunFamily else { continue }
            guard workout.start >= cutoff, workout.start <= now else { continue }

            // Marked 25 to under 50 minute tests win outright. A mark outside that window
            // still uses the hard-effort pool, so a marked 50–150 min run stays
            // on the half-marathon path.
            if isMarkedThresholdTest(workout), let contribution = markedLTHRContribution(workout) {
                if let current = markedBest {
                    if workout.start > current.start {
                        markedBest = (workout.id, contribution, workout.start)
                    }
                } else {
                    markedBest = (workout.id, contribution, workout.start)
                }
                continue
            }

            guard let peak else { continue }
            guard let sample = lthrEffortSample(workout) else { continue }
            guard sample.effortHeartRate >= peak * lthrIntensityFractionOfMax else { continue }
            found.append((workout.id, sample.contribution, workout.start))
        }

        if let markedBest {
            return (
                markedBest.contribution,
                [(id: markedBest.id, contribution: markedBest.contribution)],
                "标记的 25–50 分钟阈测试心率（有序列取后 20 分钟，否则整次平均）"
            )
        }

        found.sort { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        let candidates = found.map { (id: $0.id, contribution: $0.contribution) }
        guard let value = median(candidates.map(\.contribution)) else {
            if peak == nil {
                return (nil, [], "需最大心率才能从训练自动估阈，或标记一次 25–50 分钟测 thr")
            }
            return (
                nil,
                [],
                "180 天内没有达标硬努力（稳态心率 ≥ \(Int((lthrIntensityFractionOfMax * 100).rounded()))% 最大心率），也没有标记的测 thr"
            )
        }
        let pct = Int((lthrIntensityFractionOfMax * 100).rounded())
        let note = "180 天内 \(candidates.count) 条硬努力候选的中位数（稳态 ≥ \(pct)% 最大心率；25–50 分钟不含 50 取后 20 分钟，50–150 分钟取整次平均 × 0.95）"
        return (value, candidates, note)
    }

    /// Drops anchors that break the spec once the others are known.
    /// Max must be 120–220 and, when resting exists, greater than resting + 20.
    /// LTHR must sit between resting + 30 and max − 5 when that anchor exists.
    static func constrain(
        resting: Double?,
        max: Double?,
        lthr: Double?
    ) -> (resting: Double?, max: Double?, lthr: Double?) {
        let rest = legalScalar(resting, low: 35, high: 100)
        var peak = legalScalar(max, low: 120, high: 220)
        if let rest, let peakValue = peak, peakValue <= rest + 20 {
            peak = nil
        }
        var threshold = lthr.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        if let thresholdValue = threshold {
            if let rest, thresholdValue < rest + 30 {
                threshold = nil
            } else if let peak, thresholdValue > peak - 5 {
                threshold = nil
            }
        }
        return (rest, peak, threshold)
    }

    static func sources(
        dailyResting: [Double],
        workouts: [WorkoutRecord],
        now: Date,
        nightHeartRates: [Double] = []
    ) -> HeartRateAnchorSources {
        let resting = resolveResting(dailyResting: dailyResting, nightHeartRates: nightHeartRates)
        let restingNote = resting.note
        let restingCount: Int
        if computeResting(dailyResting: dailyResting).value != nil {
            restingCount = legalRestingSamples(dailyResting).count
        } else if resting.value != nil {
            restingCount = nightHeartRates.filter { $0.isFinite && $0 > 0 }.count
        } else {
            restingCount = 0
        }
        let maxResult = computeMax(workouts: workouts, now: now)
        let lthr = computeLTHR(workouts: workouts, now: now, maxHR: maxResult.value)
        return HeartRateAnchorSources(
            restingSampleCount: restingCount,
            restingNote: restingNote,
            maxPeakWorkoutID: maxResult.workoutID,
            lthrCandidates: lthr.candidates.map {
                HeartRateLTHRCandidate(id: $0.id, contribution: $0.contribution)
            }
        )
    }

    /// Same mark as FTPa threshold-pace tests (`thresholdPaceMarked`).
    private static func isMarkedThresholdTest(_ workout: WorkoutRecord) -> Bool {
        workout.thresholdPaceMarked
    }

    /// Marked tests: 25…&lt;50 minutes, last-20 or whole-session average (no intensity gate).
    private static func markedLTHRContribution(_ workout: WorkoutRecord) -> Double? {
        let minutes = workout.trainingDuration / 60
        guard minutes >= 25, minutes < 50 else { return nil }
        return shortEffortHeartRate(workout)
    }

    /// Exactly one path. `50...150` is checked before `25..<50`, so 50 minutes
    /// cannot emit both a ×0.95 candidate and a last-20 candidate.
    /// - `effortHeartRate`: intensity used for the max-HR gate (pre-scale).
    /// - `contribution`: value fed into the LTHR median (half-marathon path is ×0.95).
    private static func lthrEffortSample(
        _ workout: WorkoutRecord
    ) -> (effortHeartRate: Double, contribution: Double)? {
        let minutes = workout.trainingDuration / 60
        let average = workout.resolvedAverageHeartRate
        guard average.isFinite, average > 0 else { return nil }
        if minutes >= 50, minutes <= 150 {
            return (average, average * 0.95)
        }
        if minutes >= 25, minutes < 50 {
            guard let effort = shortEffortHeartRate(workout) else { return nil }
            return (effort, effort)
        }
        return nil
    }

    private static func shortEffortHeartRate(_ workout: WorkoutRecord) -> Double? {
        let average = workout.resolvedAverageHeartRate
        guard average.isFinite, average > 0 else { return nil }
        if let trailing = trailingAverage(
            workout.heartRate,
            end: workout.elapsedDuration,
            window: 20 * 60
        ) {
            return trailing
        }
        return average
    }

    private static func peakHeartRate(_ points: [SeriesPoint]) -> Double? {
        points.map(\.value).filter { $0.isFinite && $0 > 0 }.max()
    }

    /// Time-weighted mean of samples that overlap the last `window` seconds.
    /// Series `second` is seconds after the workout start, so `end` is elapsed time.
    /// Gaps longer than `trailingGapLimit` are pauses and stay out of the mean,
    /// matching `TrainingSeriesMath.trainingAverage` and the zone-share widening
    /// for thinned HealthKit heart-rate series.
    private static func trailingAverage(
        _ points: [SeriesPoint],
        end: Double,
        window: Double
    ) -> Double? {
        guard end.isFinite, end > 0, window > 0 else { return nil }
        let samples = uniquePositive(points).filter { $0.second <= end + 0.001 }
        guard !samples.isEmpty else { return nil }
        let windowStart = max(0, end - window)
        if samples.count == 1 {
            guard samples[0].second >= windowStart - 0.001 else { return nil }
            return samples[0].value
        }
        let gapLimit = trailingGapLimit(samples)
        var area = 0.0
        var span = 0.0
        for index in 1..<samples.count {
            let left = samples[index - 1]
            let right = samples[index]
            let dt = right.second - left.second
            guard dt > 0, dt <= gapLimit else { continue }
            let segStart = max(left.second, windowStart)
            let segEnd = min(right.second, end)
            guard segEnd > segStart else { continue }
            let startValue = interpolate(left, right, at: segStart)
            let endValue = interpolate(left, right, at: segEnd)
            area += (startValue + endValue) / 2 * (segEnd - segStart)
            span += segEnd - segStart
        }
        guard span > 0 else { return nil }
        return area / span
    }

    /// Same widening as the heart-rate fallback in `ZoneDwell.shares`.
    private static func trailingGapLimit(_ samples: [SeriesPoint]) -> Double {
        guard samples.count >= 2 else { return TrainingSeriesMath.pauseGapSeconds }
        let gaps = (1..<samples.count).map { samples[$0].second - samples[$0 - 1].second }.filter { $0 > 0 }
        guard let typical = median(gaps) else { return TrainingSeriesMath.pauseGapSeconds }
        return max(TrainingSeriesMath.pauseGapSeconds, typical * 1.5)
    }

    private static func interpolate(_ left: SeriesPoint, _ right: SeriesPoint, at second: Double) -> Double {
        let span = right.second - left.second
        guard span > 0 else { return right.value }
        let t = (second - left.second) / span
        return left.value + (right.value - left.value) * t
    }

    private static func uniquePositive(_ points: [SeriesPoint]) -> [SeriesPoint] {
        var result: [SeriesPoint] = []
        for point in points.sorted(by: { $0.second < $1.second }) {
            guard point.second.isFinite, point.value.isFinite, point.value > 0 else { continue }
            if let previous = result.last, point.second == previous.second {
                result[result.count - 1] = point
                continue
            }
            result.append(point)
        }
        return result
    }

    private static func legalRestingSamples(_ samples: [Double]) -> [Double] {
        samples.filter { $0.isFinite && $0 >= 35 && $0 <= 100 }
    }

    private static func legalScalar(_ value: Double?, low: Double, high: Double) -> Double? {
        guard let value, value.isFinite, value >= low, value <= high else { return nil }
        return value
    }

    /// Even counts average the two central values.
    private static func median(_ values: [Double]) -> Double? {
        let sorted = values.filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return nil }
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }

    /// Hyndman-Fan type 7 (the Excel / R default). `p` is 0...1.
    private static func percentile(_ values: [Double], p: Double) -> Double? {
        let sorted = values.filter(\.isFinite).sorted()
        guard let first = sorted.first else { return nil }
        guard sorted.count > 1 else { return first }
        let rank = 1 + Double(sorted.count - 1) * p
        let lower = Int(floor(rank))
        let upper = min(Int(ceil(rank)), sorted.count)
        let weight = rank - Double(lower)
        let low = sorted[lower - 1]
        let high = sorted[upper - 1]
        return low * (1 - weight) + high * weight
    }
}
