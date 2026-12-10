import Foundation

// swiftc -swift-version 5 codes/ios/Shared/Models.swift codes/ios/Shared/TrainingEstimate.swift \
//   codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/HeartRateZoneProfile.swift \
//   codes/ios/Shared/HeartRateZoneMath.swift \
//   codes/ios/Shared/HeartRateZoneStore.swift \
//   codes/ios/Shared/WorkoutTrackStore.swift \
//   codes/ios/Shared/SampleLibrary.swift \
//   codes/ios/Shared/AnalysisScorePlaceholder.swift \
//   codes/ios/Shared/AnalysisScore.swift \
//   codes/ios/Shared/AnalysisPeriod.swift \
//   codes/ios/analysis-score-check/main.swift \
//   -o /tmp/analysis-score-check && /tmp/analysis-score-check

/// SampleLibrary's preset route names this. The check does not compile LiveSession.
enum MapOrigin {
    static let fallback = GeoPoint(latitude: 31.24, longitude: 121.49, altitude: 12, timestamp: nil)
}

/// `SavedRoute.climbMethod` lives in `RouteStats.swift`. This check does not compile that file.
enum RouteClimbMethod: String, Codable, Hashable {
    case step
    case smoothed
}

/// `WorkoutTrackStore` asks for the app folder. The check never reads a track.
enum AppFiles {
    static func directory() throws -> URL {
        FileManager.default.temporaryDirectory
    }
}

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func near(_ actual: Double, _ expected: Double, _ tolerance: Double, _ message: String) {
    check(abs(actual - expected) <= tolerance, "\(message): \(actual) !~ \(expected)")
}

let calendar = AnalysisScoreCalendar.shanghai
// No-argument impulse and session load read UserDefaults.standard. Start from the draft profile.
UserDefaults.standard.removeObject(forKey: HeartRateZoneStore.storageKey)

func shanghai(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

// MARK: - Eight axes, clockwise from the top

let titles = AnalysisScoreDimension.allCases.map(\.title)
check(
    titles == ["体力", "力量", "爆发", "多样", "技术", "经验", "意志", "恢复"],
    "radar axes stay in clockwise order \(titles)"
)
check(AnalysisScoreDimension.allCases.count == 8, "eight dimensions")

let now = shanghai(2026, 11, 11, 16, 40)
let card = AnalysisScore.card(workouts: [], now: now)
check(!card.isFrameworkPlaceholder, "the score card is calculated, not a sample")
check(card.composite == 0, "no workouts is a zero composite")
check(card.current.values.allSatisfy { $0 == 0 }, "no workouts leaves every axis at 0")
check(card.trends.allSatisfy { $0.samples.count == AnalysisScore.trendSampleCount }, "each trend has the full sample")
check(
    card.trends.allSatisfy { trend in trend.samples.allSatisfy { $0.score == 0 } },
    "an empty history draws a zero line"
)

// MARK: - The sparkline window is the last three calendar months

let expectedStart = calendar.date(byAdding: .month, value: -3, to: now)!
check(card.window.end == now, "window ends at the anchor instant")
check(card.window.start == expectedStart, "window starts three calendar months earlier")
check(card.window.start != now.addingTimeInterval(-90 * 24 * 60 * 60), "three calendar months is not a fixed 90 days")

let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: card.window.start)
check(parts.year == 2026 && parts.month == 8 && parts.day == 11, "2026-11-11 minus three months is 2026-08-11, got \(parts)")
check(parts.hour == 16 && parts.minute == 40, "the window keeps the clock time")

let may31 = shanghai(2026, 5, 31, 8, 0)
let clamped = AnalysisScoreWindow.lastThreeMonths(ending: may31, calendar: calendar)
let clampedParts = calendar.dateComponents([.year, .month, .day], from: clamped.start)
check(
    clampedParts.year == 2026 && clampedParts.month == 2 && clampedParts.day == 28,
    "a short month clamps, May 31 minus three months is Feb 28, got \(clampedParts)"
)

for trend in card.trends {
    check(
        trend.samples.allSatisfy { $0.date >= card.window.start && $0.date <= card.window.end },
        "\(trend.dimension.title) samples stay inside the three-month window"
    )
    check(trend.samples.first?.date == card.window.start, "\(trend.dimension.title) starts on the window")
    check(trend.samples.last?.date == card.window.end, "\(trend.dimension.title) ends on the window")
}

let outside = AnalysisScoreSample(date: card.window.start.addingTimeInterval(-86_400), score: 40)
let inside = AnalysisScoreSample(date: card.window.start, score: 0)
let top = AnalysisScoreSample(date: card.window.end, score: 100)
let plotted = AnalysisSparklineLayout.normalized(samples: [outside, inside, top], window: card.window)
check(plotted.count == 2, "a day before the window is not drawn, count \(plotted.count)")
near(plotted[0].x, 0, 0.000_001, "first kept sample is the start of the window")
near(plotted[0].y, 0, 0.000_001, "score 0 sits on the bottom of a 0...100 axis")
near(plotted[1].x, 1, 0.000_001, "last sample is the end of the window")
near(plotted[1].y, 1, 0.000_001, "score 100 sits on the top of a 0...100 axis")

let midDate = card.window.start.addingTimeInterval(card.window.end.timeIntervalSince(card.window.start) / 2)
let mid = AnalysisSparklineLayout.normalized(
    samples: [AnalysisScoreSample(date: midDate, score: 50)],
    window: card.window
)
near(mid[0].x, 0.5, 0.000_001, "the middle of the window is the middle of the chart")
near(mid[0].y, 0.5, 0.000_001, "score 50 is halfway up the fixed axis")

// MARK: - Radar geometry follows the same clockwise order

check(AnalysisRadarLayout.vertexCount == 8, "radar has eight vertices")
check(AnalysisRadarLayout.fillOpacity >= 0.12 && AnalysisRadarLayout.fillOpacity <= 0.20, "radar fill stays a light primary")
check(AnalysisRadarLayout.ringFractions == [0.25, 0.5, 0.75, 1], "grid rings quarter the 100-point scale")

let topVertex = AnalysisRadarLayout.unitVertex(index: 0)
near(topVertex.x, 0, 0.000_001, "体力 is the top vertex")
near(topVertex.y, 1, 0.000_001, "体力 points up")
let upperRight = AnalysisRadarLayout.unitVertex(index: 1)
check(upperRight.x > 0 && upperRight.y > 0, "力量 is clockwise from 体力, in the upper right")

for index in 0..<AnalysisRadarLayout.vertexCount {
    let current = AnalysisRadarLayout.unitVertex(index: index)
    let next = AnalysisRadarLayout.unitVertex(index: (index + 1) % AnalysisRadarLayout.vertexCount)
    let cross = current.x * next.y - current.y * next.x
    check(cross < -0.5, "vertex \(index) steps clockwise, cross \(cross)")
    near(hypot(current.x, current.y), 1, 0.000_001, "unit vertex \(index) is on the ring")
}

let fullTop = AnalysisRadarLayout.point(index: 0, score: 100)
near(fullTop.x, 0, 0.000_001, "100 maps to the outer vertex")
near(fullTop.y, 1, 0.000_001, "100 reaches the top ring")
let halfTop = AnalysisRadarLayout.point(index: 0, score: 50)
near(halfTop.y, 0.5, 0.000_001, "50 is halfway to the ring")
let origin = AnalysisRadarLayout.point(index: 2, score: 0)
near(origin.x, 0, 0.000_001, "0 is the center")
near(origin.y, 0, 0.000_001, "0 has no radius")
let overScore = AnalysisRadarLayout.point(index: 2, score: 140)
near(overScore.x, 1, 0.000_001, "a score above 100 stays on the ring")
near(overScore.y, 0, 0.000_001, "爆发 is the right-hand vertex")

let ordered = [78, 71, 62, 64, 88, 67, 77, 64]
let samplePolygon = AnalysisRadarLayout.polygon(scores: ordered)
check(samplePolygon.count == 8, "the sample draws one vertex per axis")
check(
    zip(samplePolygon, ordered).allSatisfy { point, score in
        abs(hypot(point.x, point.y) - Double(score) / 100) < 0.000_001
    },
    "vertex radius is the axis score over 100"
)
check(
    Set(samplePolygon.map { hypot($0.x, $0.y) }).count >= 5,
    "the sample polygon is not a regular octagon"
)

// MARK: - The period control changes stats and the eight-axis score

func workout(start: Date, meters: Double, heart: Double = 140) -> WorkoutRecord {
    WorkoutRecord(
        id: UUID(),
        sport: .outdoorRunning,
        start: start,
        end: start.addingTimeInterval(1800),
        distanceMeters: meters,
        energyKilocalories: 120,
        averageHeartRate: heart,
        averageCadence: 170,
        elevationGainMeters: 20,
        route: [],
        splits: [],
        heartRate: [],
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

let workouts = [
    workout(start: shanghai(2026, 11, 11, 7, 0), meters: 5_000),
    workout(start: shanghai(2026, 11, 1, 7, 0), meters: 3_000),
    workout(start: shanghai(2026, 1, 15, 7, 0), meters: 2_000),
    workout(start: shanghai(2025, 6, 1, 7, 0), meters: 1_000)
]

let windows = StatsWindow.allCases
let snapshots = windows.map { window in
    AnalysisPageFrame.snapshot(workouts: workouts, window: window, now: now)
}
check(snapshots.count == 4, "week, month, year, and all")
let distances = snapshots.map(\.stats.distanceMeters)
check(
    distances == [5_000, 8_000, 10_000, 11_000],
    "each period keeps a different training total \(distances)"
)
let periodScores = snapshots.map(\.score.composite)
check(
    periodScores.allSatisfy { $0 > 0 },
    "each period with workouts has an eight-axis score \(periodScores)"
)
check(periodScores[0] != periodScores[1], "the month recomputes the eight axes from more workouts than the week")
check(periodScores[1] != periodScores[2], "the year recomputes the eight axes from more workouts than the month")
let soon = shanghai(2025, 6, 8, 8, 0)
let older = workout(start: shanghai(2024, 6, 1, 7, 0), meters: 1_000, heart: 150)
let yearSoon = AnalysisPageFrame.snapshot(workouts: workouts + [older], window: .year, now: soon)
let allSoon = AnalysisPageFrame.snapshot(workouts: workouts + [older], window: .all, now: soon)
check(
    yearSoon.score.current[.experience] != allSoon.score.current[.experience],
    "all time keeps the 2024 workout and the year does not, \(yearSoon.score.current[.experience] ?? -1) vs \(allSoon.score.current[.experience] ?? -1)"
)
check(
    snapshots.map(\.score.chartSamples.count) == [7, 30, 12, 2],
    "week, month, year, and all use their own buckets \(snapshots.map(\.score.chartSamples.count))"
)
check(snapshots.allSatisfy { !$0.score.isFrameworkPlaceholder }, "period scores are not the frozen sample")
check(snapshots[0].score.window != snapshots[1].score.window, "week and month score windows differ")
check(snapshots[1].score.window != snapshots[2].score.window, "month and year score windows differ")
check(snapshots[2].score.window != snapshots[3].score.window, "year and all score windows differ")
let weekOutside = workout(start: shanghai(2026, 10, 1, 7, 0), meters: 9_000, heart: 170)
let weekWithOutside = AnalysisPageFrame.snapshot(workouts: workouts + [weekOutside], window: .week, now: now)
check(
    weekWithOutside.score.composite == snapshots[0].score.composite,
    "a workout outside the week does not change that week's eight axes"
)

let empty = AnalysisPageFrame.snapshot(workouts: [], window: .week, now: now)
check(empty.stats.distanceMeters == 0, "a period with no workouts still has empty stats")
check(empty.score.composite == 0, "a period with no workouts scores 0")
check(empty.score.current.values.allSatisfy { $0 == 0 }, "an empty period collapses the radar")
check(empty.score != snapshots[0].score, "clearing workouts changes the score card")
check(empty.stats.distanceMeters != snapshots[0].stats.distanceMeters, "the week control still changes the stats card")

// MARK: - Score formula

let weightSum = AnalysisScoreDimension.allCases.reduce(0.0) { $0 + (AnalysisScore.weights[$1] ?? 0) }
near(weightSum, 1, 0.000_001, "axis weights sum to 1")

func axes(_ fill: Int, only: AnalysisScoreDimension? = nil) -> [AnalysisScoreDimension: Int] {
    Dictionary(uniqueKeysWithValues: AnalysisScoreDimension.allCases.map { dimension in
        (dimension, only == nil || only == dimension ? fill : 0)
    })
}
check(AnalysisScore.composite(axes(50)) == 50, "an even radar is its own composite")
check(AnalysisScore.composite(axes(100, only: .recovery)) == 18, "recovery weighs 0.18")
check(AnalysisScore.composite(axes(100, only: .stamina)) == 20, "stamina weighs 0.20")
check(AnalysisScore.composite(axes(100, only: .variety)) == 8, "variety weighs 0.08")
check(
    AnalysisScore.composite(axes(100, only: .recovery)) > AnalysisScore.composite(axes(100, only: .variety)),
    "recovery moves the composite more than variety"
)

near(AnalysisScore.recovery(acuteToChronic: 0.4), 85, 0.001, "prolonged rest is fresh but not full")
near(AnalysisScore.recovery(acuteToChronic: 0.8), 100, 0.001, "the low end of the 0.8–1.3 band is full")
near(AnalysisScore.recovery(acuteToChronic: 1.3), 100, 0.001, "the high end of the 0.8–1.3 band is full")
near(AnalysisScore.recovery(acuteToChronic: 1.5), 60, 0.001, "a 1.5 spike steps down")
near(AnalysisScore.recovery(acuteToChronic: 2), 25, 0.001, "double the chronic load is low")
near(AnalysisScore.recovery(acuteToChronic: 3), 0, 0.001, "a threefold spike is empty")
near(AnalysisScore.saturate(0, scale: 55), 0, 0.001, "no load is zero")
near(AnalysisScore.saturate(55, scale: 55), 100 * (1 - exp(-1)), 0.001, "the scale point is 1 − 1/e")
near(AnalysisScore.either(0, 0), 0, 0.001, "two empty signals stay empty")
near(AnalysisScore.either(100, 40), 100, 0.001, "one full signal fills the axis")
near(AnalysisScore.heartRateRecovery(12), 20, 0.001, "a 12 bpm drop is the floor")
near(AnalysisScore.heartRateRecovery(30), 100, 0.001, "a 30 bpm drop fills recovery")
check(AnalysisScore.monotonyScore(Array(repeating: 0, count: 28)) == 0, "a blank month has no variation to score")
check(AnalysisScore.monotonyScore(Array(repeating: 50, count: 28)) == 15, "the same load every day is flat")

func session(
    start: Date,
    sport: SportKind = .outdoorRunning,
    minutes: Double = 30,
    heart: Double = 140,
    cadence: Double = 0,
    climb: Double = 0,
    seriesHeart: Double? = nil,
    heartSeries: [SeriesPoint]? = nil,
    recoveryHeart: Double = 0
) -> WorkoutRecord {
    let duration = minutes * 60
    let heartRate: [SeriesPoint]
    if let heartSeries {
        heartRate = heartSeries
    } else if let seriesHeart {
        heartRate = [SeriesPoint(second: 0, value: seriesHeart), SeriesPoint(second: duration, value: seriesHeart)]
    } else {
        heartRate = []
    }
    return WorkoutRecord(
        id: UUID(),
        sport: sport,
        start: start,
        end: start.addingTimeInterval(duration),
        distanceMeters: sport.isRunFamily ? 5_000 : 0,
        energyKilocalories: 200,
        averageHeartRate: heart,
        averageCadence: cadence,
        elevationGainMeters: climb,
        route: [],
        splits: [],
        heartRate: heartRate,
        cadenceSeries: [],
        paceSeries: [],
        stride: [],
        elevation: [],
        groundContact: [],
        power: [],
        origin: .apple,
        healthKitUUID: nil,
        aerobicRecoveryHeartRate: recoveryHeart
    )
}

let easy = session(start: now, minutes: 60, heart: 120)
let easyImpulse = AnalysisScore.impulse(of: easy)
near(easyImpulse.aerobic, 120, 0.001, "60 min at 120 bpm is Z2, 60 × 2")
near(easyImpulse.anaerobic, 0, 0.001, "Z2 does not count as anaerobic")
check(easy.sessionLoad == Int((easyImpulse.aerobic + easyImpulse.anaerobic).rounded()), "impulse rounds to session load")

let zoned = session(start: now, minutes: 10, heart: 100, seriesHeart: 160)
let zonedImpulse = AnalysisScore.impulse(of: zoned)
check(
    zoned.sessionLoad == Int((zonedImpulse.aerobic + zonedImpulse.anaerobic).rounded()),
    "a heart-rate series uses the same Edwards total as session load"
)
check(zonedImpulse.anaerobic > zonedImpulse.aerobic, "a flat 160 bpm series sits in Z4")

// MARK: - Impulse follows the caller's heart-rate zone profile

func zoneProfile(method: HeartRateZoneMethod) -> HeartRateZoneProfile {
    var profile = HeartRateZoneProfile.draft
    profile.method = method
    profile.updatedAt = Date(timeIntervalSince1970: 0)
    profile.resting.auto = false
    profile.resting.manual = 54
    profile.max.auto = false
    profile.max.manual = 198
    profile.lactateThreshold.auto = false
    profile.lactateThreshold.manual = 175
    return profile
}

let maxHRProfile = zoneProfile(method: .maxHR)
let lthrProfile = zoneProfile(method: .lactateThreshold)

let maxHard = session(start: now, minutes: 10, heart: 175)
let maxHardImpulse = AnalysisScore.impulse(of: maxHard, profile: maxHRProfile)
near(maxHardImpulse.aerobic, 0, 0.001, "175 bpm at max 198 is above Z3")
near(maxHardImpulse.anaerobic, 40, 0.001, "five-zone anaerobic is Z4–Z5, here weight 4")
check(
    maxHard.sessionLoad(profile: maxHRProfile) == Int((maxHardImpulse.aerobic + maxHardImpulse.anaerobic).rounded()),
    "five-zone impulse rounds to that profile's session load"
)

let frielTempo = session(start: now, minutes: 10, heart: 160)
let frielTempoImpulse = AnalysisScore.impulse(of: frielTempo, profile: lthrProfile)
near(frielTempoImpulse.aerobic, 30, 0.001, "160 bpm is Friel Z3, 10 × 3 aerobic")
near(frielTempoImpulse.anaerobic, 0, 0.001, "Friel Z3 stays aerobic")
check(
    TrainingEstimate.sessionLoad(
        trainingDuration: frielTempo.trainingDuration,
        heartRate: frielTempo.heartRate,
        averageHeartRate: frielTempo.resolvedAverageHeartRate,
        profile: lthrProfile
    ) == Int((frielTempoImpulse.aerobic + frielTempoImpulse.anaerobic).rounded()),
    "Friel impulse rounds to that profile's session load"
)

let frielSeries: [SeriesPoint] = [
    SeriesPoint(second: 0, value: 140),
    SeriesPoint(second: 30, value: 140),
    SeriesPoint(second: 60, value: 150),
    SeriesPoint(second: 90, value: 150),
    SeriesPoint(second: 120, value: 160),
    SeriesPoint(second: 150, value: 160),
    SeriesPoint(second: 180, value: 170),
    SeriesPoint(second: 210, value: 170),
    SeriesPoint(second: 240, value: 178),
    SeriesPoint(second: 270, value: 178),
    SeriesPoint(second: 300, value: 183),
    SeriesPoint(second: 330, value: 183),
    SeriesPoint(second: 360, value: 190),
    SeriesPoint(second: 390, value: 190),
    SeriesPoint(second: 420, value: 190)
]
let frielZones = session(start: now, minutes: 7, heart: 140, heartSeries: frielSeries)
let frielImpulse = AnalysisScore.impulse(of: frielZones, profile: lthrProfile)
near(frielImpulse.aerobic, 6, 0.001, "Friel aerobic is Z1–Z3 only")
near(frielImpulse.anaerobic, 19, 0.001, "Friel anaerobic is Z4 through Z5c at weights 4, 5, 5, 5")

func scoreCard(_ rows: [WorkoutRecord], at instant: Date = now) -> AnalysisScoreCardModel {
    AnalysisScore.card(workouts: rows, now: instant, calendar: calendar)
}

let z2 = scoreCard([session(start: shanghai(2026, 11, 10, 8), minutes: 20, heart: 125)])
let z5 = scoreCard([session(start: shanghai(2026, 11, 10, 8), minutes: 20, heart: 175)])
check(z5.current[.power]! > z2.current[.power]!, "Z5 outranks the same Z2 minutes on 爆发, \(z5.current[.power]!) vs \(z2.current[.power]!)")
check(z2.current[.power]! == 0, "Z2 does not raise 爆发")
check(z2.current[.stamina]! > z5.current[.stamina]!, "Z2 builds 体力 and Z5 does not")

let gym = scoreCard([
    session(start: shanghai(2026, 11, 10, 8), sport: .functionalStrength, minutes: 40, heart: 110, climb: 0)
])
let flat = scoreCard([
    session(start: shanghai(2026, 11, 10, 8), minutes: 40, heart: 110, climb: 0)
])
check(gym.current[.strength]! > 0, "a strength session raises 力量")
check(flat.current[.strength]! == 0, "a flat run does not raise 力量")

let hill = scoreCard([
    session(start: shanghai(2026, 11, 10, 8), sport: .hiking, minutes: 90, heart: 120, climb: 600)
])
check(hill.current[.strength]! > flat.current[.strength]!, "climbing raises 力量 without a strength session")

var runs: [WorkoutRecord] = []
var mixed: [WorkoutRecord] = []
for index in 0..<8 {
    let day = shanghai(2026, 10, 12 + index * 3, 8)
    runs.append(session(start: day, minutes: 40, heart: 130))
    mixed.append(session(
        start: day,
        sport: index.isMultiple(of: 2) ? .outdoorRunning : .hiking,
        minutes: 40,
        heart: 130
    ))
}
let runScore = scoreCard(runs)
let mixedScore = scoreCard(mixed)
check(mixedScore.current[.variety]! > runScore.current[.variety]!, "two sports outrank one sport on the same load")

let strapless = scoreCard([
    session(start: shanghai(2026, 11, 10, 8), minutes: 30, heart: 0, cadence: 174)
])
check(strapless.current[.stamina]! == 0, "no heart rate means no aerobic load")
check(strapless.current[.technique]! > 0, "cadence still scores 技术")

func steadyWeek(_ extra: [WorkoutRecord] = []) -> [WorkoutRecord] {
    var rows = extra
    var day = shanghai(2026, 9, 14, 7)
    while day < shanghai(2026, 11, 10, 0) {
        rows.append(session(start: day, minutes: 45, heart: 130))
        day = calendar.date(byAdding: .day, value: 3, to: day)!
    }
    return rows
}
let steady = scoreCard(steadyWeek())
let spiked = scoreCard(steadyWeek([
    session(start: shanghai(2026, 11, 8, 8), minutes: 90, heart: 175),
    session(start: shanghai(2026, 11, 9, 8), minutes: 90, heart: 175),
    session(start: shanghai(2026, 11, 10, 8), minutes: 90, heart: 175)
]))
check(spiked.current[.recovery]! < steady.current[.recovery]!, "a three-day spike lowers 恢复")
check(spiked.current[.power]! > steady.current[.power]!, "the spike raises 爆发")
check(spiked.current[.stamina]! == steady.current[.stamina]!, "Z5 minutes do not change 体力")

let later = scoreCard(steadyWeek([
    session(start: shanghai(2026, 11, 12, 8), minutes: 90, heart: 175)
]))
check(later == steady, "a workout after the anchor does not move the card")

let ten = (0..<10).map { index in
    session(start: shanghai(2026, 11, 1 + index, 8), minutes: 30, heart: 130)
}
let practiced = scoreCard(ten)
let rusty = scoreCard(ten, at: shanghai(2027, 6, 1, 8))
check(practiced.current[.experience]! > scoreCard([ten[0]]).current[.experience]!, "more sessions raise 经验")
check(rusty.current[.experience]! < practiced.current[.experience]!, "a layoff fades 经验")

let recentOnly = scoreCard([session(start: shanghai(2026, 11, 10, 8), minutes: 40, heart: 140, cadence: 174)])
check(recentOnly.composite == AnalysisScore.composite(recentOnly.current), "综合分 is the weighted sum of the eight shown integers")
check(
    recentOnly.trends.allSatisfy { $0.samples.last?.score == recentOnly.current[$0.dimension] },
    "the last trend point is the current score"
)
let staminaLine = recentOnly.trends.first { $0.dimension == .stamina }!.samples.map(\.score)
check(staminaLine.first! < staminaLine.last!, "体力 is lower before the only workout")
check(
    recentOnly.current.values.allSatisfy { $0 >= 0 && $0 <= 100 },
    "every axis stays on 0…100"
)

let pair = scoreCard([
    session(start: shanghai(2026, 11, 9, 8), minutes: 60, heart: 128),
    session(start: shanghai(2026, 11, 10, 8), minutes: 60, heart: 128)
])
check(pair.current[.recovery]! == 70, "two ordinary sessions do not zero 恢复, got \(pair.current[.recovery]!)")

let earlier = (0..<4).map { index in
    session(start: shanghai(2026, 5, 1 + index * 3, 8), minutes: 45, heart: 130)
}
let comeback = scoreCard(earlier + [
    session(start: shanghai(2026, 11, 10, 8), minutes: 45, heart: 130)
])
check(comeback.current[.recovery]! == 70, "a comeback after the base has faded stays at 70, got \(comeback.current[.recovery]!)")

let recovered = scoreCard([
    session(start: shanghai(2026, 11, 10, 8), minutes: 40, heart: 140, seriesHeart: 158, recoveryHeart: 128)
])
let unrecovered = scoreCard([
    session(start: shanghai(2026, 11, 10, 8), minutes: 40, heart: 140, seriesHeart: 158, recoveryHeart: 0)
])
check(recovered.current[.recovery]! > unrecovered.current[.recovery]!, "a stored one-minute heart-rate drop raises 恢复")

let finishDrop = scoreCard([
    session(start: shanghai(2026, 11, 10, 8), minutes: 40, heart: 130, seriesHeart: 155, recoveryHeart: 140)
])
let averageOnly = scoreCard([
    session(start: shanghai(2026, 11, 10, 8), minutes: 40, heart: 155, recoveryHeart: 140)
])
let noRecoverySample = scoreCard([
    session(start: shanghai(2026, 11, 10, 8), minutes: 40, heart: 155)
])
check(
    finishDrop.current[.recovery]! != averageOnly.current[.recovery]!,
    "the one-minute drop starts from the finishing heart rate"
)
check(
    averageOnly.current[.recovery]! == noRecoverySample.current[.recovery]!,
    "the session average is not a finishing heart rate"
)

// An updated app reads the workout list it already saved. The file has no score field.
let stored = session(start: shanghai(2026, 11, 10, 8), minutes: 50, heart: 128, cadence: 172, climb: 80)
let encoder = JSONEncoder()
encoder.dateEncodingStrategy = .iso8601
let decoder = JSONDecoder()
decoder.dateDecodingStrategy = .iso8601
let archived = try! encoder.encode([stored])
let archivedText = String(data: archived, encoding: .utf8)!
check(!archivedText.contains("composite"), "a saved workout does not store the composite")
check(!archivedText.contains("体力"), "a saved workout does not store axis scores")
let restored = try! decoder.decode([WorkoutRecord].self, from: archived)
let fromDisk = scoreCard(restored)
check(fromDisk == scoreCard([stored]), "decoding the saved record reproduces the same score")
check(fromDisk.composite != 73, "an update does not keep the old sample composite")
check(fromDisk.current[.stamina]! > 0, "the saved heart rate still builds 体力")

// MARK: - Period title + Monday-first calendar

let periodCalendar = AnalysisPeriodCalendar.shanghai
check(periodCalendar.firstWeekday == 2, "analysis calendar starts on Monday")
check(
    AnalysisCalendarLayout.weekdayTitles == ["一", "二", "三", "四", "五", "六", "日"],
    "weekday header is 一 through 日"
)

// 2026-11-11 is a Wednesday in Shanghai; its Monday-start week is 11/09…11/15.
let weekDays = AnalysisCalendarLayout.weekDates(anchor: now, calendar: periodCalendar)
check(weekDays.count == 7, "week shows seven days")
let weekStartParts = periodCalendar.dateComponents([.year, .month, .day], from: weekDays[0])
let weekEndParts = periodCalendar.dateComponents([.year, .month, .day], from: weekDays[6])
check(
    weekStartParts.year == 2026 && weekStartParts.month == 11 && weekStartParts.day == 9,
    "week starts Monday 2026-11-09, got \(weekStartParts)"
)
check(
    weekEndParts.year == 2026 && weekEndParts.month == 11 && weekEndParts.day == 15,
    "week ends Sunday 2026-11-15, got \(weekEndParts)"
)
check(
    AnalysisPeriodTitle.make(window: .week, anchor: now, earliestWorkout: nil, now: now, calendar: periodCalendar)
        == "2026年11月9日 ~ 15日",
    "week title shortens the end day in the same month"
)
check(
    AnalysisPeriodTitle.make(window: .month, anchor: now, earliestWorkout: nil, now: now, calendar: periodCalendar)
        == "2026年11月",
    "month title is yyyy年M月"
)
check(
    AnalysisPeriodTitle.make(window: .year, anchor: now, earliestWorkout: nil, now: now, calendar: periodCalendar)
        == "2026年",
    "year title is yyyy年"
)
let earliest = shanghai(2024, 3, 15)
check(
    AnalysisPeriodTitle.make(window: .all, anchor: now, earliestWorkout: earliest, now: now, calendar: periodCalendar)
        == "2024年3月15日 ~ 至今",
    "total title is earliest day through 至今"
)

let monthGrid = AnalysisCalendarLayout.monthDays(anchor: now, trainingDays: [], calendar: periodCalendar)
check(monthGrid.count % 7 == 0, "month grid is weekday-aligned")
check(monthGrid.contains { $0.dayNumber == 1 && $0.inPeriod }, "month grid includes day 1")
check(
    AnalysisCalendarLayout.yearMonths(anchor: now, trainingMonths: [1, 11]).filter(\.hasTraining).map(\.month)
        == [1, 11],
    "year months mark training months only"
)

let yearCards = AnalysisYearSummaries.make(
    workouts: [
        workout(start: shanghai(2025, 6, 1, 8), meters: 10_000),
        workout(start: shanghai(2026, 1, 2, 8), meters: 5_000)
    ],
    calendar: periodCalendar
)
// 总 horizontal row: leftmost is 本年度 (newest), then older years to the right.
check(yearCards.map(\.year) == [2026, 2025], "year cards newest-first for row \(yearCards.map(\.year))")
check(yearCards[0].year == 2026, "first year card is 本年度")
check(yearCards[0].distanceMeters == 5_000, "2026 distance")
check(yearCards[1].distanceMeters == 10_000, "2025 distance")
check(yearCards[1].energyKilocalories == 120, "2025 energy from the sample workout")

// Drill-down anchors: 总 year card → 年, 年 month → 月.
let yearDrill = AnalysisPeriodAnchor.year(2025, calendar: periodCalendar)
check(
    periodCalendar.component(.year, from: yearDrill) == 2025,
    "year drill-down keeps the tapped year"
)
check(
    AnalysisPeriodTitle.make(
        window: .year,
        anchor: yearDrill,
        earliestWorkout: nil,
        now: now,
        calendar: periodCalendar
    ) == "2025年",
    "year drill-down title matches the tapped year"
)
let monthDrill = AnalysisPeriodAnchor.month(year: 2025, month: 6, calendar: periodCalendar)
check(
    periodCalendar.dateComponents([.year, .month], from: monthDrill).year == 2025
        && periodCalendar.dateComponents([.year, .month], from: monthDrill).month == 6,
    "month drill-down keeps the tapped year-month"
)
check(
    AnalysisPeriodTitle.make(
        window: .month,
        anchor: monthDrill,
        earliestWorkout: nil,
        now: now,
        calendar: periodCalendar
    ) == "2025年6月",
    "month drill-down title matches the tapped month"
)

// MARK: - Period paging (swipe + top-right control)

check(AnalysisPeriodPaging.shift(.week, by: 1) == .month, "week next is month")
check(AnalysisPeriodPaging.shift(.month, by: 1) == .year, "month next is year")
check(AnalysisPeriodPaging.shift(.year, by: 1) == .all, "year next is all")
check(AnalysisPeriodPaging.shift(.all, by: 1) == nil, "all has no next")
check(AnalysisPeriodPaging.shift(.week, by: -1) == nil, "week has no previous")
check(AnalysisPeriodPaging.shift(.all, by: -1) == .year, "all previous is year")
check(
    AnalysisPeriodPaging.shift(from: .week, translationWidth: -80) == .month,
    "swipe left advances week → month"
)
check(
    AnalysisPeriodPaging.shift(from: .month, translationWidth: 80) == .week,
    "swipe right goes month → week"
)
check(
    AnalysisPeriodPaging.shift(from: .week, translationWidth: -20) == nil,
    "short horizontal drag does not page"
)

// MARK: - Calendar swipe pages the adjacent week or month

let nextWeek = AnalysisPeriodAnchor.shift(anchor: now, window: .week, by: 1, calendar: periodCalendar)
let nextWeekParts = periodCalendar.dateComponents([.year, .month, .day], from: nextWeek!)
check(
    nextWeekParts.year == 2026 && nextWeekParts.month == 11 && nextWeekParts.day == 18,
    "week swipe forward is seven days later, got \(nextWeekParts)"
)
check(
    AnalysisPeriodTitle.make(
        window: .week,
        anchor: nextWeek!,
        earliestWorkout: nil,
        now: now,
        calendar: periodCalendar
    ) == "2026年11月16日 ~ 22日",
    "the next week title follows the shifted anchor"
)
let previousWeek = AnalysisPeriodAnchor.shift(anchor: now, window: .week, by: -1, calendar: periodCalendar)
let previousWeekParts = periodCalendar.dateComponents([.year, .month, .day], from: previousWeek!)
check(
    previousWeekParts.year == 2026 && previousWeekParts.month == 11 && previousWeekParts.day == 4,
    "week swipe back is seven days earlier, got \(previousWeekParts)"
)
let nextMonth = AnalysisPeriodAnchor.shift(anchor: now, window: .month, by: 1, calendar: periodCalendar)
let nextMonthParts = periodCalendar.dateComponents([.year, .month, .day], from: nextMonth!)
check(
    nextMonthParts.year == 2026 && nextMonthParts.month == 12 && nextMonthParts.day == 11,
    "month swipe forward keeps the day in the next month, got \(nextMonthParts)"
)
let january = shanghai(2026, 1, 11, 8, 0)
let previousMonth = AnalysisPeriodAnchor.shift(anchor: january, window: .month, by: -1, calendar: periodCalendar)
let previousMonthParts = periodCalendar.dateComponents([.year, .month, .day], from: previousMonth!)
check(
    previousMonthParts.year == 2025 && previousMonthParts.month == 12 && previousMonthParts.day == 11,
    "month swipe back crosses the year, got \(previousMonthParts)"
)
let januaryEnd = shanghai(2026, 1, 31, 8, 0)
let clampedMonth = AnalysisPeriodAnchor.shift(anchor: januaryEnd, window: .month, by: 1, calendar: periodCalendar)
let clampedMonthParts = periodCalendar.dateComponents([.year, .month, .day], from: clampedMonth!)
check(
    clampedMonthParts.year == 2026 && clampedMonthParts.month == 2 && clampedMonthParts.day == 28,
    "Jan 31 plus one month clamps to Feb 28, got \(clampedMonthParts)"
)
check(AnalysisPeriodAnchor.shift(anchor: now, window: .week, by: 0, calendar: periodCalendar) == nil, "a zero step does not move")
check(AnalysisPeriodAnchor.shift(anchor: now, window: .year, by: 1, calendar: periodCalendar) == nil, "year calendar does not page by this swipe")
check(AnalysisPeriodAnchor.shift(anchor: now, window: .all, by: -1, calendar: periodCalendar) == nil, "total calendar does not page by this swipe")
check(
    AnalysisPeriodAnchor.shift(anchor: now, window: .week, translationWidth: -80, calendar: periodCalendar) == nextWeek,
    "finger left moves to the later week"
)
check(
    AnalysisPeriodAnchor.shift(anchor: now, window: .month, translationWidth: 80, calendar: periodCalendar)
        == AnalysisPeriodAnchor.shift(anchor: now, window: .month, by: -1, calendar: periodCalendar),
    "finger right moves to the previous month"
)
check(
    AnalysisPeriodAnchor.shift(anchor: now, window: .week, translationWidth: -20, calendar: periodCalendar) == nil,
    "a short calendar drag does not change the week"
)

let picked = AnalysisPeriodAnchor.anchored(
    year: 2024,
    month: 6,
    preservingDayFrom: now,
    calendar: periodCalendar
)
let pickedParts = periodCalendar.dateComponents([.year, .month, .day], from: picked)
check(
    pickedParts.year == 2024 && pickedParts.month == 6 && pickedParts.day == 11,
    "the year-month picker keeps the day, got \(pickedParts)"
)
let clampedPick = AnalysisPeriodAnchor.anchored(
    year: 2025,
    month: 2,
    preservingDayFrom: januaryEnd,
    calendar: periodCalendar
)
let clampedPickParts = periodCalendar.dateComponents([.year, .month, .day], from: clampedPick)
check(
    clampedPickParts.year == 2025 && clampedPickParts.month == 2 && clampedPickParts.day == 28,
    "picking February clamps Jan 31 to Feb 28, got \(clampedPickParts)"
)
check(
    AnalysisPeriodAnchor.selectableYears(
        anchor: now,
        earliestWorkout: earliest,
        now: now,
        calendar: periodCalendar
    ) == 2024...2026,
    "picker years run from the earliest workout through today"
)
check(
    AnalysisPeriodAnchor.selectableYears(
        anchor: shanghai(2027, 1, 4),
        earliestWorkout: earliest,
        now: now,
        calendar: periodCalendar
    ) == 2024...2027,
    "a week already on screen stays inside the picker years"
)
check(
    AnalysisPeriodAnchor.selectableYears(
        anchor: now,
        earliestWorkout: nil,
        now: now,
        calendar: periodCalendar
    ) == 2026...2026,
    "with no workouts the picker stays on the current year"
)

check(snapshots[0].stats.count == 1, "week training count")
check(snapshots[0].stats.totalEnergyKilocalories == 120, "week energy is the one workout")
check(snapshots[1].stats.count == 2, "November training count")
check(snapshots[1].stats.totalEnergyKilocalories == 240, "November energy")
check(snapshots[2].stats.count == 3, "2026 training count")
check(snapshots[2].stats.totalEnergyKilocalories == 360, "2026 energy")
check(snapshots[3].stats.count == 4, "all-time training count")
check(snapshots[3].stats.totalEnergyKilocalories == 480, "all-time energy")
check(empty.stats.count == 0, "an empty period counts zero workouts")
check(empty.stats.totalEnergyKilocalories == 0, "an empty period has no energy")

// MARK: - Score cards follow the selected period

check(AnalysisPeriodScore.title(for: .week) == "本周", "week score section title")
check(AnalysisPeriodScore.title(for: .month) == "本月", "month score section title")
check(AnalysisPeriodScore.title(for: .year) == "本年", "year score section title")
check(AnalysisPeriodScore.title(for: .all) == "全部", "all score section title")

let weekScore = snapshots[0].score
check(weekScore.chartSamples.count == 7, "a week draws seven score bars")
let scoredDays = weekScore.chartSamples.filter { $0.score == 78 }
check(scoredDays.count == 1, "only the workout day scores in that week, got \(scoredDays.count)")
let scoredDay = periodCalendar.dateComponents([.year, .month, .day], from: scoredDays[0].date)
check(
    scoredDay.year == 2026 && scoredDay.month == 11 && scoredDay.day == 11,
    "the week bar sits on Nov 11, got \(scoredDay)"
)
let weekEnd = periodCalendar.dateComponents([.year, .month, .day], from: weekScore.window.end)
check(
    weekEnd.year == 2026 && weekEnd.month == 11 && weekEnd.day == 15,
    "week chart ends on Sunday, not the next Monday, got \(weekEnd)"
)
let monthEnd = periodCalendar.dateComponents([.month, .day], from: snapshots[1].score.window.end)
check(monthEnd.month == 11 && monthEnd.day == 30, "month chart ends on the last day, got \(monthEnd)")
let yearEnd = periodCalendar.dateComponents([.year, .month, .day], from: snapshots[2].score.window.end)
check(
    yearEnd.year == 2026 && yearEnd.month == 12 && yearEnd.day == 1,
    "year chart ends in December, got \(yearEnd)"
)
let allEnd = periodCalendar.dateComponents([.year, .month, .day], from: snapshots[3].score.window.end)
check(
    allEnd.year == 2026 && allEnd.month == 1 && allEnd.day == 1,
    "all chart ends on the latest year, got \(allEnd)"
)
let plottedWeek = AnalysisSparklineLayout.normalized(samples: weekScore.chartSamples, window: weekScore.window)
near(plottedWeek.last?.x ?? -1, 1, 0.000_001, "the last bar of the week sits on the trailing edge")
let instant = AnalysisScoreWindow(start: now, end: now)
let oneBar = AnalysisSparklineLayout.normalized(
    samples: [AnalysisScoreSample(date: now, score: 40)],
    window: instant
)
check(oneBar.count == 1, "a single instant still draws")
near(oneBar.first?.x ?? -1, 1, 0.000_001, "the only bar is the latest")
check(
    Int(snapshots[0].stats.trainingScore.rounded()) == 78,
    "the week training score stays heart rate / 180, got \(snapshots[0].stats.trainingScore)"
)
check(
    weekScore.composite != Int(snapshots[0].stats.trainingScore.rounded()),
    "the radar composite is not the training score shown beside the bars"
)
check(weekScore.composite > 0, "the week radar is the eight-axis score, got \(weekScore.composite)")
check(weekScore.current != snapshots[1].score.current, "the month radar is not the week radar")
check(
    weekScore.current.values.contains { $0 != weekScore.composite },
    "the eight axes are not one repeated training score"
)

let nextWeekAnchor = AnalysisPeriodAnchor.shift(anchor: now, window: .week, by: 1, calendar: periodCalendar)!
let nextWeekScore = AnalysisPeriodScore.card(
    workouts: workouts,
    window: .week,
    anchor: nextWeekAnchor,
    calendar: periodCalendar
)
check(nextWeekScore.composite == 0, "the next week has no workouts, so the score is 0")
check(nextWeekScore.chartSamples.allSatisfy { $0.score == 0 }, "the next week bars are empty")
check(nextWeekScore.composite != weekScore.composite, "swiping to the next week changes the score")

let monthScore = snapshots[1].score
check(monthScore.chartSamples.filter { $0.score == 78 }.count == 2, "November scores the 1st and the 11th")
let yearScore = snapshots[2].score
check(yearScore.chartSamples.filter { $0.score == 78 }.count == 2, "2026 scores January and November")
check(snapshots[3].score.chartSamples.count == 2, "总 draws one bar per year")

let easyAnchor = shanghai(2026, 11, 18, 7, 0)
let easyScore = AnalysisPeriodScore.card(
    workouts: [workout(start: easyAnchor, meters: 1_000, heart: 90)],
    window: .week,
    anchor: easyAnchor,
    calendar: periodCalendar
)
check(
    easyScore.chartSamples.contains { $0.score == 50 },
    "heart rate 90 is a training-score bar of 50, got \(easyScore.chartSamples.map(\.score))"
)
check(easyScore.composite > 0, "that week still has an eight-axis score, got \(easyScore.composite)")
check(easyScore.composite != 50, "the radar is not the heart-rate training score")

// MARK: - One workout, eight axes

let blankSession = session(start: now, minutes: 0, heart: 0, cadence: 0)
check(AnalysisScore.session(blankSession).composite == 0, "a blank outing scores 0")
check(AnalysisScore.session(blankSession).axes.count == 8, "a blank outing still has eight notes")
check(
    AnalysisScore.session(blankSession).axes.allSatisfy { !$0.note.isEmpty },
    "every axis explains a blank outing"
)

let easySession = AnalysisScore.session(session(start: now, minutes: 45, heart: 125, cadence: 172))
check(
    easySession.axes.map(\.dimension) == AnalysisScoreDimension.allCases,
    "session axes stay in radar order"
)
check(easySession.axis(.stamina)?.score == 63, "45 min Z2 is stamina 63, got \(easySession.axis(.stamina)?.score ?? -1)")
check(easySession.axis(.strength)?.score == 0, "a flat run does not score 力量")
check(easySession.axis(.power)?.score == 0, "Z2 does not score 爆发")
check(easySession.axis(.variety)?.score == 63, "aerobic plus run form is two stimuli, got \(easySession.axis(.variety)?.score ?? -1)")
check(easySession.axis(.technique)?.score == 100, "cadence 172 fills 技术")
check(easySession.axis(.experience)?.score == 63, "45 minutes is the middle of 经验")
check(easySession.axis(.will)?.score == 25, "45 easy minutes stay low on 意志, got \(easySession.axis(.will)?.score ?? -1)")
check(easySession.axis(.recovery)?.score == 92, "easy aerobic work keeps recovery high, got \(easySession.axis(.recovery)?.score ?? -1)")
check(easySession.composite == 54, "the easy run composite is 54, got \(easySession.composite)")
check(easySession.axis(.stamina)?.note.contains("Z1–Z3") == true, "体力 names the aerobic zones")
check(easySession.axis(.technique)?.note.contains("不记成 0") == true, "技术 says a missing signal is left out")

let hardSession = AnalysisScore.session(session(start: now, minutes: 20, heart: 175))
check(hardSession.axis(.stamina)?.score == 0, "Z5 does not raise this outing's 体力")
check(hardSession.axis(.power)?.score == 71, "20 min Z5 is power 71, got \(hardSession.axis(.power)?.score ?? -1)")
check(hardSession.axis(.will)?.score == 54, "a short hard outing still raises 意志, got \(hardSession.axis(.will)?.score ?? -1)")
check(hardSession.axis(.recovery)?.score == 41, "Z5 lowers 恢复, got \(hardSession.axis(.recovery)?.score ?? -1)")
check(hardSession.composite == 29, "the hard outing composite is 29, got \(hardSession.composite)")
check(hardSession.composite != easySession.composite, "easy and hard outings do not share a score")
check(hardSession.axis(.power)?.note.contains("Z4–Z5") == true, "爆发 names the hard zones")
check(hardSession.axis(.stamina)?.note.contains("Z4–Z5") == true, "体力 says the heart rate stayed anaerobic")
check(hardSession.axis(.stamina)?.note.contains("没有可用心率") != true, "Z5 heart rate is not described as missing")

let gymSession = AnalysisScore.session(
    session(start: now, sport: .functionalStrength, minutes: 40, heart: 110, climb: 0)
)
let flatSession = AnalysisScore.session(session(start: now, minutes: 40, heart: 110, climb: 0))
check(gymSession.axis(.strength)!.score > flatSession.axis(.strength)!.score, "a strength session outranks a flat run on 力量")
check(flatSession.axis(.strength)?.score == 0, "40 flat minutes do not invent climb")

let hillSession = AnalysisScore.session(
    session(start: now, sport: .hiking, minutes: 90, heart: 120, climb: 600)
)
check(hillSession.axis(.strength)!.score > flatSession.axis(.strength)!.score, "600 m of climb scores 力量")
check(hillSession.axis(.technique)?.score == 0, "a hike is not scored as run form")
check(hillSession.axis(.strength)?.note.contains("450") == true, "力量 explains the climb scale")
check(hillSession.axis(.will)?.note.contains("强度不高") == true, "a long easy hike is not called hard")

let hiitSession = AnalysisScore.session(
    session(start: now, sport: .hiit, minutes: 30, heart: 0, cadence: 0)
)
check(hiitSession.axis(.power)!.score > 0, "综合训练 still scores 爆发 without a strap")
check(hiitSession.axis(.stamina)?.score == 0, "no heart rate means no 体力")
check(hiitSession.axis(.recovery)!.score < 92, "a tagged hard session lowers 恢复")
check(hiitSession.axis(.power)?.note.contains("没有心率区间") == true, "strapless 综合训练 says zones are missing")
let aerobicHiit = AnalysisScore.session(
    session(start: now, sport: .hiit, minutes: 30, heart: 120)
)
check(aerobicHiit.axis(.stamina)!.score > 0, "Z2 综合训练 still builds 体力")
check(aerobicHiit.axis(.power)?.note.contains("Z1–Z3") == true, "爆发 says the heart rate stayed aerobic")
check(aerobicHiit.axis(.power)?.note.contains("没有心率区间") != true, "Z2 综合训练 does not claim missing zones on 爆发")
check(aerobicHiit.axis(.recovery)?.note.contains("Z1–Z3") == true, "恢复 names the aerobic zones")
check(aerobicHiit.axis(.recovery)?.note.contains("没有心率区间") != true, "Z2 综合训练 does not claim missing zones on 恢复")

let dropped = AnalysisScore.session(
    session(start: now, minutes: 40, heart: 140, seriesHeart: 150, recoveryHeart: 120)
)
let noDrop = AnalysisScore.session(
    session(start: now, minutes: 40, heart: 140, seriesHeart: 150)
)
check(dropped.axis(.recovery)!.score > noDrop.axis(.recovery)!.score, "a one-minute drop raises an easy outing's 恢复")
check(dropped.axis(.recovery)?.note.contains("下降") == true, "恢复 names the measured drop")

let noisyClimb = AnalysisScore.session(session(start: now, minutes: 30, heart: 125, climb: 12))
check(noisyClimb.axis(.strength)?.score == 0, "12 m of climb is not 力量")

let periodBefore = scoreCard([session(start: now, minutes: 45, heart: 125, cadence: 172)])
check(
    periodBefore.composite != easySession.composite,
    "the period card and this outing do not share one number"
)

UserDefaults.standard.removeObject(forKey: HeartRateZoneStore.storageKey)
let storedLTHR = zoneProfile(method: .lactateThreshold)
HeartRateZoneStore(defaults: .standard).save(storedLTHR)
let storedImpulse = AnalysisScore.impulse(of: frielTempo)
let explicitImpulse = AnalysisScore.impulse(of: frielTempo, profile: storedLTHR)
near(storedImpulse.aerobic, explicitImpulse.aerobic, 0.001, "impulse with no profile follows the stored profile")
near(storedImpulse.anaerobic, explicitImpulse.anaerobic, 0.001, "stored impulse anaerobic matches the explicit profile")
check(
    frielTempo.sessionLoad == Int((storedImpulse.aerobic + storedImpulse.anaerobic).rounded()),
    "stored session load matches stored impulse"
)
UserDefaults.standard.removeObject(forKey: HeartRateZoneStore.storageKey)

if failures.isEmpty {
    print("analysis-score-check ok")
} else {
    for failure in failures {
        print("FAIL \(failure)")
    }
    exit(1)
}
