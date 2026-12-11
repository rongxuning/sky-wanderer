import Foundation

// swiftc -swift-version 5 \
//   codes/ios/Shared/Models.swift \
//   codes/ios/Shared/TrainingEstimate.swift \
//   codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/SampleLibrary.swift \
//   codes/ios/Shared/WorkoutTrackStore.swift \
//   codes/ios/Shared/HeartRateZoneProfile.swift \
//   codes/ios/Shared/HeartRateZoneMath.swift \
//   codes/ios/Shared/HeartRateAnchorMath.swift \
//   codes/ios/Shared/HeartRateZoneStore.swift \
//   codes/ios/heart-rate-zone-check/main.swift \
//   -o /tmp/heart-rate-zone-check && /tmp/heart-rate-zone-check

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

var p = HeartRateZoneProfile.draft
p.max.auto = false
p.max.manual = 198
p.resting.auto = false
p.resting.manual = 54
p.lactateThreshold.auto = false
p.lactateThreshold.manual = 175

p.method = .maxHR
let maxBands = HeartRateZoneMath.bands(p)
check(maxBands.count == 5, "maxHR five bands")
check(maxBands[0].range.contains("50") || maxBands[0].lower == 198 * 0.5, "Z1 from 50%")
near(maxBands[0].lower, 99, 0.6, "50% of 198")
near(maxBands[4].lower, 178.2, 0.6, "90% of 198")

p.method = .heartRateReserve
let hrrBands = HeartRateZoneMath.bands(p)
near(hrrBands[0].lower, 54 + 0.5 * (198 - 54), 0.6, "HRR 50%")
check(hrrBands.count == 5, "HRR five")

p.method = .lactateThreshold
let friel = HeartRateZoneMath.bands(p)
check(friel.count == 7, "Friel seven")
check(
    friel.map(\.name) == ["恢复", "有氧", "节奏", "次阈", "超阈", "最大摄氧", "无氧"],
    "Friel names"
)
near(friel[1].lower, 175 * 0.85, 0.6, "Z2 85%")
near(friel[4].lower, 175 * 1.00, 0.6, "Z5a 100%")
check(HeartRateZoneMath.edwardsWeight(bandIndex: 6, method: .lactateThreshold) == 5, "Z5c weight 5")
check(HeartRateZoneMath.edwardsWeight(bandIndex: 4, method: .maxHR) == 5, "Z5 weight 5")

// MeHeartRateZonesScreen lists HeartRateZoneMath.bands(profile). With these anchors,
// switching method changes that table from 5 rows to 7 and back.
var settingsTable = p
settingsTable.method = .maxHR
check(HeartRateZoneMath.bands(settingsTable).count == 5, "settings band table is 5 rows for maxHR")
settingsTable.method = .heartRateReserve
check(HeartRateZoneMath.bands(settingsTable).count == 5, "settings band table is 5 rows for heart-rate reserve")
settingsTable.method = .lactateThreshold
check(HeartRateZoneMath.bands(settingsTable).count == 7, "settings band table is 7 rows for Friel")
settingsTable.method = .maxHR
check(HeartRateZoneMath.bands(settingsTable).count == 5, "settings band table returns to 5 rows")
check(friel[1].contains(148.75), "148.75 is Z2 exact lower")
check(!friel[1].contains(148.74), "just under Z2 stays out")
check(friel[1].range == "149–157" || friel[1].range.hasPrefix("149"), "Z2 label starts at 149 not 148")

// Detail/live heart cards read HeartRateZoneMath.bands(HeartRateZoneStore.persisted()).
let storedSuite = UserDefaults(suiteName: "sky.hr.detail-live.\(UUID().uuidString)")!
var stored = p
stored.method = .lactateThreshold
HeartRateZoneStore(defaults: storedSuite).save(stored)
let fromStore = HeartRateZoneMath.bands(HeartRateZoneStore.persisted(defaults: storedSuite))
check(fromStore.count == 7, "persisted Friel profile yields seven bands for detail/live")
check(fromStore.map(\.name) == friel.map(\.name), "detail/live band names match math bands")


// MARK: - Anchor auto-calc

let anchorNow = Date(timeIntervalSince1970: 1_800_000_000)
/// Fixture max HR for intensity-gated LTHR checks (85% = 168.3).
let anchorMaxHR = 198.0

func workout(
    id: UUID = UUID(),
    sport: SportKind = .outdoorRunning,
    minutes: Double,
    averageHeartRate: Double,
    heartRate: [SeriesPoint] = [],
    start: Date,
    thresholdPaceMarked: Bool = false
) -> WorkoutRecord {
    let moving = minutes * 60
    return WorkoutRecord(
        id: id,
        sport: sport,
        start: start,
        end: start.addingTimeInterval(moving),
        distanceMeters: 1000,
        energyKilocalories: 1,
        averageHeartRate: averageHeartRate,
        averageCadence: 0,
        elevationGainMeters: 0,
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
        trainingDurationSeconds: moving,
        thresholdPaceMarked: thresholdPaceMarked
    )
}

func computeLTHR(
    _ workouts: [WorkoutRecord],
    now: Date = anchorNow,
    maxHR: Double? = anchorMaxHR
) -> (value: Double?, candidates: [(id: UUID, contribution: Double)], note: String) {
    HeartRateAnchorMath.computeLTHR(workouts: workouts, now: now, maxHR: maxHR)
}

/// Samples every 30s from 0 through `end` at `bpm` (included in the training average).
func flatSeries(until end: Double, bpm: Double) -> [SeriesPoint] {
    var points: [SeriesPoint] = []
    var second = 0.0
    while second <= end + 0.001 {
        points.append(SeriesPoint(second: second, value: bpm))
        second += 30
    }
    return points
}

/// Easy effort, then a harder block that fills the last 20 minutes.
func splitSeries(until end: Double, early: Double, late: Double) -> [SeriesPoint] {
    let lateStart = end - 20 * 60
    var points: [SeriesPoint] = []
    var second = 0.0
    while second < lateStart - 0.001 {
        points.append(SeriesPoint(second: second, value: early))
        second += 30
    }
    second = lateStart
    while second <= end + 0.001 {
        points.append(SeriesPoint(second: second, value: late))
        second += 30
    }
    return points
}

let halfStart = anchorNow.addingTimeInterval(-86400)
let half = workout(
    sport: .outdoorRunning,
    minutes: 120,
    averageHeartRate: 175,
    heartRate: [
        SeriesPoint(second: 0, value: 175),
        SeriesPoint(second: 7200, value: 175)
    ],
    start: halfStart
)
let halfResult = computeLTHR([half], now: half.start.addingTimeInterval(86400))
near(halfResult.value ?? 0, 175 * 0.95, 0.6, "half marathon 0.95")
check(halfResult.candidates.count == 1, "half marathon is one candidate")
near(halfResult.candidates.first?.contribution ?? 0, 175 * 0.95, 0.6, "half marathon contribution is ×0.95")

let exactly50 = workout(
    minutes: 50,
    averageHeartRate: 175,
    heartRate: splitSeries(until: 50 * 60, early: 170, late: 190),
    start: anchorNow.addingTimeInterval(-3600)
)
let exactly50Result = computeLTHR([exactly50])
check(exactly50Result.candidates.count == 1, "exactly 50 minutes yields one candidate")
near(exactly50Result.value ?? 0, exactly50.resolvedAverageHeartRate * 0.95, 0.6, "exactly 50 minutes uses ×0.95")
check(
    abs((exactly50Result.candidates.first?.contribution ?? 0) - 190) > 5,
    "exactly 50 minutes does not also emit the last-20 average"
)
check(
    exactly50.resolvedAverageHeartRate >= anchorMaxHR * HeartRateAnchorMath.lthrIntensityFractionOfMax,
    "exactly 50 minute fixture clears the intensity gate"
)

let markedHalf = workout(
    minutes: 60,
    averageHeartRate: 175,
    heartRate: [SeriesPoint(second: 0, value: 175), SeriesPoint(second: 3600, value: 175)],
    start: anchorNow.addingTimeInterval(-2 * 3600),
    thresholdPaceMarked: true
)
let markedHalfResult = computeLTHR([markedHalf])
check(markedHalfResult.candidates.count == 1, "marked 60 minutes stays a half-marathon candidate")
near(
    markedHalfResult.value ?? 0,
    markedHalf.resolvedAverageHeartRate * 0.95,
    0.6,
    "marked run outside 25–50 minutes still uses ×0.95"
)

let thresholdTest = workout(
    minutes: 40,
    averageHeartRate: 140,
    heartRate: splitSeries(until: 40 * 60, early: 140, late: 180),
    start: anchorNow.addingTimeInterval(-7200)
)
let thresholdResult = computeLTHR([thresholdTest])
check(thresholdResult.candidates.count == 1, "40 minutes is the last-20 path")
near(thresholdResult.value ?? 0, 180, 0.6, "40 minutes uses the last 20 minutes")
let averageOnly = workout(
    minutes: 30,
    averageHeartRate: 170,
    start: anchorNow.addingTimeInterval(-3600)
)
near(
    computeLTHR([averageOnly]).value ?? 0,
    170,
    0.6,
    "30 minutes without a series uses the whole-session average"
)
check(
    abs((thresholdResult.value ?? 0) - thresholdTest.resolvedAverageHeartRate * 0.95) > 5,
    "40 minutes is not the half-marathon formula"
)

let pauseHoleEnd = 30.0 * 60
var pauseSeries = flatSeries(until: 570, bpm: 160)
var t = 900.0
while t <= pauseHoleEnd + 0.001 {
    pauseSeries.append(SeriesPoint(second: t, value: 180))
    t += 30
}
let pauseBeforeHole = workout(
    minutes: 30,
    averageHeartRate: 168,
    heartRate: pauseSeries,
    start: anchorNow.addingTimeInterval(-5400)
)
let pauseHoleResult = computeLTHR([pauseBeforeHole])
near(pauseHoleResult.value ?? 0, 180, 0.6, "last-20 drops a five-minute pause before the hard block")
check(
    (pauseHoleResult.value ?? 0) > 175,
    "last-20 is not diluted toward easy heart rate across the pause"
)

let tooShortForLTHR = workout(
    minutes: 24,
    averageHeartRate: 180,
    heartRate: flatSeries(until: 24 * 60, bpm: 180),
    start: anchorNow.addingTimeInterval(-3600)
)
let tooLongForLTHR = workout(
    minutes: 151,
    averageHeartRate: 170,
    heartRate: [SeriesPoint(second: 0, value: 170), SeriesPoint(second: 151 * 60, value: 170)],
    start: anchorNow.addingTimeInterval(-86400)
)
let hike = workout(
    sport: .hiking,
    minutes: 90,
    averageHeartRate: 175,
    heartRate: [SeriesPoint(second: 0, value: 175), SeriesPoint(second: 90 * 60, value: 175)],
    start: anchorNow.addingTimeInterval(-86400)
)
let excluded = computeLTHR([tooShortForLTHR, tooLongForLTHR, hike])
check(excluded.value == nil, "short, over-long, and non-running workouts are not LTHR candidates")
check(excluded.candidates.isEmpty, "excluded workouts add no LTHR candidates")

let easyLong = workout(
    id: UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!,
    minutes: 60,
    averageHeartRate: 140,
    heartRate: [SeriesPoint(second: 0, value: 140), SeriesPoint(second: 3600, value: 140)],
    start: anchorNow.addingTimeInterval(-3 * 86400)
)
let hardLong = workout(
    id: UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000002")!,
    minutes: 80,
    averageHeartRate: 180,
    heartRate: [SeriesPoint(second: 0, value: 180), SeriesPoint(second: 4800, value: 180)],
    start: anchorNow.addingTimeInterval(-2 * 86400)
)
let hardOnly = computeLTHR([easyLong, hardLong])
near(hardOnly.value ?? 0, 180 * 0.95, 0.6, "easy long runs are dropped by the intensity gate")
check(hardOnly.candidates.count == 1, "only the hard long run stays a candidate")
check(hardOnly.candidates.first?.id == hardLong.id, "hard long run id is kept")

let longA = workout(
    id: UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000003")!,
    minutes: 60,
    averageHeartRate: 172,
    heartRate: [SeriesPoint(second: 0, value: 172), SeriesPoint(second: 3600, value: 172)],
    start: anchorNow.addingTimeInterval(-3 * 86400)
)
let longB = workout(
    id: UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000004")!,
    minutes: 80,
    averageHeartRate: 180,
    heartRate: [SeriesPoint(second: 0, value: 180), SeriesPoint(second: 4800, value: 180)],
    start: anchorNow.addingTimeInterval(-2 * 86400)
)
let medianLTHR = computeLTHR([longA, longB])
near(medianLTHR.value ?? 0, (172 * 0.95 + 180 * 0.95) / 2, 0.6, "two hard long runs use the median")
check(medianLTHR.candidates.count == 2, "two hard long runs stay two candidates")

let easyOnly = computeLTHR([
    workout(
        minutes: 40,
        averageHeartRate: 140,
        heartRate: flatSeries(until: 40 * 60, bpm: 140),
        start: anchorNow.addingTimeInterval(-7200)
    ),
    workout(
        minutes: 90,
        averageHeartRate: 145,
        heartRate: [SeriesPoint(second: 0, value: 145), SeriesPoint(second: 5400, value: 145)],
        start: anchorNow.addingTimeInterval(-86400)
    )
])
check(easyOnly.value == nil, "all-easy aerobic runs do not invent an LTHR")
check(easyOnly.candidates.isEmpty, "all-easy aerobic runs add no candidates")

let markedEasy = workout(
    minutes: 40,
    averageHeartRate: 155,
    heartRate: flatSeries(until: 40 * 60, bpm: 155),
    start: anchorNow.addingTimeInterval(-3600),
    thresholdPaceMarked: true
)
let markedOverHalf = computeLTHR([half, markedEasy])
near(markedOverHalf.value ?? 0, 155, 0.6, "marked threshold test beats half-marathon heuristic")
check(markedOverHalf.candidates.count == 1, "marked path returns only the marked workout")
check(markedOverHalf.candidates.first?.id == markedEasy.id, "marked workout id is kept")

check(
    computeLTHR([half], maxHR: nil).value == nil,
    "without max HR, unmarked heuristics do not produce LTHR"
)
near(
    computeLTHR([markedEasy], maxHR: nil).value ?? 0,
    155,
    0.6,
    "marked threshold test works without max HR"
)

let staleLTHR = workout(
    minutes: 60,
    averageHeartRate: 175,
    heartRate: [SeriesPoint(second: 0, value: 175)],
    start: anchorNow.addingTimeInterval(-181 * 86400)
)
check(
    computeLTHR([staleLTHR]).value == nil,
    "LTHR window is 180 days"
)

let shortID = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000001")!
let tallID = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000002")!
let short = workout(
    id: shortID,
    minutes: 8,
    averageHeartRate: 160,
    heartRate: flatSeries(until: 8 * 60, bpm: 200),
    start: anchorNow.addingTimeInterval(-86400)
)
let tall = workout(
    id: tallID,
    minutes: 40,
    averageHeartRate: 150,
    heartRate: flatSeries(until: 40 * 60 - 30, bpm: 150) + [SeriesPoint(second: 40 * 60, value: 198)],
    start: anchorNow.addingTimeInterval(-3600)
)
let maxResult = HeartRateAnchorMath.computeMax(workouts: [short, tall], now: anchorNow)
near(maxResult.value ?? 0, 198, 0.6, "max from tall only")
check(maxResult.workoutID == tallID, "max peak workout is the 40 minute session")

let noSeries = workout(
    minutes: 40,
    averageHeartRate: 210,
    start: anchorNow.addingTimeInterval(-7200)
)
let weakPeak = workout(
    minutes: 40,
    averageHeartRate: 150,
    heartRate: flatSeries(until: 40 * 60, bpm: 154),
    start: anchorNow.addingTimeInterval(-10_000)
)
check(
    HeartRateAnchorMath.computeMax(workouts: [noSeries, weakPeak], now: anchorNow).value == nil,
    "max needs a series and a peak at least 5 bpm above the average"
)
let tooHigh = workout(
    minutes: 20,
    averageHeartRate: 140,
    heartRate: flatSeries(until: 20 * 60 - 30, bpm: 140) + [SeriesPoint(second: 20 * 60, value: 230)],
    start: anchorNow.addingTimeInterval(-3600)
)
check(
    HeartRateAnchorMath.computeMax(workouts: [tooHigh], now: anchorNow).value == nil,
    "max outside 120–220 is dropped"
)
let oldPeak = workout(
    minutes: 30,
    averageHeartRate: 140,
    heartRate: flatSeries(until: 30 * 60 - 30, bpm: 140) + [SeriesPoint(second: 30 * 60, value: 205)],
    start: anchorNow.addingTimeInterval(-366 * 86400)
)
check(
    HeartRateAnchorMath.computeMax(workouts: [oldPeak], now: anchorNow).value == nil,
    "max window is 365 days"
)

let resting = HeartRateAnchorMath.computeResting(dailyResting: [48, 54, 60, 20, 130])
near(resting.value ?? 0, 54, 0.6, "resting median drops samples outside 35–100")
check(HeartRateAnchorMath.computeResting(dailyResting: []).value == nil, "no resting samples")
check(
    HeartRateAnchorMath.computeResting(dailyResting: [34, 101]).value == nil,
    "resting samples outside 35–100 do not count"
)
let evenRest = HeartRateAnchorMath.computeResting(dailyResting: [40, 50, 60, 80])
near(evenRest.value ?? 0, 55, 0.6, "even resting sample count averages the middle pair")

let night = HeartRateAnchorMath.computeRestingFromNight(
    [40, 50, 60, 70, 80, 90, 100, 110, 120, 130]
)
near(night.value ?? 0, 49, 0.6, "night P10 is the 10th percentile")
check(
    HeartRateAnchorMath.computeRestingFromNight([10, 20, 30, 40, 50, 60, 70, 80, 90, 100]).value == nil,
    "night P10 outside 35–100 is dropped"
)
let preferDaily = HeartRateAnchorMath.resolveResting(
    dailyResting: [48, 54, 60],
    nightHeartRates: [40, 50, 60, 70, 80, 90, 100, 110, 120, 130]
)
near(preferDaily.value ?? 0, 54, 0.6, "resolveResting prefers daily median over night")
let fallToNight = HeartRateAnchorMath.resolveResting(
    dailyResting: [],
    nightHeartRates: [40, 50, 60, 70, 80, 90, 100, 110, 120, 130]
)
near(fallToNight.value ?? 0, 49, 0.6, "resolveResting falls back to night when daily is empty")
check(
    HeartRateAnchorMath.resolveResting(dailyResting: [], nightHeartRates: []).value == nil,
    "resolveResting is nil when both daily and night are empty"
)

let t0 = Date(timeIntervalSince1970: 1_700_000_000)
let t1 = t0.addingTimeInterval(3600)
let t2 = t0.addingTimeInterval(7200)
let t3 = t0.addingTimeInterval(10_800)
let overlapped = HeartRateAnchorMath.mergeTimeIntervals([
    (start: t0, end: t2),
    (start: t1, end: t3),
    (start: t0.addingTimeInterval(20_000), end: t0.addingTimeInterval(21_000))
])
check(overlapped.count == 2, "overlapping sleep intervals merge to two unions")
check(overlapped[0].start == t0 && overlapped[0].end == t3, "first union spans both overlapping windows")
check(
    HeartRateAnchorMath.mergeTimeIntervals([
        (start: t0, end: t1),
        (start: t1, end: t2)
    ]).count == 1,
    "touching sleep intervals merge"
)
check(
    HeartRateAnchorMath.instant(t1, isInside: overlapped),
    "instant inside merged sleep window"
)
check(
    !HeartRateAnchorMath.instant(t3, isInside: overlapped),
    "instant at open end of merged window is outside"
)

let at25 = workout(
    minutes: 25,
    averageHeartRate: 170,
    heartRate: flatSeries(until: 25 * 60, bpm: 170),
    start: anchorNow.addingTimeInterval(-3600)
)
near(
    computeLTHR([at25]).value ?? 0,
    170,
    0.6,
    "25 minutes uses the last 20 minutes, not ×0.95"
)
let at150 = workout(
    minutes: 150,
    averageHeartRate: 175,
    heartRate: [SeriesPoint(second: 0, value: 175), SeriesPoint(second: 150 * 60, value: 175)],
    start: anchorNow.addingTimeInterval(-86400)
)
near(
    computeLTHR([at150]).value ?? 0,
    175 * 0.95,
    0.6,
    "150 minutes still uses ×0.95"
)
let indoor = workout(
    sport: .indoorRunning,
    minutes: 60,
    averageHeartRate: 170,
    heartRate: [SeriesPoint(second: 0, value: 170), SeriesPoint(second: 3600, value: 170)],
    start: anchorNow.addingTimeInterval(-86400)
)
near(
    computeLTHR([indoor]).value ?? 0,
    170 * 0.95,
    0.6,
    "indoor running is running family"
)

let tenMinute = workout(
    minutes: 10,
    averageHeartRate: 150,
    heartRate: flatSeries(until: 10 * 60 - 30, bpm: 150) + [SeriesPoint(second: 10 * 60, value: 180)],
    start: anchorNow.addingTimeInterval(-3600)
)
near(
    HeartRateAnchorMath.computeMax(workouts: [tenMinute], now: anchorNow).value ?? 0,
    180,
    0.6,
    "10 minutes is long enough for max"
)

let bounded = HeartRateAnchorMath.constrain(resting: 100, max: 120, lthr: 170)
check(bounded.max == nil, "max must be more than resting + 20")
near(bounded.lthr ?? 0, 170, 0.6, "LTHR stays when the only max anchor is illegal")
let legal = HeartRateAnchorMath.constrain(resting: 54, max: 198, lthr: 166)
near(legal.lthr ?? 0, 166, 0.6, "LTHR inside rest+30 and max−5 stays")
check(
    HeartRateAnchorMath.constrain(resting: 54, max: 198, lthr: 80).lthr == nil,
    "LTHR below resting + 30 is dropped"
)
check(
    HeartRateAnchorMath.constrain(resting: 54, max: 198, lthr: 194).lthr == nil,
    "LTHR above max − 5 is dropped"
)

let sources = HeartRateAnchorMath.sources(
    dailyResting: [48, 54, 60],
    workouts: [half, tall, short],
    now: anchorNow
)
check(sources.restingSampleCount == 3, "resting summary counts valid daily samples")
check(sources.maxPeakWorkoutID == tallID, "sources name the max-peak workout")
check(sources.lthrCandidates.count == 1, "sources keep only intensity-qualified LTHR candidates")
check(sources.lthrCandidates.contains { $0.id == half.id }, "sources keep the half-marathon id")
check(
    !sources.lthrCandidates.contains { $0.id == tallID },
    "easy 40-minute peak workout is not an LTHR candidate"
)
let nightOnly = HeartRateAnchorMath.sources(
    dailyResting: [],
    workouts: [],
    now: anchorNow,
    nightHeartRates: [40, 50, 60, 70, 80, 90, 100, 110, 120, 130]
)
check(nightOnly.restingSampleCount == 10, "night fallback counts the heart-rate samples")
check(nightOnly.restingNote.contains("百分位"), "night fallback note names the percentile")

if let codableData = try? JSONEncoder().encode(p),
   let codableRoundTrip = try? JSONDecoder().decode(HeartRateZoneProfile.self, from: codableData) {
    check(codableRoundTrip == p, "profile codable round-trip")
} else {
    check(false, "profile codable encode/decode")
}

let storeSuiteName = "heart-rate-zone-store-check"
if let storeSuite = UserDefaults(suiteName: storeSuiteName) {
    storeSuite.removePersistentDomain(forName: storeSuiteName)
    var stored = HeartRateZoneProfile.draft
    stored.method = .heartRateReserve
    stored.max.manual = 198
    stored.resting.manual = 54
    stored.updatedAt = Date(timeIntervalSince1970: 1_000)

    let store = HeartRateZoneStore(defaults: storeSuite)
    store.save(stored)
    store.load()
    check(store.profile == stored, "store load after save")

    var newerRemote = stored
    newerRemote.method = .lactateThreshold
    newerRemote.lactateThreshold.manual = 175
    newerRemote.updatedAt = Date(timeIntervalSince1970: 2_000)
    check(store.applyRemote(newerRemote), "apply remote when newer")
    check(store.profile.method == .lactateThreshold, "remote overwrites method")
    check(store.profile.lactateThreshold.manual == 175, "remote overwrites anchor")

    var olderRemote = stored
    olderRemote.max.manual = 120
    olderRemote.updatedAt = Date(timeIntervalSince1970: 500)
    check(!store.applyRemote(olderRemote), "reject remote when older")
    check(store.profile.method == .lactateThreshold, "keep profile after stale remote")
    check(store.profile.max.manual == 198, "keep anchor after stale remote")

    let wcPayload = HeartRateZoneStore.payload(store.profile)
    let wcParsed = HeartRateZoneStore.parse(wcPayload)
    check(wcParsed == store.profile, "WC payload parse round-trip")
    check(wcPayload["sky.hrZone.profile"] is Data, "payload uses sky.hrZone.profile key")
    check(HeartRateZoneStore.persisted(defaults: storeSuite) == store.profile, "persisted reads the saved profile")
    let emptySuiteName = "heart-rate-zone-store-empty"
    if let emptySuite = UserDefaults(suiteName: emptySuiteName) {
        emptySuite.removePersistentDomain(forName: emptySuiteName)
        check(HeartRateZoneStore.persisted(defaults: emptySuite) == .draft, "persisted is draft when unset")
    } else {
        check(false, "UserDefaults suite for empty persisted profile")
    }
} else {
    check(false, "UserDefaults suite for store check")
}

if failures.isEmpty {
    print("heart-rate-zone-check ok")
} else {
    for message in failures {
        fputs("FAIL: \(message)\n", stderr)
    }
    exit(1)
}