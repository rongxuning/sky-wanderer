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

let overlapBuilt = WorkoutMerge.build(
    records: [a, b],
    sport: .outdoorRunning,
    forceLongGap: false,
    id: UUID(uuidString: "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD")!
)
check(overlapBuilt.blockedReason == nil, "prefix overlap can build")
if let merged = overlapBuilt.record {
    let keptStart = a.end.timeIntervalSince(b.start)
    let expected = a.distanceMeters + (b.distanceMeters - b.distanceMeters * (keptStart / b.elapsedDuration))
    check(abs(merged.distanceMeters - expected) < 1, "overlap distance uses the kept delta, got \(merged.distanceMeters) expected \(expected)")
    check(merged.lapMarks.isEmpty, "merged laps are cleared")
    check(merged.distanceProgress.map(\.second) == merged.distanceProgress.map(\.second).sorted(), "distance curve stays ordered")
    check(merged.distanceProgress.last?.value == merged.distanceMeters, "curve end matches distance")
    check(!merged.resolvedSplits.isEmpty, "splits come from the merged distance curve")
    check(merged.healthKitUUID == nil, "merged record is not one Health sample")
    check(merged.origin == .simulated, "local sources stay simulated")
    check(!SampleLibrary.isSeededWorkout(merged), "merged record is not a seeded sample")
    check(merged.mergedFromIDs == [idA, idB], "source ids are kept for audit")
}

var firstHR = record(id: idA, start: t0, end: t0.addingTimeInterval(600), distance: 2000)
firstHR.heartRate = [SeriesPoint(second: 0, value: 120), SeriesPoint(second: 600, value: 120)]
var secondAverage = record(
    id: idB,
    start: t0.addingTimeInterval(600),
    end: t0.addingTimeInterval(1200),
    distance: 2000,
    averageHeartRate: 160
)
secondAverage.heartRate = []
let mixedHR = WorkoutMerge.build(records: [firstHR, secondAverage], sport: .outdoorRunning, forceLongGap: false)
if let merged = mixedHR.record {
    let onlyFirst = TrainingEstimate.sessionLoad(
        trainingDuration: firstHR.trainingDuration,
        heartRate: firstHR.heartRate,
        averageHeartRate: firstHR.averageHeartRate,
        profile: .draft
    )
    check(merged.sessionLoad(profile: .draft) > onlyFirst, "average-only heart rate still adds load")
    check(merged.resolvedAverageHeartRate > 120 && merged.resolvedAverageHeartRate < 160, "merged average includes both segments")
}

var dense = record(id: idA, start: t0, end: t0.addingTimeInterval(600), distance: 2000)
dense.heartRate = stride(from: 0.0, through: 600.0, by: 5).map { SeriesPoint(second: $0, value: 130) }
var diluted = record(
    id: idB,
    start: t0.addingTimeInterval(600),
    end: t0.addingTimeInterval(1200),
    distance: 2000
)
diluted.heartRate = stride(from: 0.0, through: 600.0, by: 45).map { SeriesPoint(second: $0, value: 150) }
let dilutedBuild = WorkoutMerge.build(records: [dense, diluted], sport: .outdoorRunning, forceLongGap: false)
if let merged = dilutedBuild.record {
    let dilutedOnly = TrainingEstimate.sessionLoad(
        trainingDuration: diluted.trainingDuration,
        heartRate: diluted.heartRate,
        averageHeartRate: 150,
        profile: .draft
    )
    check(dilutedOnly > 0, "a diluted series counts on its own")
    check(merged.sessionLoad(profile: .draft) > dilutedOnly, "diluted zone time survives a dense neighbor")
}

var clippedPausedTail = record(
    id: idB,
    start: t0.addingTimeInterval(1200),
    end: t0.addingTimeInterval(3000),
    distance: 4000,
    pauses: [WorkoutPause(startSecond: 10, endSecond: 80)]
)
let pauseBuild = WorkoutMerge.build(records: [a, clippedPausedTail], sport: .outdoorRunning, forceLongGap: false)
if let merged = pauseBuild.record {
    let overlapPause = merged.pauseIntervals.contains { pause in
        pause.startSecond < 1800 && pause.endSecond > 1200
    }
    check(!overlapPause, "a pause inside the clipped prefix is dropped")
}

var appleA = a
appleA.origin = .apple
appleA.healthKitUUID = "HK-A"
var appleB = gapSecond
appleB.origin = .apple
appleB.healthKitUUID = "HK-B"
let appleBuild = WorkoutMerge.build(records: [appleA, appleB], sport: .outdoorRunning, forceLongGap: false)
check(appleBuild.record?.origin == .apple, "all-apple sources stay apple")

var recoveryLast = gapSecond
recoveryLast.heartRateRecovery = [SeriesPoint(second: 60, value: 110)]
recoveryLast.aerobicRecoveryHeartRate = 110
let recoveryBuild = WorkoutMerge.build(records: [gapFirst, recoveryLast], sport: .outdoorRunning, forceLongGap: false)
check(recoveryBuild.record?.heartRateRecovery == recoveryLast.heartRateRecovery, "recovery belongs to the merged end")
check(recoveryBuild.record?.aerobicRecoveryHeartRate == 110, "recovery heart rate belongs to the merged end")

var clippedEnd = record(
    id: idB,
    start: t0.addingTimeInterval(1200),
    end: t0.addingTimeInterval(2400),
    distance: 3000
)
clippedEnd.heartRateRecovery = [SeriesPoint(second: 60, value: 100)]
clippedEnd.aerobicRecoveryHeartRate = 100
var coversEnd = record(id: idC, start: t0.addingTimeInterval(2000), end: t0.addingTimeInterval(2800), distance: 2000)
let clippedRecovery = WorkoutMerge.build(records: [clippedEnd, coversEnd], sport: .outdoorRunning, forceLongGap: false)
check(clippedRecovery.record?.heartRateRecovery.isEmpty == true, "a clipped end drops recovery")
check(clippedRecovery.record?.aerobicRecoveryHeartRate == 0, "a clipped end drops recovery heart rate")

func climbRoute(start: Date, gain: Double) -> [GeoPoint] {
    (0..<12).map { index in
        GeoPoint(
            latitude: 31.24 + Double(index) * 0.0002,
            longitude: 121.49,
            altitude: 10 + gain * Double(index) / 11,
            timestamp: start.addingTimeInterval(Double(index) * 30)
        )
    }
}
var climbA = record(id: idA, start: t0, end: t0.addingTimeInterval(330), distance: 1000, route: climbRoute(start: t0, gain: 20))
var climbBStart = t0.addingTimeInterval(600)
var climbB = record(id: idB, start: climbBStart, end: climbBStart.addingTimeInterval(330), distance: 1000, route: climbRoute(start: climbBStart, gain: 30))
let climbBuild = WorkoutMerge.build(records: [climbA, climbB], sport: .outdoorRunning, forceLongGap: false)
let climbSum = RouteClimb.totals(along: climbA.route, method: RouteClimb.choose(along: climbA.route)).gain
    + RouteClimb.totals(along: climbB.route, method: RouteClimb.choose(along: climbB.route)).gain
check(abs((climbBuild.record?.elevationGainMeters ?? -1) - climbSum) < 0.5, "climb is the sum of per-segment RouteClimb")

var noAlt = record(
    id: idB,
    start: t0.addingTimeInterval(1200),
    end: t0.addingTimeInterval(3000),
    distance: 4000,
    elevationGain: 100
)
let scaledClimb = WorkoutMerge.build(records: [a, noAlt], sport: .outdoorRunning, forceLongGap: false)
let unscaled = a.elevationGainMeters + noAlt.elevationGainMeters
check((scaledClimb.record?.elevationGainMeters ?? unscaled) < unscaled, "clipped climb without altitude is scaled down")

var walk = gapSecond
walk.sport = .outdoorWalking
walk.thresholdPaceMarked = true
var markedRun = gapFirst
markedRun.thresholdPaceMarked = true
let mixedSport = WorkoutMerge.build(records: [markedRun, walk], sport: .outdoorRunning, forceLongGap: false)
check(mixedSport.record?.thresholdPaceMarked == false, "mixed sports clear the threshold mark")

let indoorA = record(id: idA, start: t0, end: t0.addingTimeInterval(600), distance: 1500, sport: .indoorRunning)
let indoorB = record(id: idB, start: t0.addingTimeInterval(700), end: t0.addingTimeInterval(1300), distance: 1500, sport: .indoorRunning)
let indoor = WorkoutMerge.build(records: [indoorA, indoorB], sport: .indoorRunning, forceLongGap: false)
check(indoor.record != nil && indoor.track.isEmpty, "trackless indoor records can merge")

let pin = GeoPoint(latitude: 31.2, longitude: 121.5, altitude: 8, timestamp: t0)
let strengthA = record(id: idA, start: t0, end: t0.addingTimeInterval(600), distance: 0, sport: .functionalStrength, route: [pin])
let strengthB = record(
    id: idB,
    start: t0.addingTimeInterval(700),
    end: t0.addingTimeInterval(1300),
    distance: 0,
    sport: .functionalStrength,
    route: [GeoPoint(latitude: 31.2, longitude: 121.5, altitude: 8, timestamp: t0.addingTimeInterval(700))]
)
let strength = WorkoutMerge.build(records: [strengthA, strengthB], sport: .functionalStrength, forceLongGap: false)
check(strength.record?.route.isEmpty == false, "a start pin survives the merge")

let noSeriesA = record(id: idA, start: t0, end: t0.addingTimeInterval(600), distance: 2000, averageHeartRate: 100)
let noSeriesB = record(id: idB, start: t0.addingTimeInterval(600), end: t0.addingTimeInterval(1200), distance: 2000, averageHeartRate: 160)
let averageOnly = WorkoutMerge.build(records: [noSeriesA, noSeriesB], sport: .outdoorRunning, forceLongGap: false)
if let merged = averageOnly.record {
    let expectedLoad = TrainingEstimate.sessionLoad(
        trainingDuration: merged.trainingDuration,
        heartRate: [],
        averageHeartRate: merged.averageHeartRate,
        profile: .draft
    )
    check(merged.heartRate.isEmpty, "average-only sources stay without a series")
    check(merged.sessionLoad(profile: .draft) == expectedLoad, "average-only load is recomputed, not summed")
}

if let merged = overlapBuilt.record {
    let score = AnalysisScore.session(merged).composite
    let sourceSum = AnalysisScore.session(a).composite + AnalysisScore.session(b).composite
    check(score > 0, "merged session score is computed")
    check(score != sourceSum, "session score is not the sum of source scores")
    check(
        merged.sessionLoad(profile: .draft) == TrainingEstimate.sessionLoad(
            trainingDuration: merged.trainingDuration,
            heartRate: merged.heartRate,
            averageHeartRate: merged.resolvedAverageHeartRate,
            profile: .draft
        ),
        "merged load uses the same profile path as the list"
    )
}

let legacy = """
{"id":"AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA","sport":"running","start":0,"end":10,"distanceMeters":1,"energyKilocalories":1,"averageHeartRate":1,"averageCadence":1,"elevationGainMeters":1,"route":[],"splits":[],"heartRate":[],"cadenceSeries":[],"paceSeries":[],"stride":[],"elevation":[],"groundContact":[],"power":[],"origin":"simulated"}
""".data(using: .utf8)!
let decodedLegacy = try? JSONDecoder().decode(WorkoutRecord.self, from: legacy)
check(decodedLegacy?.mergedFromIDs == nil, "missing mergedFromIDs decodes as nil")

var storedA = a
storedA.routeTrackFilename = WorkoutTrackStore.save(
    [GeoPoint(latitude: 31.2, longitude: 121.5, altitude: 4, timestamp: a.start)],
    workoutID: storedA.id
)
var storedB = gapSecond
storedB.routeTrackFilename = WorkoutTrackStore.save(
    [GeoPoint(latitude: 31.21, longitude: 121.5, altitude: 5, timestamp: storedB.start)],
    workoutID: storedB.id
)
storedA.healthKitUUID = "HK-MERGE-A"
storedA.origin = .apple
var database = Database()
_ = database.insertWorkout(storedA)
_ = database.insertWorkout(storedB)
if let merged = WorkoutMerge.build(records: [storedA, storedB], sport: .outdoorRunning, forceLongGap: false).record {
    let removed = database.replaceWorkouts(removing: [storedA.id, storedB.id], with: merged)
    check(database.workouts.map(\.id) == [merged.id], "replace leaves only the merged record")
    check(database.deletedWorkouts.blocks(storedA), "health source is denylisted")
    check(database.deletedWorkouts.localWorkoutIDs.contains(storedB.id), "local source is denylisted")
    check(removed.count == 2, "both sources are removed")
    check(WorkoutTrackStore.load(filename: storedA.routeTrackFilename) != nil, "source track stays until persist")
    check(WorkoutTrackStore.load(filename: storedB.routeTrackFilename) != nil, "local source track stays until persist")
}
WorkoutTrackStore.delete(workoutID: storedA.id)
WorkoutTrackStore.delete(workoutID: storedB.id)

var paused = record(
    id: idA,
    start: t0,
    end: t0.addingTimeInterval(1200),
    distance: 3000,
    pauses: [WorkoutPause(startSecond: 400, endSecond: 700)]
)
paused.trainingDurationSeconds = 900
let pausedTail = record(id: idB, start: t0.addingTimeInterval(1200), end: t0.addingTimeInterval(1800), distance: 1500)
let pausedBuild = WorkoutMerge.build(records: [paused, pausedTail], sport: .outdoorRunning, forceLongGap: false)
check(
    abs((pausedBuild.record?.trainingDurationSeconds ?? 0) - 1500) < 1,
    "a kept pause is subtracted once, got \(pausedBuild.record?.trainingDurationSeconds ?? -1)"
)

let curveLead = record(id: idC, start: t0, end: t0.addingTimeInterval(400), distance: 200)
var curved = record(
    id: idA,
    start: t0.addingTimeInterval(100),
    end: t0.addingTimeInterval(1100),
    distance: 1000,
    pauses: [WorkoutPause(startSecond: 0, endSecond: 500)]
)
curved.distanceProgress = []
curved.trainingDurationSeconds = 500
let curveBuild = WorkoutMerge.build(records: [curveLead, curved], sport: .outdoorRunning, forceLongGap: false)
check(
    abs((curveBuild.record?.distanceMeters ?? 0) - 1200) < 1,
    "a missing curve does not count distance during a leading pause, got \(curveBuild.record?.distanceMeters ?? -1)"
)

let shortRun = record(
    id: idA,
    start: t0,
    end: t0.addingTimeInterval(2400),
    distance: 5000,
    sport: .outdoorRunning
)
var longWalk = record(
    id: idB,
    start: t0.addingTimeInterval(600),
    end: t0.addingTimeInterval(4200),
    distance: 4000,
    sport: .outdoorWalking
)
let sportPreview = WorkoutMerge.preview(records: [longWalk, shortRun], forceLongGap: false)
check(sportPreview.suggestedSport == .outdoorRunning, "suggested sport uses the time that survived clipping")

var routed = gapFirst
routed.plannedRouteID = "route-1"
var free = gapSecond
free.plannedRouteID = nil
let routeBuild = WorkoutMerge.build(records: [routed, free], sport: .outdoorRunning, forceLongGap: false)
check(routeBuild.record?.plannedRouteID == nil, "a source without a planned route clears the merged route id")

var unstamped = record(
    id: idB,
    start: t0.addingTimeInterval(1200),
    end: t0.addingTimeInterval(3000),
    distance: 4000,
    route: [
        GeoPoint(latitude: 31.20, longitude: 121.50, altitude: 4, timestamp: nil),
        GeoPoint(latitude: 31.21, longitude: 121.50, altitude: 5, timestamp: nil),
        GeoPoint(latitude: 31.22, longitude: 121.50, altitude: 6, timestamp: nil)
    ]
)
let unstampedBuild = WorkoutMerge.build(records: [a, unstamped], sport: .outdoorRunning, forceLongGap: false)
check(
    unstampedBuild.track.contains { abs($0.latitude - 31.20) < 0.000_01 } == false,
    "an unstamped clipped prefix does not stay on the merged track"
)

var pausedTrack = record(
    id: idB,
    start: t0.addingTimeInterval(1200),
    end: t0.addingTimeInterval(3600),
    distance: 4000,
    pauses: [WorkoutPause(startSecond: 0, endSecond: 1800)],
    route: (0..<5).map { index in
        GeoPoint(latitude: 31.20 + Double(index) * 0.01, longitude: 121.50, altitude: 4, timestamp: nil)
    }
)
pausedTrack.distanceProgress = []
pausedTrack.trainingDurationSeconds = 600
let pausedTrackBuild = WorkoutMerge.build(records: [a, pausedTrack], sport: .outdoorRunning, forceLongGap: false)
check(
    pausedTrackBuild.track.contains { abs($0.latitude - 31.21) < 0.000_01 },
    "an unstamped point after a leading pause stays when that moving time is kept"
)

var curvePaused = record(
    id: idA,
    start: t0,
    end: t0.addingTimeInterval(2400),
    distance: 4000,
    pauses: [WorkoutPause(startSecond: 0, endSecond: 1800)],
    route: (0..<5).map { index in
        GeoPoint(latitude: 31.30 + Double(index) * 0.01, longitude: 121.50, altitude: 4, timestamp: nil)
    }
)
curvePaused.trainingDurationSeconds = 600
let curveTail = record(
    id: idB,
    start: t0.addingTimeInterval(2500),
    end: t0.addingTimeInterval(3100),
    distance: 1000
)
if let mergedPaused = WorkoutMerge.build(
    records: [curvePaused, curveTail],
    sport: .outdoorRunning,
    forceLongGap: false
).record {
    let storedStart = mergedPaused.distanceProgress.first { abs($0.second - 0) < 0.01 }?.value
    let storedEnd = mergedPaused.distanceProgress.first { abs($0.second - 1800) < 0.01 }?.value
    check(
        storedStart != nil && storedEnd != nil && abs((storedEnd ?? 0) - (storedStart ?? 1)) < 1,
        "a merged distance curve stays flat during a pause"
    )
    let cover = record(
        id: idC,
        start: mergedPaused.start.addingTimeInterval(-60),
        end: mergedPaused.start.addingTimeInterval(1800),
        distance: 200
    )
    let again = WorkoutMerge.build(records: [cover, mergedPaused], sport: .outdoorRunning, forceLongGap: false)
    check(
        again.track.contains { abs($0.latitude - 31.31) < 0.000_01 },
        "a later merge keeps unstamped points that fall after the stored pause"
    )
} else {
    check(false, "a paused record with a linear curve can merge")
}

let trailingLead = record(
    id: idB,
    start: t0,
    end: t0.addingTimeInterval(600),
    distance: 1500
)
var trailing = record(
    id: idA,
    start: t0.addingTimeInterval(700),
    end: t0.addingTimeInterval(3100),
    distance: 4000,
    pauses: [WorkoutPause(startSecond: 1800, endSecond: 2400)]
)
trailing.trainingDurationSeconds = 1800
if let mergedTrailing = WorkoutMerge.build(
    records: [trailingLead, trailing],
    sport: .outdoorRunning,
    forceLongGap: false
).record {
    check(
        abs((mergedTrailing.distanceProgress.last?.value ?? -1) - mergedTrailing.distanceMeters) < 1,
        "a trailing pause keeps the curve endpoint on the merged distance, got \(mergedTrailing.distanceProgress.last?.value ?? -1) of \(mergedTrailing.distanceMeters)"
    )
} else {
    check(false, "a trailing pause can merge")
}

var flatPause = record(
    id: idA,
    start: t0,
    end: t0.addingTimeInterval(1800),
    distance: 3000,
    pauses: [WorkoutPause(startSecond: 600, endSecond: 1200)]
)
flatPause.distanceProgress = [
    SeriesPoint(second: 0, value: 0),
    SeriesPoint(second: 600, value: 2000),
    SeriesPoint(second: 1100, value: 2000),
    SeriesPoint(second: 1300, value: 2200),
    SeriesPoint(second: 1800, value: 3000)
]
let held = WorkoutMerge.progress(flatPause, at: t0.addingTimeInterval(900))
check(abs(held - 2000) < 1, "a flat paused curve is still used after resume, got \(held)")

var clippedCurve = record(
    id: idB,
    start: t0.addingTimeInterval(1200),
    end: t0.addingTimeInterval(3600),
    distance: 4000,
    pauses: [WorkoutPause(startSecond: 0, endSecond: 600)]
)
let clippedBuild = WorkoutMerge.build(records: [a, clippedCurve], sport: .outdoorRunning, forceLongGap: false)
if let mergedClip = clippedBuild.record {
    let values = mergedClip.distanceProgress.map(\.value)
    check(values == values.sorted(), "a clipped pause curve stays on one distance scale")
    check(
        abs((mergedClip.distanceProgress.last?.value ?? -1) - mergedClip.distanceMeters) < 1,
        "a clipped pause curve still ends on the merged distance"
    )
} else {
    check(false, "a clipped record with a pause can merge")
}

var twoPauses = record(
    id: idA,
    start: t0,
    end: t0.addingTimeInterval(3000),
    distance: 6000,
    pauses: [
        WorkoutPause(startSecond: 600, endSecond: 900),
        WorkoutPause(startSecond: 1800, endSecond: 2100)
    ]
)
twoPauses.trainingDurationSeconds = 2400
let twoPauseTail = record(
    id: idB,
    start: t0.addingTimeInterval(3100),
    end: t0.addingTimeInterval(3700),
    distance: 1000
)
if let mergedPauses = WorkoutMerge.build(
    records: [twoPauses, twoPauseTail],
    sport: .outdoorRunning,
    forceLongGap: false
).record {
    let curve = mergedPauses.distanceProgress
    check(curve.map(\.second) == curve.map(\.second).sorted(), "two pauses keep the distance curve ordered")
    let firstHold = curve.first { abs($0.second - 600) < 0.01 }?.value
    let firstEnd = curve.first { abs($0.second - 900) < 0.01 }?.value
    let secondHold = curve.first { abs($0.second - 1800) < 0.01 }?.value
    let secondEnd = curve.first { abs($0.second - 2100) < 0.01 }?.value
    check(
        firstHold != nil && firstEnd != nil && abs((firstHold ?? 0) - (firstEnd ?? 1)) < 1,
        "the first pause holds its own distance"
    )
    check(
        secondHold != nil && secondEnd != nil && abs((secondHold ?? 0) - (secondEnd ?? 1)) < 1,
        "the later pause holds its own distance"
    )
    check(
        (secondHold ?? 0) > (firstEnd ?? 0) + 1,
        "the later pause does not reuse the earlier pause distance, got \(secondHold ?? -1) after \(firstEnd ?? -1)"
    )
    check(
        abs((curve.last?.value ?? -1) - mergedPauses.distanceMeters) < 1,
        "two pauses still end on the merged distance"
    )
} else {
    check(false, "a record with two pauses can merge")
}

var weatherStart = gapFirst
weatherStart.conditions = WorkoutConditions(
    temperatureCelsius: 18.7,
    relativeHumidityPercent: 71,
    weatherReady: true
)
var weatherLater = gapSecond
weatherLater.conditions = WorkoutConditions(
    temperatureCelsius: 21.4,
    relativeHumidityPercent: 55,
    weatherCode: 2,
    windSpeedKmh: 14.2,
    weatherReady: true,
    weatherExtrasReady: true
)
let weatherBuild = WorkoutMerge.build(
    records: [weatherStart, weatherLater],
    sport: .outdoorRunning,
    forceLongGap: false
)
check(weatherBuild.record?.conditions?.temperatureCelsius == 18.7, "merge keeps the start hour temperature")
check(weatherBuild.record?.conditions?.relativeHumidityPercent == 71, "merge keeps the start hour humidity")
check(weatherBuild.record?.conditions?.weatherCode == nil, "merge does not take weather code from a later segment")
check(weatherBuild.record?.conditions?.windSpeedKmh == nil, "merge does not take wind from a later segment")
check(
    weatherBuild.record?.conditions?.weatherExtrasReady == false,
    "merge leaves extras unready so the start hour can be refetched"
)

if failures.isEmpty {
    print("workout-merge-check: ok")
} else {
    for failure in failures {
        print("FAIL: \(failure)")
    }
    exit(1)
}
