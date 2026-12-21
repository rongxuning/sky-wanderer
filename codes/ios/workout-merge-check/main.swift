import Foundation

// swiftc -swift-version 5 \
//   codes/ios/Shared/Models.swift \
//   codes/ios/Shared/TrainingEstimate.swift \
//   codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/HeartRateZoneProfile.swift \
//   codes/ios/Shared/HeartRateZoneMath.swift \
//   codes/ios/Shared/HeartRateZoneStore.swift \
//   codes/ios/Shared/SampleLibrary.swift \
//   codes/ios/Shared/Database.swift \
//   codes/ios/Shared/AccountIdentity.swift \
//   codes/ios/Shared/Formatting.swift \
//   codes/ios/Shared/WorkoutTrackStore.swift \
//   codes/ios/Shared/HealthSeries.swift \
//   codes/ios/Shared/RouteStats.swift \
//   codes/ios/Shared/PaceZoneMath.swift \
//   codes/ios/Shared/RouteTrackStore.swift \
//   codes/ios/Shared/AnalysisScorePlaceholder.swift \
//   codes/ios/Shared/AnalysisScore.swift \
//   codes/ios/Shared/AnalysisPeriod.swift \
//   codes/ios/Shared/WorkoutMerge.swift \
//   codes/ios/workout-merge-check/main.swift \
//   -o /tmp/workout-merge-check && /tmp/workout-merge-check

enum MapOrigin {
    static let fallback = GeoPoint(latitude: 31.24, longitude: 121.49, altitude: 12, timestamp: nil)
}

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

let t0 = Date(timeIntervalSince1970: 1_700_000_000)
let idA = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
let idB = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!
let idC = UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")!

func record(
    id: UUID,
    start: Date,
    end: Date,
    distance: Double,
    sport: SportKind = .outdoorRunning,
    origin: WorkoutOrigin = .simulated,
    heartRate: [SeriesPoint] = [],
    averageHeartRate: Double = 140,
    cadenceSeries: [SeriesPoint] = [],
    averageCadence: Double = 170,
    pauses: [WorkoutPause] = [],
    route: [GeoPoint] = [],
    elevationGain: Double = 20,
    healthKitUUID: String? = nil
) -> WorkoutRecord {
    let span = end.timeIntervalSince(start)
    var workout = WorkoutRecord(
        id: id,
        sport: sport,
        start: start,
        end: end,
        distanceMeters: distance,
        energyKilocalories: 200,
        averageHeartRate: averageHeartRate,
        averageCadence: averageCadence,
        elevationGainMeters: elevationGain,
        route: route,
        splits: [],
        heartRate: heartRate,
        cadenceSeries: cadenceSeries,
        paceSeries: [],
        stride: [],
        elevation: [],
        groundContact: [],
        power: [],
        origin: origin,
        healthKitUUID: healthKitUUID
    )
    workout.trainingDurationSeconds = span
    workout.distanceProgress = [
        SeriesPoint(second: 0, value: 0),
        SeriesPoint(second: span, value: distance)
    ]
    workout.pauseIntervals = pauses
    workout.routePointCount = route.count
    return workout
}

let a = record(id: idA, start: t0, end: t0.addingTimeInterval(1800), distance: 5000)
let b = record(id: idB, start: t0.addingTimeInterval(1200), end: t0.addingTimeInterval(3000), distance: 4000)
let kept = WorkoutMerge.survivors(of: [b, a])
check(kept.count == 2, "prefix overlap keeps two survivors")
check(kept[1].start == a.end, "later survivor start moves to the earlier end")
check(kept[1].end == b.end, "later survivor keeps its end")
check(kept[0].end <= kept[1].start, "survivors do not overlap")

let long = record(id: idA, start: t0, end: t0.addingTimeInterval(3600), distance: 8000)
let shortInside = record(
    id: idB,
    start: t0.addingTimeInterval(600),
    end: t0.addingTimeInterval(900),
    distance: 800
)
let contained = WorkoutMerge.survivors(of: [shortInside, long])
check(contained.count == 1 && contained[0].sourceID == idA, "a contained record is dropped")

let longer = record(id: idA, start: t0, end: t0.addingTimeInterval(2400), distance: 6000)
let shorter = record(id: idB, start: t0, end: t0.addingTimeInterval(600), distance: 1000)
let sameStart = WorkoutMerge.survivors(of: [shorter, longer])
check(sameStart.count == 1 && sameStart[0].sourceID == idA, "the longer record wins a shared start")

let first = record(id: idA, start: t0, end: t0.addingTimeInterval(1800), distance: 5000)
let sliver = record(
    id: idB,
    start: t0.addingTimeInterval(1790),
    end: t0.addingTimeInterval(1810),
    distance: 0.4
)
let after = record(
    id: idC,
    start: t0.addingTimeInterval(1805),
    end: t0.addingTimeInterval(3600),
    distance: 4000
)
let sliverKept = WorkoutMerge.survivors(of: [first, sliver, after])
check(!sliverKept.contains { $0.sourceID == idB }, "a short leftover is ignored")
check(
    sliverKept.contains { $0.sourceID == idC && $0.start == after.start },
    "an ignored sliver does not occupy the next record"
)

let gapFirst = record(id: idA, start: t0, end: t0.addingTimeInterval(1800), distance: 5000)
let gapSecond = record(
    id: idB,
    start: t0.addingTimeInterval(1800 + 600),
    end: t0.addingTimeInterval(1800 + 600 + 1200),
    distance: 3000
)
let gapPreview = WorkoutMerge.preview(records: [gapFirst, gapSecond], forceLongGap: false)
check(gapPreview.blockedReason == nil, "a ten minute gap can merge")
check(
    gapPreview.pauseIntervals.contains { abs(($0.endSecond - $0.startSecond) - 600) < 0.5 },
    "the gap becomes a pause"
)

let late = record(
    id: idB,
    start: t0.addingTimeInterval(1800 + 3 * 3600),
    end: t0.addingTimeInterval(1800 + 3 * 3600 + 1200),
    distance: 3000
)
let blockedPreview = WorkoutMerge.preview(records: [gapFirst, late], forceLongGap: false)
check(blockedPreview.blockedReason != nil, "a gap over two hours is blocked")

let later = record(
    id: idC,
    start: t0.addingTimeInterval(3600 + 120),
    end: t0.addingTimeInterval(3600 + 120 + 900),
    distance: 2000
)
let containedPreview = WorkoutMerge.preview(records: [long, shortInside, later], forceLongGap: false)
let droppedPauseStart = shortInside.end.timeIntervalSince(long.start)
check(
    !containedPreview.pauseIntervals.contains { abs($0.startSecond - droppedPauseStart) < 0.5 },
    "a dropped record does not create a pause"
)

if failures.isEmpty {
    print("workout-merge-check: ok")
} else {
    for failure in failures {
        print("FAIL: \(failure)")
    }
    exit(1)
}
