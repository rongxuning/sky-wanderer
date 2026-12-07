import Foundation

// swiftc -swift-version 5 \
//   codes/ios/Shared/Models.swift \
//   codes/ios/Shared/SampleLibrary.swift \
//   codes/ios/Shared/Database.swift \
//   codes/ios/Shared/AccountIdentity.swift \
//   codes/ios/Shared/Formatting.swift \
//   codes/ios/Shared/WorkoutTrackStore.swift \
//   codes/ios/workout-overlap-check/main.swift \
//   -o /tmp/workout-overlap-check && /tmp/workout-overlap-check

enum MapOrigin {
    static let fallback = GeoPoint(latitude: 31.24, longitude: 121.49, altitude: 12, timestamp: nil)
}

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

let start = Date(timeIntervalSince1970: 1_700_000_000)

func makeWorkout(
    id: UUID = UUID(),
    sport: SportKind = .outdoorRunning,
    start: Date,
    duration: TimeInterval = 1_800,
    healthKitUUID: String? = nil
) -> WorkoutRecord {
    WorkoutRecord(
        id: id,
        sport: sport,
        start: start,
        end: start.addingTimeInterval(duration),
        distanceMeters: 5_000,
        energyKilocalories: 200,
        averageHeartRate: 150,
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
        healthKitUUID: healthKitUUID
    )
}

check(WorkoutOverlap.sameFamily(.outdoorRunning, .trailRunning), "run family matches trail")
check(!WorkoutOverlap.sameFamily(.outdoorRunning, .outdoorWalking), "run and walk stay separate")
check(!WorkoutOverlap.sameFamily(.other, .other), "other never folds against other")

let sky = makeWorkout(start: start, healthKitUUID: "SKY-1")
let twin = makeWorkout(start: start.addingTimeInterval(30), duration: 1_700, healthKitUUID: "SYS-1")
check(WorkoutOverlap.isParallel(sky, twin), "near-start overlapping runs are parallel")

let later = makeWorkout(start: start.addingTimeInterval(10 * 60), healthKitUUID: "SYS-2")
check(!WorkoutOverlap.isParallel(sky, later), "10-minute start skew is not parallel")

var rows = [sky]
var denied = WorkoutDenylist()
var database = Database()
database.rememberSkyHealthWrite("SKY-1")
WorkoutImport.merge(
    [twin, later],
    into: &rows,
    skipping: &denied,
    skyWritten: Set(database.skyWrittenHealthKitUUIDs)
)
check(rows.contains { $0.healthKitUUID == "SKY-1" }, "sky anchor stays")
check(!rows.contains { $0.healthKitUUID == "SYS-1" }, "parallel twin is not appended")
check(denied.containsHealthKitUUID("SYS-1"), "parallel twin is denylisted")
check(rows.contains { $0.healthKitUUID == "SYS-2" }, "non-overlapping import still appends")

var noAnchor = [makeWorkout(start: start, healthKitUUID: "IMP-A")]
var deniedEmpty = WorkoutDenylist()
WorkoutImport.merge(
    [makeWorkout(start: start.addingTimeInterval(20), healthKitUUID: "IMP-B")],
    into: &noAnchor,
    skipping: &deniedEmpty,
    skyWritten: []
)
check(noAnchor.count == 2, "without skyWritten anchors, overlapping imports still both stay")

// Import race: only a pending Sky-first row may be reclaimed.
let pendingID = UUID()
var pending = [makeWorkout(id: pendingID, start: start, healthKitUUID: nil)]
var deniedRace = WorkoutDenylist()
WorkoutImport.merge(
    [makeWorkout(start: start.addingTimeInterval(5), healthKitUUID: "SKY-RACE")],
    into: &pending,
    skipping: &deniedRace,
    skyWritten: [],
    pendingSkyHealthWriteIDs: [pendingID]
)
check(pending.count == 1, "race reclaim keeps one row")
check(pending.first?.id == pendingID, "race reclaim keeps the local id")
check(pending.first?.healthKitUUID == "SKY-RACE", "race reclaim stamps the Health id")

// Orphan device-only row must not swallow a Health activity.
let orphanID = UUID()
var orphan = [makeWorkout(id: orphanID, start: start, healthKitUUID: nil)]
var deniedOrphan = WorkoutDenylist()
WorkoutImport.merge(
    [makeWorkout(start: start.addingTimeInterval(5), healthKitUUID: "IMP-ORPHAN")],
    into: &orphan,
    skipping: &deniedOrphan,
    skyWritten: [],
    pendingSkyHealthWriteIDs: []
)
check(orphan.count == 2, "orphan device row does not reclaim imports")
check(orphan.contains { $0.healthKitUUID == nil }, "orphan stays without Health id")
check(orphan.contains { $0.healthKitUUID == "IMP-ORPHAN" }, "import still appends beside orphan")

check(database.isSkyHealthWrite("SKY-1"), "sky write registry hits")
check(!database.isSkyHealthWrite("SYS-1"), "foreign uuid is not sky-written")

if failures.isEmpty {
    print("ok")
} else {
    for failure in failures {
        fputs("FAIL \(failure)\n", stderr)
    }
    exit(1)
}
