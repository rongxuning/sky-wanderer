import Foundation

// swiftc -swift-version 5 \
//   codes/ios/Shared/Models.swift \
//   codes/ios/Shared/Formatting.swift \
//   codes/ios/Shared/TrainingEstimate.swift \
//   codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/HeartRateZoneProfile.swift \
//   codes/ios/Shared/HeartRateZoneMath.swift \
//   codes/ios/Shared/HeartRateZoneStore.swift \
//   codes/ios/Shared/WorkoutTrackStore.swift \
//   codes/ios/Shared/SampleLibrary.swift \
//   codes/ios/Shared/AnalysisScorePlaceholder.swift \
//   codes/ios/Shared/AnalysisScore.swift \
//   codes/ios/Shared/AnalysisPeriod.swift \
//   codes/ios/Shared/AnalysisDashboard.swift \
//   codes/ios/analysis-dashboard-check/main.swift \
//   -o /tmp/analysis-dashboard-check && /tmp/analysis-dashboard-check

enum MapOrigin {
    static let fallback = GeoPoint(latitude: 31.24, longitude: 121.49, altitude: 12, timestamp: nil)
}

enum RouteClimbMethod: String, Codable, Hashable {
    case step
    case smoothed
}

enum AppFiles {
    static func directory() throws -> URL {
        FileManager.default.temporaryDirectory
    }
}

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { failures.append(message) }
}

func near(_ actual: Double, _ expected: Double, _ tolerance: Double, _ message: String) {
    check(abs(actual - expected) <= tolerance, "\(message): \(actual) !~ \(expected)")
}

let calendar = AnalysisPeriodCalendar.shanghai
UserDefaults.standard.removeObject(forKey: HeartRateZoneStore.storageKey)

func shanghai(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 8) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

func workout(
    start: Date,
    sport: SportKind = .outdoorRunning,
    meters: Double = 5_000,
    minutes: Double = 30,
    heart: Double = 140,
    energy: Double = 300,
    climb: Double = 40,
    cadence: Double = 170
) -> WorkoutRecord {
    WorkoutRecord(
        id: UUID(),
        sport: sport,
        start: start,
        end: start.addingTimeInterval(minutes * 60),
        distanceMeters: meters,
        energyKilocalories: energy,
        averageHeartRate: heart,
        averageCadence: cadence,
        elevationGainMeters: climb,
        route: [],
        splits: [
            KilometerSplit(
                index: 1,
                paceSecPerKm: 360,
                cadence: cadence,
                heartRate: heart,
                partial: false,
                energyKilocalories: 60,
                distanceMeters: 1_000,
                durationSeconds: 360
            )
        ],
        heartRate: heart > 0 ? [SeriesPoint(second: 0, value: heart), SeriesPoint(second: minutes * 60, value: heart)] : [],
        cadenceSeries: [],
        paceSeries: [],
        stride: [],
        elevation: [],
        groundContact: [],
        power: [],
        origin: .apple,
        healthKitUUID: UUID().uuidString
    )
}

let anchor = shanghai(2026, 11, 11)
let monday = shanghai(2026, 11, 9)
let tuesday = shanghai(2026, 11, 10)
let previousMonday = shanghai(2026, 11, 2)
let workouts = [
    workout(start: monday, meters: 4_400, minutes: 32, heart: 140, energy: 400, climb: 80),
    workout(start: tuesday, sport: .functionalStrength, meters: 0, minutes: 40, heart: 120, energy: 280, climb: 0, cadence: 0),
    workout(start: previousMonday, meters: 2_000, minutes: 20, heart: 130, energy: 180, climb: 10)
]

let overview = AnalysisDashboard.overview(workouts: workouts, window: .week, anchor: anchor, calendar: calendar)
near(overview.distanceMeters, 4_400, 0.1, "week distance is only this week's runs")
near(overview.energyKilocalories, 680, 0.1, "week energy sums both sports")
check(overview.durationSeconds == 72 * 60, "week duration is 32 + 40 minutes, got \(overview.durationSeconds)")
check(overview.distanceDelta != nil, "week distance compares with the previous week")
check((overview.distanceDelta?.percent ?? 0) > 0, "more distance than last week is a positive percent")
check(overview.distanceDelta?.tone == .positive, "distance growth is positive")
check(overview.count == 2, "week count is both sessions, got \(overview.count)")
near(overview.elevationGainMeters, 80, 0.1, "week climb sums the sessions, got \(overview.elevationGainMeters)")
near(overview.averageHeartRate, (140 * 32 + 120 * 40) / 72, 0.2, "week heart rate is duration weighted, got \(overview.averageHeartRate)")
near(overview.averageCadence, 170, 0.2, "week cadence ignores the session without steps, got \(overview.averageCadence)")
check(overview.averageStrideMeters > 0.7 && overview.averageStrideMeters < 0.9, "week stride comes from distance and cadence, got \(overview.averageStrideMeters)")
check(overview.totalLoad > 0, "week load sums session load, got \(overview.totalLoad)")
check(overview.averageGroundContactMs == 0, "missing ground contact stays empty")
check(overview.averageVerticalOscillationCm == 0, "missing oscillation stays empty")

var contactRun = workouts[0]
contactRun.groundContact = [SeriesPoint(second: 0, value: 248), SeriesPoint(second: 32 * 60, value: 248)]
contactRun.verticalOscillation = [SeriesPoint(second: 0, value: 78), SeriesPoint(second: 32 * 60, value: 78)]
let contactOverview = AnalysisDashboard.overview(workouts: [contactRun, workouts[1]], window: .week, anchor: anchor, calendar: calendar)
near(contactOverview.averageGroundContactMs, 248, 0.2, "ground contact averages the recorded series, got \(contactOverview.averageGroundContactMs)")
near(contactOverview.averageVerticalOscillationCm, 7.8, 0.05, "oscillation is shown in centimeters, got \(contactOverview.averageVerticalOscillationCm)")

let paceDelta = AnalysisDashboard.delta(300, previous: 360, rule: .lowerBetter)
check(paceDelta?.tone == .positive, "a faster pace is positive even though the number fell")
let heartDelta = AnalysisDashboard.delta(150, previous: 120, rule: .neutral)
check(heartDelta?.tone == .neutral, "a higher heart rate is not scored as progress")
check(AnalysisDashboard.delta(10, previous: 0, rule: .higherBetter) == nil, "a zero baseline does not invent a percent")
check(AnalysisDashboard.delta(10, previous: nil, rule: .higherBetter) == nil, "总览 has no previous period")

let empty = AnalysisDashboard.overview(workouts: [], window: .week, anchor: anchor, calendar: calendar)
check(empty.distanceMeters == 0 && empty.trainingScore == 0, "empty history stays at zero")
check(AnalysisDashboard.sportMix([]) .isEmpty, "no workouts means no sport slices")

let mix = AnalysisDashboard.sportMix(AnalysisDashboard.workouts(workouts, window: .week, anchor: anchor))
check(mix.map(\.sport) == [.outdoorRunning, .functionalStrength], "slices follow SportKind order, got \(mix.map(\.sport))")
check(!mix.contains { $0.sport == .hiit }, "综合训练 is not invented")
near(mix[0].share, 0.5, 0.001, "one of two sessions is half")

let ability = AnalysisDashboard.ability(workouts: workouts, window: .week, anchor: anchor, now: anchor, calendar: calendar)
let stamina = ability.axes.first { $0.dimension == .stamina }
check(stamina?.score != nil, "heart-rate workouts support 体力")
let noHeart = [workout(start: monday, sport: .functionalStrength, meters: 0, minutes: 20, heart: 0, energy: 100, climb: 0, cadence: 0)]
let blankAbility = AnalysisDashboard.ability(workouts: noHeart, window: .week, anchor: anchor, now: anchor, calendar: calendar)
check(blankAbility.axes.first { $0.dimension == .stamina }?.score == nil, "no heart rate leaves 体力 empty")
check(blankAbility.axes.first { $0.dimension == .recovery }?.score == nil, "no heart rate or 综合训练 leaves 恢复 empty")
check(blankAbility.composite == nil || blankAbility.axes.contains { $0.score != nil }, "composite needs a supported axis")
check(AnalysisDashboard.ability(workouts: [], window: .week, anchor: anchor, now: anchor, calendar: calendar).composite == nil, "no workouts is 暂无, not a zero score")

let trend = AnalysisDashboard.trend(
    workouts: workouts,
    window: .week,
    anchor: anchor,
    metric: .distance,
    comparePrevious: true,
    calendar: calendar
)
check(trend.points.count == 7, "a week has seven trend points, got \(trend.points.count)")
check(trend.previousPoints.count == 7, "previous week also has seven points")
near(trend.points.map(\.value).reduce(0, +), 4.4, 0.01, "week distance trend sums to 4.4 km")
check(trend.points.contains { $0.value == 0 }, "rest days stay on the chart as zero")
let countTrend = AnalysisDashboard.trend(workouts: workouts, window: .week, anchor: anchor, metric: .count, comparePrevious: false, calendar: calendar)
near(countTrend.points[0].value, 1, 0.01, "Monday count is one session, got \(countTrend.points[0].value)")
near(countTrend.peak, 1, 0.01, "count peak follows the busiest day, got \(countTrend.peak)")
let climbTrend = AnalysisDashboard.trend(workouts: workouts, window: .week, anchor: anchor, metric: .climb, comparePrevious: false, calendar: calendar)
near(climbTrend.points[0].value, 80, 0.1, "Monday climb is the recorded elevation, got \(climbTrend.points[0].value)")
let heartTrend = AnalysisDashboard.trend(workouts: workouts, window: .week, anchor: anchor, metric: .heartRate, comparePrevious: false, calendar: calendar)
near(heartTrend.points[0].value, 140, 0.2, "Monday heart rate comes from the session, got \(heartTrend.points[0].value)")
let cadenceTrend = AnalysisDashboard.trend(workouts: workouts, window: .week, anchor: anchor, metric: .cadence, comparePrevious: false, calendar: calendar)
near(cadenceTrend.points[0].value, 170, 0.2, "Monday cadence comes from the session, got \(cadenceTrend.points[0].value)")
check(cadenceTrend.points[1].value == 0, "a session without cadence leaves that day at zero")
check(AnalysisDashboard.axisMaximum([0, 0]) == 1, "an empty axis still has a top")
check(AnalysisDashboard.axisMaximum([4.4]) > 4.4, "the axis sits above the peak")

let month = AnalysisDashboard.trend(workouts: workouts, window: .month, anchor: anchor, metric: .count, comparePrevious: true, calendar: calendar)
check(month.points.count == 30, "November 2026 has 30 day buckets, got \(month.points.count)")
check(month.previousPoints.count == 31, "October 2026 has 31 day buckets, got \(month.previousPoints.count)")
let year = AnalysisDashboard.trend(workouts: workouts, window: .year, anchor: anchor, metric: .energy, comparePrevious: false, calendar: calendar)
check(year.points.count == 12, "a year has twelve buckets")

let nextYear = AnalysisPeriodAnchor.page(anchor: anchor, window: .year, by: 1, calendar: calendar)
let nextYearParts = calendar.dateComponents([.year], from: nextYear!)
check(nextYearParts.year == 2027, "year chevron moves one year, got \(nextYearParts)")
check(AnalysisPeriodAnchor.page(anchor: anchor, window: .all, by: 1, calendar: calendar) == nil, "总览 has no next period")
check(AnalysisPeriodAnchor.shift(anchor: anchor, window: .year, by: 1, calendar: calendar) == nil, "calendar swipe still does not page a year")

let runPerformance = AnalysisDashboard.performance(
    workouts: workouts,
    window: .week,
    anchor: anchor,
    sport: .outdoorRunning,
    compare: .previous,
    calendar: calendar
)
check(runPerformance.family == .route, "running uses route metrics")
check(runPerformance.metrics.contains { $0.title == "平均配速" && $0.value != AnalysisDashboard.missing }, "pace comes from the run")
check(runPerformance.zoneShares.contains { $0.seconds > 0 }, "heart-rate series fills a zone")

let gym = AnalysisDashboard.performance(
    workouts: workouts,
    window: .week,
    anchor: anchor,
    sport: .functionalStrength,
    compare: .previous,
    calendar: calendar
)
check(gym.family == .mixed, "力量训练 uses mixed metrics")
check(gym.metrics.contains { $0.title == "卡路里" }, "mixed metrics include calories")
check(!gym.metrics.contains { $0.title == "平均配速" }, "力量训练 does not invent pace")

let octoberRun = workout(start: shanghai(2026, 10, 12), meters: 10_000, minutes: 60, heart: 135, energy: 500, climb: 20)
let monthScoped = workouts + [octoberRun]
let lastMonthFromWeek = AnalysisDashboard.performance(
    workouts: monthScoped,
    window: .week,
    anchor: anchor,
    sport: .outdoorRunning,
    compare: .lastMonth,
    calendar: calendar
)
check(lastMonthFromWeek.metrics.contains { $0.title == "总距离" && $0.value == "6.4 km" }, "上月 compares this month, not this week, got \(lastMonthFromWeek.metrics.first { $0.title == "总距离" }?.value ?? "")")
check(lastMonthFromWeek.metrics.first { $0.title == "总距离" }?.delta != nil, "上月 has a same-length baseline")

let lastWeekFromMonth = AnalysisDashboard.performance(
    workouts: monthScoped,
    window: .month,
    anchor: shanghai(2026, 11, 1),
    sport: .outdoorRunning,
    compare: .lastWeek,
    now: anchor,
    calendar: calendar
)
check(lastWeekFromMonth.metrics.contains { $0.title == "总距离" && $0.value == "4.4 km" }, "month opened on day 1 still compares the latest week, got \(lastWeekFromMonth.metrics.first { $0.title == "总距离" }?.value ?? "")")

let lastMonthFromYear = AnalysisDashboard.performance(
    workouts: monthScoped,
    window: .year,
    anchor: shanghai(2026, 1, 1),
    sport: .outdoorRunning,
    compare: .lastMonth,
    now: anchor,
    calendar: calendar
)
check(lastMonthFromYear.metrics.contains { $0.title == "总距离" && $0.value == "6.4 km" }, "year mode 上月 uses the current month, not January, got \(lastMonthFromYear.metrics.first { $0.title == "总距离" }?.value ?? "")")

let octoberEnd = shanghai(2026, 10, 31)
let lateOctober = workout(start: shanghai(2026, 10, 30), meters: 3_000, minutes: 20, heart: 136, energy: 160, climb: 8)
let novemberSpill = workout(start: shanghai(2026, 11, 1), meters: 8_000, minutes: 45, heart: 138, energy: 360, climb: 15)
let pastMonthWeek = AnalysisDashboard.performance(
    workouts: monthScoped + [lateOctober, novemberSpill],
    window: .month,
    anchor: octoberEnd,
    sport: .outdoorRunning,
    compare: .lastWeek,
    now: shanghai(2026, 12, 20),
    calendar: calendar
)
check(pastMonthWeek.metrics.contains { $0.title == "总距离" && $0.value == "3.0 km" }, "a past month 上周 does not count the next month, got \(pastMonthWeek.metrics.first { $0.title == "总距离" }?.value ?? "")")

let octoberSunday = workout(start: shanghai(2026, 10, 25), meters: 5_000, minutes: 30, heart: 134, energy: 220, climb: 12)
let octoberTuesday = workout(start: shanghai(2026, 10, 20), meters: 10_000, minutes: 55, heart: 136, energy: 480, climb: 18)
let equalPastMonthWeek = AnalysisDashboard.performance(
    workouts: [octoberTuesday, octoberSunday, lateOctober, novemberSpill],
    window: .month,
    anchor: octoberEnd,
    sport: .outdoorRunning,
    compare: .lastWeek,
    now: shanghai(2026, 12, 20),
    calendar: calendar
)
let equalPastMonthDistance = equalPastMonthWeek.metrics.first { $0.title == "总距离" }
check(equalPastMonthDistance?.value == "3.0 km", "past month 上周 still drops the next month, got \(equalPastMonthDistance?.value ?? "")")
near(equalPastMonthDistance?.delta?.percent ?? 999, -70, 0.5, "past month 上周 compares the same weekdays, got \(equalPastMonthDistance?.delta?.percent ?? 999)")

let decemberFirst = AnalysisDashboard.performance(
    workouts: [
        workout(start: shanghai(2026, 11, 23), meters: 7_000, minutes: 40, heart: 135, energy: 300, climb: 10),
        workout(start: shanghai(2026, 11, 25), meters: 10_000, minutes: 55, heart: 136, energy: 480, climb: 18),
        workout(start: shanghai(2026, 11, 30), meters: 4_000, minutes: 24, heart: 134, energy: 180, climb: 8),
        workout(start: shanghai(2026, 12, 1), meters: 2_000, minutes: 16, heart: 132, energy: 120, climb: 6)
    ],
    window: .month,
    anchor: shanghai(2026, 12, 1),
    sport: .outdoorRunning,
    compare: .lastWeek,
    now: shanghai(2026, 12, 1),
    calendar: calendar
)
let decemberFirstDistance = decemberFirst.metrics.first { $0.title == "总距离" }
check(decemberFirstDistance?.value == "2.0 km", "month start 上周 keeps only days inside the month, got \(decemberFirstDistance?.value ?? "")")
near(decemberFirstDistance?.delta?.percent ?? 999, -80, 0.5, "month start 上周 still compares the previous week's same days, got \(decemberFirstDistance?.delta?.percent ?? 999)")

let pastYearWeek = AnalysisDashboard.performance(
    workouts: [
        workout(start: shanghai(2025, 12, 23), meters: 10_000, minutes: 55, heart: 136, energy: 480, climb: 18),
        workout(start: shanghai(2025, 12, 25), meters: 5_000, minutes: 30, heart: 134, energy: 220, climb: 12),
        workout(start: shanghai(2025, 12, 30), meters: 3_000, minutes: 20, heart: 136, energy: 160, climb: 8),
        workout(start: shanghai(2026, 1, 1), meters: 8_000, minutes: 45, heart: 138, energy: 360, climb: 15)
    ],
    window: .year,
    anchor: shanghai(2025, 1, 1),
    sport: .outdoorRunning,
    compare: .lastWeek,
    now: shanghai(2026, 12, 20),
    calendar: calendar
)
let pastYearDistance = pastYearWeek.metrics.first { $0.title == "总距离" }
check(pastYearDistance?.value == "3.0 km", "past year 上周 does not count the next year, got \(pastYearDistance?.value ?? "")")
near(pastYearDistance?.delta?.percent ?? 999, -70, 0.5, "past year 上周 compares the same weekdays, got \(pastYearDistance?.delta?.percent ?? 999)")

let januaryStrength = workout(start: shanghai(2026, 1, 5), sport: .functionalStrength, meters: 0, minutes: 40, heart: 120, energy: 200, climb: 0, cadence: 0)
let decemberRun = workout(start: shanghai(2026, 12, 20), meters: 5_000, minutes: 30, heart: 140, energy: 300, climb: 10)
let lateYear = AnalysisDashboard.ability(
    workouts: [januaryStrength, decemberRun],
    window: .year,
    anchor: shanghai(2026, 12, 20),
    now: shanghai(2026, 12, 20),
    calendar: calendar
)
check(lateYear.axes.first { $0.dimension == .strength }?.score == nil, "January strength is outside the 28-day score window")
check(lateYear.axes.first { $0.dimension == .stamina }?.score != nil, "December heart rate still supports 体力")

let nightStart = shanghai(2026, 11, 8, 23)
let nightEnd = shanghai(2026, 11, 9, 7)
let weekStart = shanghai(2026, 11, 9, 0)
let weekEnd = shanghai(2026, 11, 16, 0)
let clipped = AnalysisDashboard.averageSleepHours(
    samples: [(nightStart, nightEnd), (shanghai(2026, 11, 9, 23), shanghai(2026, 11, 10, 7))],
    start: weekStart,
    end: weekEnd,
    calendar: calendar
)
near(clipped ?? -1, 7.5, 0.05, "sleep is the average night, and a night that started before the week still counts")

let staged = AnalysisDashboard.averageSleepHours(
    samples: [
        (shanghai(2026, 11, 9, 23), shanghai(2026, 11, 9, 23).addingTimeInterval(40 * 60)),
        (shanghai(2026, 11, 9, 23).addingTimeInterval(40 * 60), shanghai(2026, 11, 10, 7)),
        (shanghai(2026, 11, 10, 23), shanghai(2026, 11, 11, 7))
    ],
    start: weekStart,
    end: weekEnd,
    calendar: calendar
)
near(staged ?? -1, 8, 0.05, "sleep stages across midnight stay one night, got \(staged ?? -1)")

let gapped = AnalysisDashboard.averageSleepHours(
    samples: [
        (shanghai(2026, 11, 9, 23), shanghai(2026, 11, 10, 1)),
        (shanghai(2026, 11, 10, 1).addingTimeInterval(30 * 60), shanghai(2026, 11, 10, 7))
    ],
    start: weekStart,
    end: weekEnd,
    calendar: calendar
)
near(gapped ?? -1, 7.5, 0.05, "an awake gap between stages is not counted as sleep, got \(gapped ?? -1)")

let overlapped = AnalysisDashboard.averageSleepHours(
    samples: [
        (shanghai(2026, 11, 9, 23), shanghai(2026, 11, 10, 7)),
        (shanghai(2026, 11, 9, 23).addingTimeInterval(30 * 60), shanghai(2026, 11, 10, 0).addingTimeInterval(30 * 60)),
        (shanghai(2026, 11, 10, 4), shanghai(2026, 11, 10, 7))
    ],
    start: weekStart,
    end: weekEnd,
    calendar: calendar
)
near(overlapped ?? -1, 8, 0.05, "overlapping stages stay one night and are not counted twice, got \(overlapped ?? -1)")

let load = AnalysisDashboard.load(workouts: workouts, window: .week, anchor: anchor, now: anchor, calendar: calendar)
check(load.daily.contains { $0.value > 0 }, "daily load follows sessions with heart rate")
check(load.weeklyLoad > 0, "weekly load is the sum of session loads")
check(load.acute != nil && load.chronic != nil, "acute and chronic come from the load series")

let records = AnalysisDashboard.records(workouts: workouts, window: .week, anchor: anchor, calendar: calendar)
check(records.first { $0.title == "最长距离" }?.workoutID != nil, "longest distance points at a workout")
check(records.first { $0.title == "连续训练天数" }?.value == "2 天", "Monday and Tuesday are a two-day streak, got \(records.first { $0.title == "连续训练天数" }?.value ?? "")")
check(records.first { $0.title == "个人最佳成绩" }?.value.contains("1 km") == true, "best split is a real kilometer")

let none = AnalysisDashboard.records(workouts: [], window: .all, anchor: anchor, calendar: calendar)
check(none.allSatisfy { $0.value == AnalysisDashboard.missing }, "empty records say 暂无数据")
check(none.allSatisfy { $0.workoutID == nil }, "empty records do not link a fake workout")

let health = AnalysisRecoveryHealth.empty
check(!health.hasAnySample, "missing HRV, sleep, and resting heart rate stay empty")
check(health.series.hrv.isEmpty && health.series.vo2Max.isEmpty, "empty recovery has no health chart points")
check(AnalysisDashboard.missing == "暂无数据", "the empty label stays 暂无数据")

let healthAnchor = shanghai(2026, 11, 11, 12)
let emptySeries = AnalysisDashboard.recoverySeries(
    hrv: [],
    restingHeartRate: [],
    sleepSamples: [],
    vo2Max: [],
    window: .week,
    anchor: healthAnchor,
    earliestWorkout: shanghai(2026, 11, 9),
    now: healthAnchor,
    calendar: calendar
)
check(emptySeries.hrv.isEmpty, "a week with no HRV samples draws no HRV points")
check(emptySeries.restingHeartRate.isEmpty, "a week with no resting heart rate draws no points")
check(emptySeries.sleepHours.isEmpty, "a week with no sleep draws no sleep points")
check(emptySeries.vo2Max.isEmpty, "a week with no VO2 max draws no points")

let weekSeries = AnalysisDashboard.recoverySeries(
    hrv: [
        (shanghai(2026, 11, 9, 7), 40),
        (shanghai(2026, 11, 9, 21), 60),
        (shanghai(2026, 11, 11, 8), 50),
        (shanghai(2026, 11, 10, 8), 0),
        (shanghai(2026, 11, 8, 8), 90)
    ],
    restingHeartRate: [
        (shanghai(2026, 11, 9, 6), 52),
        (shanghai(2026, 11, 9, 7), 56)
    ],
    sleepSamples: [
        (shanghai(2026, 11, 8, 23), shanghai(2026, 11, 9, 7)),
        (shanghai(2026, 11, 10, 23), shanghai(2026, 11, 11, 6))
    ],
    vo2Max: [
        (shanghai(2026, 11, 9, 8), 44),
        (shanghai(2026, 11, 9, 18), 46),
        (shanghai(2026, 11, 12, 9), 47)
    ],
    window: .week,
    anchor: healthAnchor,
    earliestWorkout: shanghai(2026, 11, 9),
    now: healthAnchor,
    calendar: calendar
)
check(weekSeries.hrv.count == 7, "week HRV keeps every day on the axis, got \(weekSeries.hrv.count)")
near(weekSeries.hrv.first?.value ?? -1, 50, 0.01, "same-day HRV samples average")
check(weekSeries.hrv.first?.label.contains("11/9") == true, "week HRV labels keep the month and day")
check(weekSeries.hrv.dropFirst().first?.missing == true, "a day with no HRV sample stays on the axis as missing")
check(!weekSeries.hrv.contains { !$0.missing && $0.value == 0 }, "a zero HRV sample is not plotted")
check(!weekSeries.hrv.contains { calendar.isDate($0.date, inSameDayAs: shanghai(2026, 11, 8)) }, "HRV outside the week stays off the chart")
near(weekSeries.restingHeartRate.first?.value ?? -1, 54, 0.01, "same-day resting heart rates average")
check(weekSeries.restingHeartRate.count == 7, "week resting heart rate keeps every day on the axis")
check(weekSeries.sleepHours.count == 7, "week sleep keeps every day on the axis, got \(weekSeries.sleepHours.count)")
near(weekSeries.sleepHours.first?.value ?? -1, 7, 0.05, "a night that started before the week still counts on the wake day, clipped to the week")
check(weekSeries.sleepHours.dropFirst().first?.missing == true, "a night with no sleep stays on the axis as missing")
near(weekSeries.sleepHours.dropFirst(2).first?.value ?? -1, 7, 0.05, "the second night is 7 hours")
check(weekSeries.vo2Max.count == 7, "week VO2 max keeps every day on the axis, got \(weekSeries.vo2Max.count)")
near(weekSeries.vo2Max.first?.value ?? -1, 46, 0.01, "VO2 max keeps the latest sample of the day")
check(weekSeries.vo2Max.dropFirst().first?.missing == true, "a day with no VO2 sample stays on the axis as missing")

let yearSeries = AnalysisDashboard.recoverySeries(
    hrv: [
        (shanghai(2026, 11, 9, 8), 40),
        (shanghai(2026, 11, 20, 8), 60),
        (shanghai(2026, 12, 2, 8), 55)
    ],
    restingHeartRate: [],
    sleepSamples: [],
    vo2Max: [
        (shanghai(2026, 11, 9, 8), 44),
        (shanghai(2026, 11, 20, 8), 48)
    ],
    window: .year,
    anchor: shanghai(2026, 12, 20),
    earliestWorkout: shanghai(2026, 1, 2),
    now: shanghai(2026, 12, 20),
    calendar: calendar
)
check(yearSeries.hrv.map(\.label) == (1...12).map { "\($0)月" }, "year HRV keeps every month on the axis, got \(yearSeries.hrv.map(\.label))")
check(yearSeries.hrv.prefix(10).allSatisfy(\.missing), "months before November stay on the year axis as missing")
near(yearSeries.hrv.dropFirst(10).first?.value ?? -1, 50, 0.01, "November HRV averages the days that have samples")
near(yearSeries.vo2Max.dropFirst(10).first?.value ?? -1, 48, 0.01, "November VO2 max keeps the latest sample in the month")
check(yearSeries.vo2Max.last?.missing == true, "December VO2 max stays missing when that month has no sample")

let rising = AnalysisDashboard.healthPeriodStats(weekSeries.hrv)
near(rising.average ?? -1, 50, 0.01, "HRV period average uses the plotted days, got \(rising.average ?? -1)")
near(rising.maximum ?? -1, 50, 0.01, "HRV period maximum is the highest plotted day")
near(rising.minimum ?? -1, 50, 0.01, "HRV period minimum is the lowest plotted day")
check(rising.trend == .flat, "two equal HRV days stay flat")

let spread = AnalysisDashboard.healthPeriodStats([
    AnalysisTrendPoint(date: shanghai(2026, 11, 9), value: 40, label: "11/9"),
    AnalysisTrendPoint(date: shanghai(2026, 11, 10), value: 0, label: "11/10", missing: true),
    AnalysisTrendPoint(date: shanghai(2026, 11, 11), value: 60, label: "11/11"),
    AnalysisTrendPoint(date: shanghai(2026, 11, 12), value: 50, label: "11/12")
])
near(spread.average ?? -1, 50, 0.01, "period average ignores missing days, got \(spread.average ?? -1)")
near(spread.maximum ?? -1, 60, 0.01, "period maximum ignores missing days")
near(spread.minimum ?? -1, 40, 0.01, "period minimum ignores missing days")
check(spread.trend == .up, "a later plotted value above the first day is an upward trend")

let falling = AnalysisDashboard.healthPeriodStats([
    AnalysisTrendPoint(date: shanghai(2026, 11, 9), value: 58, label: "11/9"),
    AnalysisTrendPoint(date: shanghai(2026, 11, 11), value: 52, label: "11/11")
])
check(falling.trend == .down, "a later plotted value below the first day is a downward trend")

let single = AnalysisDashboard.healthPeriodStats([
    AnalysisTrendPoint(date: shanghai(2026, 11, 9), value: 47, label: "11/9")
])
near(single.average ?? -1, 47, 0.01, "one plotted day is its own average")
check(single.trend == .unknown, "one plotted day has no trend arrow")

let emptyStats = AnalysisDashboard.healthPeriodStats(emptySeries.hrv)
check(emptyStats.average == nil && emptyStats.trend == .unknown, "an empty health series has no period stats")

let title = AnalysisPeriodTitle.make(window: .week, anchor: anchor, earliestWorkout: nil, now: anchor, calendar: calendar)
check(title == "2026年11月9日 – 15日", "week title keeps the year and the end day, got \(title)")

let today = shanghai(2026, 12, 26, 16)
let pastWeek = shanghai(2026, 11, 23, 12)
check(
    AnalysisPeriodAnchor.showsTodayButton(window: .week, anchor: pastWeek, now: today, calendar: calendar),
    "今天 shows when the week does not contain today"
)
check(
    !AnalysisPeriodAnchor.showsTodayButton(window: .week, anchor: today, now: today, calendar: calendar),
    "今天 hides when this week already contains today"
)
check(
    AnalysisPeriodAnchor.showsTodayButton(window: .month, anchor: pastWeek, now: today, calendar: calendar),
    "今天 shows for a month that is not the current month"
)
check(
    !AnalysisPeriodAnchor.showsTodayButton(window: .month, anchor: today, now: today, calendar: calendar),
    "今天 hides in the current month"
)
check(
    AnalysisPeriodAnchor.showsTodayButton(window: .year, anchor: shanghai(2025, 6, 1), now: today, calendar: calendar),
    "今天 shows for a year that is not the current year"
)
check(
    !AnalysisPeriodAnchor.showsTodayButton(window: .year, anchor: today, now: today, calendar: calendar),
    "今天 hides in the current year"
)
check(
    !AnalysisPeriodAnchor.showsTodayButton(window: .all, anchor: pastWeek, now: today, calendar: calendar),
    "总 already runs through today, so 今天 stays hidden"
)
check(
    !AnalysisPeriodAnchor.showsTodayButton(
        window: .all,
        anchor: shanghai(2026, 12, 31, 12),
        earliestWorkout: nil,
        now: today,
        calendar: calendar
    ),
    "总 hides 今天 even when there are no workouts and the anchor day is after today"
)
check(
    AnalysisPeriodAnchor.contains(
        window: .week,
        anchor: today,
        date: today,
        calendar: calendar
    ),
    "returning the anchor to today puts today inside the current week"
)

if failures.isEmpty {
    print("analysis-dashboard-check ok")
} else {
    for failure in failures { print("FAIL \(failure)") }
    exit(1)
}
