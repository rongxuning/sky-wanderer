import Foundation

/// Eight-axis training score for the analysis radar, and the same axes for one workout.
///
/// The axes stay the ones the score card already draws. This file turns recorded
/// workouts into those numbers. It is not a medical assessment and it does not
/// predict injury. Published models supply the shape; the 0…100 anchors are Sky's,
/// chosen so a recreational outdoor week lands in the middle of the scale rather
/// than at the ceiling.
///
/// `session` scores one workout alone. It keeps the axes, the weights, and the
/// saturate curve, with scales chosen for a single outing. It does not read
/// other days, and it is not stored on the record.
///
/// Load is Edwards TRIMP on the same zones as `TrainingEstimate.sessionLoad`
/// (reference max heart rate 190). Z1–Z3 minutes are aerobic load. Z4–Z5 minutes
/// are anaerobic load. A workout with an average heart rate but no usable series
/// puts all of its training minutes in that average's zone. No heart rate means
/// no TRIMP, matching session load.
///
/// Chronic and acute load follow the TrainingPeaks / Coggan performance manager:
/// an exponentially weighted moving average of daily TRIMP, time constants 42
/// and 7 days, starting from zero on the first recorded day.
///
///   today = yesterday + (loadToday − yesterday) / timeConstant
///
/// Recovery reads the acute:chronic ratio. Gabbett's team-sport guide, cited by
/// the 2016 IOC load consensus, treats about 0.8–1.3 as the low-risk band and
/// ratios at or above 1.5 as a spike. That guide was not validated on recreational
/// endurance training; Sky uses it only as the shape of the recovery curve.
///
/// Each 0…100 map is `100 × (1 − e^(−x / k))` unless a dimension says otherwise.
/// The composite is a weighted sum of the eight displayed integers, not their
/// mean. Recovery weighs more than variety because freshness decides whether the
/// other work can be used, which is the performance-manager split between
/// fitness and form.

/// One axis of a single workout. `note` says what in this outing produced `score`.
struct SessionScoreAxis: Equatable, Identifiable {
    var dimension: AnalysisScoreDimension
    var score: Int
    var note: String

    var id: AnalysisScoreDimension { dimension }
}

/// Eight axes for one workout, in radar order, plus their weighted composite.
struct SessionScoreReport: Equatable {
    var composite: Int
    var axes: [SessionScoreAxis]

    /// Clockwise from the top, matching `AnalysisScoreDimension.allCases`.
    var orderedScores: [Int] { axes.map(\.score) }

    func axis(_ dimension: AnalysisScoreDimension) -> SessionScoreAxis? {
        axes.first { $0.dimension == dimension }
    }
}

enum AnalysisScore {
    static let trendSampleCount = 13
    /// Edwards TRIMP per day. About three hours of Z2 a week (192 min × weight 2).
    static let staminaScale = 55.0
    /// Strength-sport minutes across 28 days. About 20 minutes a week.
    static let strengthMinutesScale = 90.0
    /// Elevation gain across 28 days, in meters.
    static let climbScale = 1_800.0
    /// Z4–Z5 Edwards TRIMP across 28 days. One 20-minute Z4 session a week is 320.
    static let anaerobicScale = 240.0
    /// HIIT sessions across 28 days.
    static let hiitScale = 6.0
    /// Distinct sports in 28 days.
    static let sportScale = 2.0
    /// Recorded sessions before experience flattens. About nine months at one a week.
    static let experienceScale = 36.0
    /// Experience keeps this fraction of itself after a layoff. 180 days → about 37%.
    static let experienceHalfLifeDays = 180.0
    static let chronicDays = 42.0
    static let acuteDays = 7.0
    /// Chronic TRIMP below this is still the ramp from zero, not a base the
    /// acute:chronic ratio can be divided by. Both averages start at zero, so
    /// one ordinary week reads as a spike of about 6. A 45-minute Z2 run every
    /// third day takes about six weeks to clear this line. Below it — a new
    /// history, or a comeback after the base has decayed — recovery stays neutral.
    static let unprovenChronicLoad = 18.0
    static let longSessionMinutes = 75.0
    /// About five minutes in Z4, or four minutes in Z5.
    static let hardAnaerobicTrimp = 20.0
    static let recentDays = 28
    static let willDays = 84
    static let willWeeks = 12.0
    /// Monotony is ignored until a few sessions exist, so one outing plus rest
    /// days is not treated as a varied week.
    static let monotonySessionFloor = 4.0

    /// Aerobic Edwards points in one outing. 45 minutes of Z2.
    static let sessionStaminaScale = 90.0
    /// Strength-sport minutes in one outing.
    static let sessionStrengthMinutesScale = 45.0
    /// Climb in one outing, meters. Gains under `sessionClimbFloor` stay off 力量.
    static let sessionClimbScale = 450.0
    static let sessionClimbFloor = 30.0
    /// Z4–Z5 Edwards points in one outing. 20 minutes of Z4.
    static let sessionAnaerobicScale = 80.0
    /// 综合训练 with no heart-rate zones, already on the 0…100 power axis.
    static let sessionHiitPower = 57.0
    /// Distinct stimuli in one outing. Two is the middle of 多样.
    static let sessionVarietyScale = 2.0
    /// Minutes that count as a finished practice.
    static let sessionExperienceScale = 45.0
    static let sessionWillLongWeight = 0.55
    static let sessionWillHardWeight = 0.45
    /// Minutes on the long half of 意志.
    static let sessionWillMinutesScale = 75.0
    /// Anaerobic points on the hard half of 意志. About 10 minutes of Z4.
    static let sessionWillHardScale = 40.0
    /// 综合训练 with no zones, on the 0…100 hard axis of 意志.
    static let sessionHiitWill = 70.0
    /// Easy outing that has a heart rate. Below 100 so one ordinary session is not a finished recovery.
    static let sessionRecoveryEasy = 92.0
    /// No heart rate, but the outing is real. Same neutral as an unproven chronic base.
    static let sessionRecoveryNeutral = 70.0
    /// How far a full hardness mark pulls recovery down from `sessionRecoveryEasy`.
    static let sessionRecoveryHardWeight = 0.72
    /// Z4–Z5 points that press 恢复. 20 minutes of Z4.
    static let sessionRecoveryHardScale = 80.0
    /// 综合训练 with no zones, on the 0…100 hardness axis.
    static let sessionHiitRecoveryHardness = 60.0
    /// Share of 恢复 taken from a stored one-minute heart-rate drop. The rest stays the hardness curve.
    static let sessionRecoveryDropWeight = 0.25

    static let weights: [AnalysisScoreDimension: Double] = [
        .stamina: 0.20,
        .strength: 0.10,
        .power: 0.12,
        .variety: 0.08,
        .technique: 0.10,
        .experience: 0.12,
        .will: 0.10,
        .recovery: 0.18
    ]

    static func card(
        workouts: [WorkoutRecord],
        now: Date = Date(),
        calendar: Calendar = AnalysisScoreCalendar.shanghai
    ) -> AnalysisScoreCardModel {
        let window = AnalysisScoreWindow.lastThreeMonths(ending: now, calendar: calendar)
        let dates = AnalysisScorePlaceholder.sampleDates(in: window)
        let facts = workouts.map { Fact($0) }
        let samples = dates.map { scores(facts: facts, asOf: $0, calendar: calendar) }
        let current = samples.last ?? zeros
        let trends = AnalysisScoreDimension.allCases.map { dimension in
            AnalysisScoreTrend(
                dimension: dimension,
                samples: zip(dates, samples).map { date, score in
                    AnalysisScoreSample(date: date, score: score[dimension] ?? 0)
                }
            )
        }
        return AnalysisScoreCardModel(
            isFrameworkPlaceholder: false,
            composite: composite(current),
            current: current,
            trends: trends,
            window: window,
            chartSamples: []
        )
    }

    static func orderedScores(_ current: [AnalysisScoreDimension: Int]) -> [Int] {
        AnalysisScoreDimension.allCases.map { current[$0] ?? 0 }
    }

    /// `100 × (1 − e^(−value / scale))`, clamped to 0…100. Zero and negative
    /// inputs are zero. This is the shared curve; each caller documents its scale.
    static func saturate(_ value: Double, scale: Double) -> Double {
        guard value > 0, scale > 0 else { return 0 }
        return min(100, 100 * (1 - exp(-value / scale)))
    }

    /// Either signal can fill the dimension. Two partial signals add without
    /// exceeding 100: `100 × (1 − (1 − a)(1 − b))` with a and b in 0…1.
    static func either(_ lhs: Double, _ rhs: Double) -> Double {
        let a = min(1, max(0, lhs / 100))
        let b = min(1, max(0, rhs / 100))
        return 100 * (1 - (1 - a) * (1 - b))
    }

    /// Acute ÷ chronic, after a real training base exists.
    /// 0.8…1.3 stays at 100. Under 0.5, prolonged rest, is 85 rather than 100.
    /// 1.5 is 60. 2.0 is 25. 3.0 and above is 0.
    static func recovery(acuteToChronic ratio: Double) -> Double {
        let r = max(0, ratio)
        let raw: Double
        if r < 0.5 {
            raw = 85
        } else if r < 0.8 {
            raw = 85 + (r - 0.5) / 0.3 * 15
        } else if r <= 1.3 {
            raw = 100
        } else if r < 1.5 {
            raw = 100 - (r - 1.3) / 0.2 * 40
        } else if r < 2.0 {
            raw = 60 - (r - 1.5) / 0.5 * 35
        } else if r < 3.0 {
            raw = 25 - (r - 2) * 25
        } else {
            raw = 0
        }
        return min(100, max(0, raw))
    }

    static func composite(_ scores: [AnalysisScoreDimension: Int]) -> Int {
        let raw = AnalysisScoreDimension.allCases.reduce(0.0) { partial, dimension in
            partial + (weights[dimension] ?? 0) * Double(scores[dimension] ?? 0)
        }
        return clamp(raw)
    }

    /// Aerobic and anaerobic Edwards points before integer rounding.
    /// Their sum rounds to `WorkoutRecord.sessionLoad`.
    static func impulse(of workout: WorkoutRecord) -> (aerobic: Double, anaerobic: Double) {
        let shares = ZoneDwell.shares(
            points: ZoneDwell.positiveSamples(workout.heartRate),
            bands: ZoneDwell.heartBands
        )
        if shares.reduce(0, { $0 + $1.seconds }) > 0 {
            let aerobic = (0..<3).reduce(0.0) { partial, index in
                partial + shares[index].seconds / 60 * Double(index + 1)
            }
            let anaerobic = (3..<5).reduce(0.0) { partial, index in
                partial + shares[index].seconds / 60 * Double(index + 1)
            }
            return (aerobic, anaerobic)
        }
        let minutes = max(0, workout.trainingDuration / 60)
        guard minutes > 0, workout.resolvedAverageHeartRate > 0 else { return (0, 0) }
        let zone = ZoneDwell.heartZone(workout.resolvedAverageHeartRate)
        let points = minutes * Double(zone)
        if zone <= 3 { return (points, 0) }
        return (0, points)
    }

    // MARK: - Scoring

    private static var zeros: [AnalysisScoreDimension: Int] {
        Dictionary(uniqueKeysWithValues: AnalysisScoreDimension.allCases.map { ($0, 0) })
    }

    private static func scores(
        facts: [Fact],
        asOf: Date,
        calendar: Calendar
    ) -> [AnalysisScoreDimension: Int] {
        let seen = facts.filter { $0.start <= asOf }
        guard !seen.isEmpty else { return zeros }
        let recentStart = calendar.date(byAdding: .day, value: -(recentDays - 1), to: calendar.startOfDay(for: asOf))
            ?? asOf
        let willStart = calendar.date(byAdding: .day, value: -(willDays - 1), to: calendar.startOfDay(for: asOf))
            ?? asOf
        let recent = seen.filter { $0.start >= recentStart }
        let willing = seen.filter { $0.start >= willStart }
        let loads = dailyTotals(seen, asOf: asOf, calendar: calendar)
        let chronic = ewma(loads.total, timeConstant: chronicDays)
        let acute = ewma(loads.total, timeConstant: acuteDays)
        let recentLoads = dailyTotals(recent, asOf: asOf, calendar: calendar, forcedDays: recentDays)

        var score: [AnalysisScoreDimension: Int] = [:]
        score[.stamina] = clamp(saturate(ewma(loads.aerobic, timeConstant: chronicDays), scale: staminaScale))
        score[.strength] = clamp(strength(recent))
        score[.power] = clamp(power(recent))
        score[.variety] = clamp(variety(recent, dailyLoads: recentLoads.total))
        score[.technique] = clamp(technique(recent))
        score[.experience] = clamp(experience(seen, asOf: asOf))
        score[.will] = clamp(will(willing, calendar: calendar))
        score[.recovery] = clamp(recovery(acute: acute, chronic: chronic, recent: recent))
        return score
    }

    /// Strength sport minutes or climbing can each fill the axis. Running power
    /// stays out: it is an intensity signal and would copy 爆发.
    private static func strength(_ recent: [Fact]) -> Double {
        let minutes = recent.filter { $0.sport == .functionalStrength }.reduce(0) { $0 + $1.minutes }
        let climb = recent.reduce(0) { $0 + max(0, $1.climb) }
        return either(
            saturate(minutes, scale: strengthMinutesScale),
            saturate(climb, scale: climbScale)
        )
    }

    /// High-intensity minutes, or a HIIT tag when the strap was missing.
    /// Seiler's descriptive finding is that about two hard sessions a week are
    /// enough; the scale is one 20-minute Z4 session a week near the middle.
    private static func power(_ recent: [Fact]) -> Double {
        let anaerobic = recent.reduce(0) { $0 + $1.anaerobic }
        let hiit = recent.filter { $0.sport == .hiit }.count
        return either(
            saturate(anaerobic, scale: anaerobicScale),
            saturate(Double(hiit), scale: hiitScale)
        )
    }

    /// Half sport mix, half day-to-day load variation.
    /// Foster's monotony is mean daily load ÷ its standard deviation, rest days
    /// included. A lower monotony scores higher. One lonely session does not.
    private static func variety(_ recent: [Fact], dailyLoads: [Double]) -> Double {
        let sports = Set(recent.map(\.sport)).count
        let sportScore = saturate(Double(sports), scale: sportScale)
        return 0.5 * sportScore + 0.5 * monotonyScore(dailyLoads)
    }

    static func monotonyScore(_ loads: [Double]) -> Double {
        guard !loads.isEmpty else { return 0 }
        let mean = loads.reduce(0, +) / Double(loads.count)
        guard mean > 0 else { return 0 }
        let variance = loads.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(loads.count)
        let sd = sqrt(variance)
        let shape: Double
        if sd < 0.5 {
            shape = 15
        } else {
            let monotony = mean / sd
            shape = min(100, max(0, (2.2 - monotony) / 1.2 * 100))
        }
        let coverage = min(1, Double(loads.filter { $0 > 0 }.count) / monotonySessionFloor)
        return shape * coverage
    }

    /// Run-family execution over 28 days, weighted by training minutes.
    /// Cadence centers on the outdoor optimum near 170–174 spm and on Sky's
    /// own chart band 165–184. Ground contact and vertical oscillation use the
    /// chart's "shorter / smaller is higher" direction. Pace steadiness is the
    /// coefficient of variation of the pace series. A missing signal is left
    /// out of that session, not scored as zero. No measurable run is zero.
    private static func technique(_ recent: [Fact]) -> Double {
        let runs = recent.filter { $0.run && $0.technique != nil && $0.minutes > 0 }
        let weight = runs.reduce(0) { $0 + $1.minutes }
        guard weight > 0 else { return 0 }
        let total = runs.reduce(0.0) { $0 + ($1.technique ?? 0) * $1.minutes }
        return total / weight
    }

    private static func experience(_ seen: [Fact], asOf: Date) -> Double {
        guard let last = seen.map(\.start).max() else { return 0 }
        let days = max(0, asOf.timeIntervalSince(last) / 86_400)
        let retention = exp(-days / experienceHalfLifeDays)
        return saturate(Double(seen.count), scale: experienceScale) * retention
    }

    /// Showing up for 12 weeks, plus long sessions and hard sessions.
    /// Hard work raises this axis a little and lowers 恢复 when it spikes.
    private static func will(_ willing: [Fact], calendar: Calendar) -> Double {
        var weeks = Set<String>()
        var weekCalendar = calendar
        weekCalendar.firstWeekday = 2
        for fact in willing {
            let parts = weekCalendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: fact.start)
            if let year = parts.yearForWeekOfYear, let week = parts.weekOfYear {
                weeks.insert("\(year)-\(week)")
            }
        }
        let attendance = min(100, Double(weeks.count) / willWeeks * 100)
        let longCount = willing.filter { $0.minutes >= longSessionMinutes }.count
        let hardCount = willing.filter(\.hard).count
        return 0.5 * attendance
            + 0.3 * saturate(Double(longCount), scale: 8)
            + 0.2 * saturate(Double(hardCount), scale: 8)
    }

    private static func recovery(acute: Double, chronic: Double, recent: [Fact]) -> Double {
        let ratioScore: Double
        if chronic < unprovenChronicLoad {
            ratioScore = 70
        } else {
            ratioScore = recovery(acuteToChronic: acute / chronic)
        }
        let drop = recent
            .filter { $0.recoveryDrop != nil }
            .max { $0.start < $1.start }?
            .recoveryDrop
        guard let drop, drop > 0 else { return ratioScore }
        return 0.8 * ratioScore + 0.2 * heartRateRecovery(drop)
    }

    /// One-minute heart-rate drop. Cole's clinical cutoff of 12 bpm or less is
    /// the floor. 30 bpm and above fills the mark. Most workouts do not store
    /// this sample; the ratio stands alone when it is missing.
    static func heartRateRecovery(_ drop: Double) -> Double {
        if drop <= 12 { return 20 }
        if drop >= 30 { return 100 }
        return 20 + (drop - 12) / 18 * 80
    }

    private static func dailyTotals(
        _ facts: [Fact],
        asOf: Date,
        calendar: Calendar,
        forcedDays: Int? = nil
    ) -> (aerobic: [Double], total: [Double]) {
        let end = calendar.startOfDay(for: asOf)
        let start: Date
        if let forcedDays {
            start = calendar.date(byAdding: .day, value: -(forcedDays - 1), to: end) ?? end
        } else if let first = facts.map(\.start).min() {
            start = calendar.startOfDay(for: first)
        } else {
            return ([], [])
        }
        let days = days(from: start, through: end, calendar: calendar)
        guard !days.isEmpty else { return ([], []) }
        var aerobic = Array(repeating: 0.0, count: days.count)
        var total = Array(repeating: 0.0, count: days.count)
        let indexByDay = Dictionary(uniqueKeysWithValues: days.enumerated().map { ($1, $0) })
        for fact in facts where fact.start <= asOf {
            let day = calendar.startOfDay(for: fact.start)
            guard let index = indexByDay[day] else { continue }
            aerobic[index] += fact.aerobic
            total[index] += fact.aerobic + fact.anaerobic
        }
        return (aerobic, total)
    }

    private static func days(from start: Date, through end: Date, calendar: Calendar) -> [Date] {
        var day = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        var result: [Date] = []
        while day <= last {
            result.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            if next <= day { break }
            day = next
        }
        return result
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

    private static func clamp(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(min(100, max(0, value)).rounded())
    }

    // MARK: - This workout

    /// Eight axes for `workout` alone. A blank record — no minute of training,
    /// no heart rate, no real climb, no run form — is composite 0.
    static func session(_ workout: WorkoutRecord) -> SessionScoreReport {
        let fact = Fact(workout)
        guard sessionExists(fact) else {
            let axes = AnalysisScoreDimension.allCases.map { dimension in
                SessionScoreAxis(dimension: dimension, score: 0, note: sessionEmptyNote(dimension))
            }
            return SessionScoreReport(composite: 0, axes: axes)
        }

        let climb = fact.climb >= sessionClimbFloor ? fact.climb : 0
        let strengthMinutes = fact.sport == .functionalStrength ? fact.minutes : 0
        let stimuli = sessionStimuli(fact, climb: climb)
        let hardFill = sessionHardFill(fact)
        var raw: [AnalysisScoreDimension: Double] = [:]
        raw[.stamina] = saturate(fact.aerobic, scale: sessionStaminaScale)
        raw[.strength] = either(
            saturate(strengthMinutes, scale: sessionStrengthMinutesScale),
            saturate(climb, scale: sessionClimbScale)
        )
        let zonePower = saturate(fact.anaerobic, scale: sessionAnaerobicScale)
        raw[.power] = fact.sport == .hiit ? either(zonePower, sessionHiitPower) : zonePower
        raw[.variety] = saturate(Double(stimuli.count), scale: sessionVarietyScale)
        raw[.technique] = fact.technique ?? 0
        raw[.experience] = saturate(fact.minutes, scale: sessionExperienceScale)
        raw[.will] = sessionWillLongWeight * saturate(fact.minutes, scale: sessionWillMinutesScale)
            + sessionWillHardWeight * hardFill
        raw[.recovery] = sessionRecovery(fact)

        let scores = Dictionary(uniqueKeysWithValues: AnalysisScoreDimension.allCases.map { dimension in
            (dimension, clamp(raw[dimension] ?? 0))
        })
        let axes = AnalysisScoreDimension.allCases.map { dimension in
            SessionScoreAxis(
                dimension: dimension,
                score: scores[dimension] ?? 0,
                note: sessionNote(
                    dimension,
                    fact: fact,
                    climb: climb,
                    strengthMinutes: strengthMinutes,
                    stimuli: stimuli
                )
            )
        }
        return SessionScoreReport(composite: composite(scores), axes: axes)
    }

    private static func sessionExists(_ fact: Fact) -> Bool {
        if fact.minutes >= 1 { return true }
        if fact.aerobic > 0 || fact.anaerobic > 0 { return true }
        if fact.climb >= sessionClimbFloor { return true }
        if fact.technique != nil { return true }
        return false
    }

    /// 有氧, 力量, 高强度, 跑姿 — only the ones this outing actually contained.
    private static func sessionStimuli(_ fact: Fact, climb: Double) -> [String] {
        var names: [String] = []
        if fact.aerobic > 0 { names.append("有氧") }
        if fact.sport == .functionalStrength || climb > 0 { names.append("力量") }
        if fact.anaerobic > 0 || fact.sport == .hiit { names.append("高强度") }
        if fact.technique != nil { names.append("跑姿") }
        return names
    }

    /// Continuous hardness for 意志. A 综合训练 tag fills part of the axis, including when zones are missing.
    private static func sessionHardFill(_ fact: Fact) -> Double {
        let fromZones = saturate(fact.anaerobic, scale: sessionWillHardScale)
        guard fact.sport == .hiit else { return fromZones }
        return either(fromZones, sessionHiitWill)
    }

    /// Easy heart-rate work stays near `sessionRecoveryEasy`. Hard zones and a
    /// 综合训练 tag pull it down. A stored one-minute drop then takes a quarter.
    private static func sessionRecovery(_ fact: Fact) -> Double {
        let unknown = fact.aerobic <= 0 && fact.anaerobic <= 0 && fact.sport != .hiit
        if unknown { return sessionRecoveryNeutral }
        let fromZones = saturate(fact.anaerobic, scale: sessionRecoveryHardScale)
        let hardness = fact.sport == .hiit
            ? either(fromZones, sessionHiitRecoveryHardness)
            : fromZones
        let base = sessionRecoveryEasy - hardness * sessionRecoveryHardWeight
        guard let drop = fact.recoveryDrop, drop > 0 else { return base }
        let dropScore = heartRateRecovery(drop)
        return (1 - sessionRecoveryDropWeight) * base + sessionRecoveryDropWeight * dropScore
    }

    private static func sessionEmptyNote(_ dimension: AnalysisScoreDimension) -> String {
        switch dimension {
        case .stamina:
            return "这次没有可用心率，体力不计。"
        case .strength:
            return "这次不是力量训练，爬升也不足 30 米。"
        case .power:
            return "这次没有 Z4–Z5，也不是综合训练。"
        case .variety:
            return "这次没有可分开计数的刺激。"
        case .technique:
            return "这次没有步频、触地、垂直振幅或配速平稳度。"
        case .experience:
            return "这次没有训练时间。"
        case .will:
            return "这次没有足够的时长或强度。"
        case .recovery:
            return "这次没有可评分的训练数据。"
        }
    }

    private static func sessionNote(
        _ dimension: AnalysisScoreDimension,
        fact: Fact,
        climb: Double,
        strengthMinutes: Double,
        stimuli: [String]
    ) -> String {
        switch dimension {
        case .stamina:
            if fact.aerobic > 0 {
                return "有氧负荷 \(whole(fact.aerobic)) 点，来自 Z1–Z3。90 点大约到中段。"
            }
            if fact.anaerobic > 0 {
                return "心率都在 Z4–Z5，没有计入体力。"
            }
            return "这次没有可用心率，体力不计。"
        case .strength:
            let lifted = strengthMinutes > 0
            let climbed = climb > 0
            if lifted && climbed {
                return "力量训练 \(whole(strengthMinutes)) 分钟，爬升 \(whole(climb)) 米。两项都能填这一维。"
            }
            if lifted {
                return "力量训练 \(whole(strengthMinutes)) 分钟。45 分钟大约到中段。"
            }
            if climbed {
                return "爬升 \(whole(climb)) 米。450 米大约到中段。"
            }
            return "这次不是力量训练，爬升也不足 30 米。"
        case .power:
            let zones = fact.anaerobic > 0
            let hiit = fact.sport == .hiit
            if zones && hiit {
                return "高强度负荷 \(whole(fact.anaerobic)) 点（Z4–Z5），并且是综合训练。"
            }
            if zones {
                return "高强度负荷 \(whole(fact.anaerobic)) 点，来自 Z4–Z5。80 点大约到中段。"
            }
            if hiit {
                if fact.aerobic > 0 {
                    return "这次是综合训练。心率在 Z1–Z3，仍按一次高强度记。"
                }
                return "这次是综合训练。没有心率区间时，仍按一次高强度记。"
            }
            return "这次没有 Z4–Z5，也不是综合训练。"
        case .variety:
            guard !stimuli.isEmpty else { return "这次没有可分开计数的刺激。" }
            return "这次有\(stimuli.joined(separator: "、"))。两种刺激大约到中段。"
        case .technique:
            guard fact.run else { return "这次不是跑步，技术不计。" }
            guard fact.technique != nil else { return "这次没有步频、触地、垂直振幅或配速平稳度。" }
            return "按这次记到的跑姿信号计。没有记到的不记成 0。"
        case .experience:
            guard fact.minutes > 0 else { return "这次没有训练时间。" }
            return "\(trained(fact.minutes))。45 分钟大约到中段。只看这一次是否练完。"
        case .will:
            return willNote(fact)
        case .recovery:
            return recoveryNote(fact)
        }
    }

    private static func willNote(_ fact: Fact) -> String {
        let time = trained(fact.minutes)
        if fact.minutes >= longSessionMinutes && fact.hard {
            return "\(time)，并且强度高。"
        }
        if fact.minutes >= longSessionMinutes {
            return "\(time)，强度不高。"
        }
        if fact.hard {
            return "\(time)，时间不长，但强度高。"
        }
        if fact.minutes <= 0 {
            return "这次没有足够的时长或强度。"
        }
        return "\(time)，不到 75 分钟，也没有明显的高强度。"
    }

    private static func recoveryNote(_ fact: Fact) -> String {
        let unknown = fact.aerobic <= 0 && fact.anaerobic <= 0 && fact.sport != .hiit
        if unknown { return "没有心率，恢复记在中性，不记成 0。" }
        if fact.sport == .hiit && fact.anaerobic <= 0 {
            if fact.aerobic > 0 {
                if let drop = fact.recoveryDrop, drop > 0 {
                    return "综合训练，心率在 Z1–Z3。结束一分钟心率下降 \(whole(drop)) 次。"
                }
                return "综合训练，心率在 Z1–Z3。恢复按一次高强度下调。"
            }
            if let drop = fact.recoveryDrop, drop > 0 {
                return "综合训练，没有心率区间。结束一分钟心率下降 \(whole(drop)) 次。"
            }
            return "综合训练，没有心率区间。恢复按一次高强度下调。"
        }
        if fact.anaerobic > 0 {
            if let drop = fact.recoveryDrop, drop > 0 {
                return "高强度负荷 \(whole(fact.anaerobic)) 点，结束一分钟心率下降 \(whole(drop)) 次。"
            }
            return "高强度负荷 \(whole(fact.anaerobic)) 点，恢复随之下降。没有结束后的心率样本。"
        }
        if let drop = fact.recoveryDrop, drop > 0 {
            return "以有氧为主。结束一分钟心率下降 \(whole(drop)) 次。"
        }
        return "以有氧为主，恢复留在高位。"
    }

    /// Shown minutes. A positive fraction under 30 seconds still reads as under a minute.
    private static func trained(_ minutes: Double) -> String {
        let rounded = Int(minutes.rounded())
        if minutes > 0 && rounded == 0 { return "练了不到 1 分钟" }
        if rounded <= 0 { return "没有训练时间" }
        return "练了 \(rounded) 分钟"
    }

    /// Positive amounts round to at least 1 so a note does not say 0 beside a non-zero score.
    private static func whole(_ value: Double) -> Int {
        let rounded = Int(value.rounded())
        if value > 0 && rounded == 0 { return 1 }
        return max(0, rounded)
    }

    // MARK: - One workout

    private struct Fact {
        var start: Date
        var sport: SportKind
        var minutes: Double
        var aerobic: Double
        var anaerobic: Double
        var climb: Double
        var run: Bool
        var technique: Double?
        var recoveryDrop: Double?

        var hard: Bool {
            sport == .hiit || anaerobic >= hardAnaerobicTrimp
        }

        init(_ workout: WorkoutRecord) {
            start = workout.start
            sport = workout.sport
            minutes = max(0, workout.trainingDuration / 60)
            let split = AnalysisScore.impulse(of: workout)
            aerobic = split.aerobic
            anaerobic = split.anaerobic
            climb = workout.elevationGainMeters.isFinite ? max(0, workout.elevationGainMeters) : 0
            run = workout.sport.isRunFamily
            technique = Self.technique(workout, run: run)
            let recovered = workout.aerobicRecoveryHeartRate
            if let finish = Self.finishHeartRate(workout), recovered > 0, finish > recovered {
                recoveryDrop = finish - recovered
            } else {
                recoveryDrop = nil
            }
        }

        /// Heart rate at the end of the workout. Cole's one-minute drop is this
        /// value minus the absolute heart rate stored about a minute later.
        /// The session average sits below the finish, so it is not a stand-in.
        /// No sample in the last two minutes means the drop is unknown.
        private static func finishHeartRate(_ workout: WorkoutRecord) -> Double? {
            let elapsed = workout.elapsedDuration
            guard elapsed.isFinite, elapsed > 0 else { return nil }
            let samples = workout.heartRate.filter { $0.second.isFinite && $0.value.isFinite && $0.value > 0 }
            let nearEnd = samples.filter { $0.second >= elapsed - 120 && $0.second <= elapsed + 5 }
            return nearEnd.max { $0.second < $1.second }?.value
        }

        /// Mean of whichever run signals exist. Nil when this is not a run or
        /// none of the signals were stored.
        private static func technique(_ workout: WorkoutRecord, run: Bool) -> Double? {
            guard run else { return nil }
            var parts: [Double] = []
            let cadence = workout.resolvedAverageCadence
            if cadence > 0 { parts.append(cadenceScore(cadence)) }
            let contact = mean(workout.groundContact)
            if contact > 0 { parts.append(contactScore(contact)) }
            let oscillation = mean(workout.verticalOscillation)
            if oscillation > 0 { parts.append(oscillationScore(oscillation)) }
            if let cv = paceVariation(workout.paceSeries) { parts.append(paceScore(cv)) }
            guard !parts.isEmpty else { return nil }
            return parts.reduce(0, +) / Double(parts.count)
        }

        /// 165–184 spm is full. The outdoor optimum sits near 171–174.
        /// 140 and 210 are the edges.
        private static func cadenceScore(_ stepsPerMinute: Double) -> Double {
            if stepsPerMinute >= 165 && stepsPerMinute <= 184 { return 100 }
            if stepsPerMinute < 165 { return unit((stepsPerMinute - 140) / 25) * 100 }
            return unit((210 - stepsPerMinute) / 26) * 100
        }

        /// Milliseconds. 250 and under is full, matching the chart bands through Z3.
        /// 320 is empty.
        private static func contactScore(_ milliseconds: Double) -> Double {
            if milliseconds <= 250 { return 100 }
            return unit((320 - milliseconds) / 70) * 100
        }

        /// Millimeters. 90 and under is full. 150 is empty.
        /// A smaller bounce has a moderate published link with running economy;
        /// ground-contact time does not, so contact only follows the chart.
        private static func oscillationScore(_ millimeters: Double) -> Double {
            if millimeters <= 90 { return 100 }
            return unit((150 - millimeters) / 60) * 100
        }

        /// Coefficient of variation of pace. 6% and under is full. 25% is empty.
        private static func paceScore(_ variation: Double) -> Double {
            if variation <= 0.06 { return 100 }
            return unit((0.25 - variation) / 0.19) * 100
        }

        private static func unit(_ value: Double) -> Double {
            min(1, max(0, value))
        }

        private static func mean(_ points: [SeriesPoint]) -> Double {
            let values = points.map(\.value).filter { $0.isFinite && $0 > 0 }
            guard !values.isEmpty else { return 0 }
            return values.reduce(0, +) / Double(values.count)
        }

        private static func paceVariation(_ points: [SeriesPoint]) -> Double? {
            let values = points.map(\.value).filter { $0.isFinite && $0 > 0 }
            guard values.count >= 5 else { return nil }
            let mean = values.reduce(0, +) / Double(values.count)
            guard mean > 0 else { return nil }
            let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
            return sqrt(variance) / mean
        }
    }
}
