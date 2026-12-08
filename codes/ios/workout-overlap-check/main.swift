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

func healthID(_ raw: String?) -> String? {
    WorkoutDenylist.healthIdentity(raw)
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

// Watch auto-detect often starts several minutes before Sky GO.
let earlyTwin = makeWorkout(
    start: start.addingTimeInterval(-8 * 60),
    duration: 2_200,
    healthKitUUID: "SYS-EARLY"
)
check(WorkoutOverlap.isParallel(sky, earlyTwin), "8-minute earlier auto-detect still parallel")

let later = makeWorkout(start: start.addingTimeInterval(10 * 60), healthKitUUID: "SYS-2")
check(!WorkoutOverlap.isParallel(sky, later), "10-minute skew with only 67% overlap is not parallel")

let contained = makeWorkout(
    start: start.addingTimeInterval(-20 * 60),
    duration: 3_000,
    healthKitUUID: "SYS-WIDE"
)
check(WorkoutOverlap.isParallel(sky, contained), "20-minute earlier twin that contains Sky is parallel")

let brief = makeWorkout(start: start, duration: 90, healthKitUUID: "BRIEF")
let briefTwin = makeWorkout(start: start.addingTimeInterval(40), duration: 95, healthKitUUID: "BRIEF-2")
check(WorkoutOverlap.isParallel(brief, briefTwin), "40s skew on a 90s run is still the same outing")
let separatedBrief = makeWorkout(start: start.addingTimeInterval(120), duration: 90, healthKitUUID: "BRIEF-SEP")
check(!WorkoutOverlap.isParallel(brief, separatedBrief), "two 90s runs two minutes apart stay separate")

let picked = HealthTwinPick.choose(twins: [
    .init(healthKitUUID: "SYS", ownedBySky: false),
    .init(healthKitUUID: "SKY-A", ownedBySky: true),
    .init(healthKitUUID: "SKY-B", ownedBySky: true)
])
check(picked.keep == "SKY-A", "unanchored absorb keeps the first Sky sample")
check(picked.deny == ["SKY-B", "SYS"], "unanchored absorb denies the extra Sky sample and the foreign one")
let foreignOnly = HealthTwinPick.choose(twins: [.init(healthKitUUID: "SYS", ownedBySky: false)])
check(foreignOnly.keep == nil, "a foreign-only window keeps the device row")
check(foreignOnly.deny == ["SYS"], "a foreign-only window is still denied")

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
check(rows.contains { healthID($0.healthKitUUID) == "sky-1" }, "sky anchor stays")
check(!rows.contains { healthID($0.healthKitUUID) == "sys-1" }, "parallel twin is not appended")
check(denied.containsHealthKitUUID("SYS-1"), "parallel twin is denylisted")
check(rows.contains { healthID($0.healthKitUUID) == "sys-2" }, "non-overlapping import still appends")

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
check(healthID(pending.first?.healthKitUUID) == "sky-race", "race reclaim stamps the Health id")

// Pending batch before attach: first Health sample is reclaimed; a second twin may
// still append until attach+fold. Simulate attach overwrite cleaning it up.
let pendingBatchID = UUID()
var pendingBatch = [makeWorkout(id: pendingBatchID, start: start, healthKitUUID: nil)]
var deniedBatch = WorkoutDenylist()
WorkoutImport.merge(
    [
        makeWorkout(start: start.addingTimeInterval(2), healthKitUUID: "SYS-BATCH"),
        makeWorkout(start: start.addingTimeInterval(40), duration: 1_700, healthKitUUID: "SKY-BATCH")
    ],
    into: &pendingBatch,
    skipping: &deniedBatch,
    skyWritten: [],
    pendingSkyHealthWriteIDs: [pendingBatchID]
)
check(pendingBatch.contains { $0.id == pendingBatchID }, "pending local id survives the batch")
check(pendingBatch.contains { healthID($0.healthKitUUID) == "sys-batch" }, "first sample reclaimed onto pending")
// Attach Sky id over the reclaimed foreign id.
if let index = pendingBatch.firstIndex(where: { $0.id == pendingBatchID }) {
    let previous = healthID(pendingBatch[index].healthKitUUID)
    let skyID = healthID("SKY-BATCH")!
    if let previous, previous != skyID {
        deniedBatch.rememberHealthKitUUID(previous)
        pendingBatch.removeAll {
            $0.id != pendingBatchID && healthID($0.healthKitUUID) == previous
        }
    }
    pendingBatch[index].healthKitUUID = skyID
    pendingBatch.removeAll {
        $0.id != pendingBatchID && healthID($0.healthKitUUID) == skyID
    }
}
// Fold local parallel non-sky rows after attach.
let skyAnchor = pendingBatch.first { $0.id == pendingBatchID }!
pendingBatch.removeAll { row in
    guard row.id != skyAnchor.id,
          let hid = healthID(row.healthKitUUID),
          healthID(skyAnchor.healthKitUUID) != hid else { return false }
    if WorkoutOverlap.isParallel(skyAnchor, row) {
        deniedBatch.rememberHealthKitUUID(hid)
        return true
    }
    return false
}
check(pendingBatch.count == 1, "attach+fold leaves one pending-batch row")
check(healthID(pendingBatch.first?.healthKitUUID) == "sky-batch", "pending batch ends on Sky id")
check(deniedBatch.containsHealthKitUUID("SYS-BATCH"), "foreign reclaim id denylisted on attach")

// Attach overwrite: foreign reclaim then Sky attach must denylist the foreign UUID.
let attachID = UUID()
var attachRows = [makeWorkout(id: attachID, start: start, healthKitUUID: nil)]
var attachDenied = WorkoutDenylist()
WorkoutImport.merge(
    [makeWorkout(start: start.addingTimeInterval(5), healthKitUUID: "SYS-ATTACH")],
    into: &attachRows,
    skipping: &attachDenied,
    skyWritten: [],
    pendingSkyHealthWriteIDs: [attachID]
)
check(healthID(attachRows.first?.healthKitUUID) == "sys-attach", "pending reclaim stamped foreign id")
if let index = attachRows.firstIndex(where: { $0.id == attachID }) {
    let previous = healthID(attachRows[index].healthKitUUID)
    let skyID = healthID("SKY-ATTACH")!
    if let previous, previous != skyID {
        attachDenied.rememberHealthKitUUID(previous)
    }
    attachRows[index].healthKitUUID = skyID
}
var afterAttach = attachRows
WorkoutImport.merge(
    [makeWorkout(start: start.addingTimeInterval(5), healthKitUUID: "SYS-ATTACH")],
    into: &afterAttach,
    skipping: &attachDenied,
    skyWritten: ["SKY-ATTACH"]
)
check(afterAttach.count == 1, "attach overwrite leaves one row")
check(healthID(afterAttach.first?.healthKitUUID) == "sky-attach", "attach keeps Sky id")
check(attachDenied.containsHealthKitUUID("SYS-ATTACH"), "overwritten foreign id stays denylisted")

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
check(orphan.contains { healthID($0.healthKitUUID) == "imp-orphan" }, "import still appends beside orphan")

check(database.isSkyHealthWrite("SKY-1"), "sky write registry hits")
check(database.isSkyHealthWrite("sky-1"), "sky write registry is case-insensitive")
check(!database.isSkyHealthWrite("SYS-1"), "foreign uuid is not sky-written")
check(healthID("AbC") == "abc", "health identity lowercases")

// Fold must never denylist another Sky-written UUID that sits in the parallel window.
database.rememberSkyHealthWrite("SKY-OTHER")
var foldDeny = Set(["sys-fold", "sky-other"].compactMap { healthID($0) })
foldDeny = Set(foldDeny.filter { !database.isSkyHealthWrite($0) })
check(foldDeny == Set(["sys-fold"]), "fold keeps only non-Sky UUIDs")
check(!foldDeny.contains("sky-other"), "fold does not denylist another Sky write")

if failures.isEmpty {
    print("ok")
} else {
    for failure in failures {
        fputs("FAIL \(failure)\n", stderr)
    }
    exit(1)
}
