import Foundation

// `SampleLibrary` references `MapOrigin` from `LiveSession.swift`; this check does not compile that file.
enum MapOrigin {
    static let fallback = GeoPoint(latitude: 31.240, longitude: 121.490, altitude: 12, timestamp: nil)
}

#if os(Linux)
extension Array {
    mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        guard !offsets.isEmpty else { return }
        let items = offsets.sorted().map { self[$0] }
        for index in offsets.sorted().reversed() {
            remove(at: index)
        }
        var insertIndex = destination
        for offset in offsets.sorted() where offset < destination {
            insertIndex -= 1
        }
        for (offset, item) in items.enumerated() {
            insert(contentsOf: [item], at: insertIndex + offset)
        }
    }
}
#endif

// swiftc -swift-version 5 \
//   codes/ios/Shared/Models.swift \
//   codes/ios/Shared/SampleLibrary.swift \
//   codes/ios/Shared/AccountIdentity.swift \
//   codes/ios/Shared/Database.swift \
//   codes/ios/Shared/TrainingEstimate.swift \
//   codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/GPXFile.swift \
//   codes/ios/Shared/Formatting.swift \
//   codes/ios/Shared/RouteStats.swift \
//   codes/ios/Shared/RouteGPXStore.swift \
//   codes/ios/Shared/WorkoutTrackStore.swift \
//   codes/ios/Shared/RouteTrackStore.swift \
//   codes/ios/Shared/StartGPSGate.swift \
//   codes/ios/Shared/PhoneWatchLiveSync.swift \
//   codes/ios/phone-watch-live-check/main.swift \
//   -o /tmp/phone-watch-live-check && /tmp/phone-watch-live-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func near(_ actual: Double, _ expected: Double, _ tolerance: Double, _ message: String) {
    check(abs(actual - expected) <= tolerance, "\(message): \(actual) !~ \(expected)")
}

let route = (0..<200).map { index in
    GeoPoint(
        latitude: 31.24 + Double(index) * 0.0001,
        longitude: 121.49,
        altitude: 12 + Double(index) * 0.05,
        timestamp: nil
    )
}
let marks = [
    KilometerMarker(kilometer: 1, latitude: 31.25, longitude: 121.49, altitude: 20, distanceMeters: 1000),
    KilometerMarker(kilometer: 2, latitude: 31.26, longitude: 121.49, altitude: 28, distanceMeters: 2000)
]
let snap = PhoneWatchLiveSnapshot.from(
    sport: .outdoorRunning,
    elapsed: 625,
    distanceMeters: 2_150,
    paceSecPerKm: 290,
    heartRate: 158,
    cadence: 172,
    altitudeMeters: 34,
    paused: false,
    userFix: route.last,
    courseDegrees: 42,
    accuracyMeters: 14,
    route: route,
    kilometers: marks,
    routeLimit: 80
)

check(snap.active, "active snapshot")
check(snap.sport == .outdoorRunning, "sport round-trips")
check(snap.route.count == 80, "route is compacted to the limit, got \(snap.route.count)")
check(snap.kilometers.count == 2, "kilometer marks travel with the snapshot")
near(snap.route.first?.lat ?? -1, route.first?.latitude ?? -2, 0.00001, "first route point kept")
near(snap.route.last?.lat ?? -1, route.last?.latitude ?? -2, 0.00001, "last route point kept")
near(snap.altitudeMeters, 34, 0.01, "altitude")

let payload = try! snap.dictionary()
let decoded = PhoneWatchLiveSnapshot.decode(from: payload)
check(decoded != nil, "dictionary decode")
check(decoded?.elapsed == 625, "elapsed survives the wire")
check(decoded?.kilometerMarks.count == 2, "kilometer markers decode")
check(decoded?.routePoints.count == 80, "route points decode")
near(decoded?.userFix?.latitude ?? -1, route.last?.latitude ?? -2, 0.00001, "user fix")
near(decoded?.courseDegrees ?? -1, 42, 0.001, "course survives the wire")
near(decoded?.accuracyMeters ?? -1, 14, 0.001, "accuracy survives the wire")

let idle = PhoneWatchLiveSnapshot.idle()
check(!idle.active, "idle clears the watch UI")
check(idle.route.isEmpty, "idle has no route")
check(idle.accuracyMeters == nil, "idle has no accuracy")

let short = PhoneWatchLiveSnapshot.compactRoute(Array(route.prefix(12)), limit: 80)
check(short.count == 12, "short routes are not padded")

let sensor = PhoneWatchSensorPush.Reading(
    heartRate: 162,
    steps: 840,
    energy: 48,
    power: 255,
    stride: 1.12,
    groundContactMilliseconds: 228,
    verticalOscillationMillimeters: 86
)
let sensorPayload = PhoneWatchSensorPush.message(sensor)
let sensorDecoded = PhoneWatchSensorPush.parse(sensorPayload)
check(sensorDecoded != nil, "sensor payload parses")
near(sensorDecoded?.heartRate ?? -1, 162, 0.01, "sensor heart")
near(sensorDecoded?.steps ?? -1, 840, 0.01, "sensor steps")
near(sensorDecoded?.energy ?? -1, 48, 0.01, "sensor energy")
near(sensorDecoded?.power ?? -1, 255, 0.01, "sensor power")
near(sensorDecoded?.stride ?? -1, 1.12, 0.001, "sensor stride")
near(sensorDecoded?.groundContactMilliseconds ?? -1, 228, 0.01, "sensor contact")
near(sensorDecoded?.verticalOscillationMillimeters ?? -1, 86, 0.01, "sensor oscillation")
check(sensorDecoded?.distance == nil, "sensor without distance stays nil")
var withDistance = sensor
withDistance.distance = 23
let distanceDecoded = PhoneWatchSensorPush.parse(PhoneWatchSensorPush.message(withDistance))
near(distanceDecoded?.distance ?? -1, 23, 0.01, "sensor distance")
let distanceOnly = PhoneWatchSensorPush.Reading(distance: 23)
check(!PhoneWatchSensorPush.message(distanceOnly).isEmpty, "distance alone is a sensor reading")
near(PhoneWatchSensorPush.parse(PhoneWatchSensorPush.message(distanceOnly))?.distance ?? -1, 23, 0.01, "distance-only payload")
check(PhoneWatchSensorPush.message(.init()).isEmpty, "empty sensor reading sends nothing")
check(PhoneWatchSensorPush.parse([:]) == nil, "unrelated dictionaries are ignored")
check(
    PhoneWatchSensorPush.parse(PhoneWatchGPSWarmup.statusMessage(accuracyMeters: 12, ready: true)) == nil,
    "GPS warm-up payload is not a sensor reading"
)

let withFix = PhoneWatchSensorPush.Reading(
    heartRate: 150,
    latitude: 31.24,
    longitude: 121.49,
    altitude: 12,
    horizontalAccuracy: 8,
    courseDegrees: 90,
    locationTimestamp: 1_700_000_000,
    locationTrail: [[31.239, 121.488, 11, 9, 85, 1_699_999_990]]
)
let fixEncoded = PhoneWatchSensorPush.message(withFix)
let fixDecoded = PhoneWatchSensorPush.parse(fixEncoded)
check(fixDecoded?.hasLocation == true, "location round-trip present")
near(fixDecoded?.latitude ?? -1, 31.24, 0.0001, "lat")
near(fixDecoded?.longitude ?? -1, 121.49, 0.0001, "lon")
near(fixDecoded?.horizontalAccuracy ?? -1, 8, 0.001, "acc")
near(fixDecoded?.locationTimestamp ?? -1, 1_700_000_000, 0.001, "location timestamp")
check(fixDecoded?.locationTrail?.count == 1, "location trail round-trip")
near(fixDecoded?.locationTrail?.first?[0] ?? -1, 31.239, 0.0001, "trail lat")

var withSession = PhoneWatchSensorPush.Reading(
    heartRate: 149,
    sessionActive: true,
    sessionSportRaw: SportKind.outdoorRunning.rawValue,
    sessionStartedAt: 1_765_000_000
)
let sessionDecoded = PhoneWatchSensorPush.parse(PhoneWatchSensorPush.message(withSession))
check(sessionDecoded?.sessionActive == true, "watch session stays active")
check(sessionDecoded?.sessionSportRaw == SportKind.outdoorRunning.rawValue, "watch session sport")
near(sessionDecoded?.sessionStartedAt ?? -1, 1_765_000_000, 0.001, "watch session start")
var ended = PhoneWatchSensorPush.Reading(sessionActive: false, sessionStartedAt: 1_765_000_000)
let endedDecoded = PhoneWatchSensorPush.parse(PhoneWatchSensorPush.message(ended))
check(endedDecoded?.sessionActive == false, "ended watch session is explicit")

check(WatchLocationBacklog.trailRange(count: 1, acknowledged: 0) == 0..<0, "one fix is the live point, not a trail")
check(WatchLocationBacklog.trailRange(count: 3, acknowledged: 0) == 0..<2, "trail excludes the newest fix")
check(WatchLocationBacklog.trailRange(count: 100, acknowledged: 0) == 0..<40, "trail batch is capped")
check(WatchLocationBacklog.trailRange(count: 100, acknowledged: 40) == 40..<80, "next trail starts at the ack")
check(WatchLocationBacklog.trailRange(count: 50, acknowledged: 49) == 0..<0, "nothing older than the newest remains")

check(
    WatchRemoteEndPolicy.decide(phoneJoinedLive: true, finishing: false, alreadySaved: false, explicitAbort: false) == .keep,
    "phone crash after GO keeps the watch workout"
)
check(
    WatchRemoteEndPolicy.decide(phoneJoinedLive: false, finishing: false, alreadySaved: false, explicitAbort: false) == .discard,
    "prewarm cancel discards"
)
check(
    WatchRemoteEndPolicy.decide(phoneJoinedLive: true, finishing: false, alreadySaved: false, explicitAbort: true) == .discard,
    "explicit abort discards"
)
check(
    WatchRemoteEndPolicy.decide(phoneJoinedLive: true, finishing: true, alreadySaved: false, explicitAbort: false) == .finishInProgress,
    "remote end during finish does not discard"
)
check(
    WatchRemoteEndPolicy.decide(phoneJoinedLive: true, finishing: false, alreadySaved: true, explicitAbort: true) == .finishInProgress,
    "saved primary is not discarded"
)

check(
    TrackNoise.acceptsTrackFix(
        horizontalAccuracy: 40,
        speedMetersPerSecond: -1,
        movedMeters: 0,
        isFirst: true,
        accuracyLimit: TrackNoise.maxWatchHorizontalAccuracyMeters
    ),
    "watch fix coarser than 20m still starts a track"
)
check(
    !TrackNoise.acceptsTrackFix(horizontalAccuracy: 40, speedMetersPerSecond: -1, movedMeters: 0, isFirst: true),
    "phone track still rejects a 40m fix"
)
let watchGap = TrackNoise.stepLimit(movedMeters: 50, elapsed: 10, fromWatch: true)
check(
    TrackNoise.acceptsTrackFix(
        horizontalAccuracy: 12,
        speedMetersPerSecond: -1,
        movedMeters: 50,
        isFirst: false,
        accuracyLimit: TrackNoise.maxWatchHorizontalAccuracyMeters,
        maxStep: watchGap
    ),
    "a 50m watch gap at running speed is kept"
)
check(
    !TrackNoise.acceptsTrackFix(
        horizontalAccuracy: 12,
        speedMetersPerSecond: 3,
        movedMeters: 50,
        isFirst: false,
        maxStep: TrackNoise.stepLimit(movedMeters: 50, elapsed: 10, fromWatch: false)
    ),
    "phone GPS still rejects a 50m jump"
)
check(
    !TrackNoise.acceptsTrackFix(
        horizontalAccuracy: 12,
        speedMetersPerSecond: -1,
        movedMeters: 500,
        isFirst: false,
        maxStep: TrackNoise.stepLimit(movedMeters: 500, elapsed: 10, fromWatch: true)
    ),
    "a teleport is not a watch gap"
)

let routeRequest = PhoneWatchHealthFinish.requestData(
    sport: .outdoorRunning,
    startPin: nil,
    hasRoute: false,
    saveRoute: true
)
let parsedSave = PhoneWatchHealthFinish.parseRequest(routeRequest)
check(parsedSave?.saveRoute == true, "finish request can ask the watch to save the route")
check(parsedSave?.hasRoute == false, "saving the watch route does not claim the phone has one")

let finishRequest = PhoneWatchHealthFinish.requestData(
    sport: .trailRunning,
    startPin: GeoPoint(latitude: 31.2, longitude: 121.5, altitude: 4, timestamp: nil),
    hasRoute: false
)
let parsedRequest = PhoneWatchHealthFinish.parseRequest(finishRequest)
check(parsedRequest?.sport == .trailRunning, "finish request carries the sport")
check(parsedRequest?.hasRoute == false, "finish request records a missing route")
check(parsedRequest?.saveRoute == false, "a glyph-only finish does not save the watch route")
near(parsedRequest?.startPin?.latitude ?? 0, 31.2, 0.000001, "finish request pin latitude")
let routedRequest = PhoneWatchHealthFinish.requestData(
    sport: .outdoorRunning,
    startPin: nil,
    hasRoute: true
)
check(PhoneWatchHealthFinish.parseRequest(routedRequest)?.hasRoute == true, "finish request records a route")
let legacyRequest = #"{"sky.health.finish":"1","sport":"running"}"#.data(using: .utf8) ?? Data()
let legacyParsed = PhoneWatchHealthFinish.parseRequest(legacyRequest)
check(legacyParsed?.hasRoute == true, "an older finish request without the flag still counts as a route")
check(legacyParsed?.saveRoute == false, "an older finish request does not ask the watch to save a route")
check(PhoneWatchHealthFinish.parseResult(finishRequest) == nil, "a finish request is not a result")
let finishResult = PhoneWatchHealthFinish.resultData(uuid: "ABC-1")
check(PhoneWatchHealthFinish.parseResult(finishResult) == "ABC-1", "finish result carries the Health UUID")
check(PhoneWatchHealthFinish.resultStartedAt(finishResult) == nil, "an older finish result has no watch start")
let stampedResult = PhoneWatchHealthFinish.resultData(uuid: "ABC-2", startedAt: Date(timeIntervalSince1970: 1_700_000_000))
check(PhoneWatchHealthFinish.parseResult(stampedResult) == "ABC-2", "a stamped finish result still carries the UUID")
near(PhoneWatchHealthFinish.resultStartedAt(stampedResult) ?? 0, 1_700_000_000, 0.001, "finish result carries the watch start")

let liveContext = WatchTrailReplay.merging(["live": "1"], token: "replay-a")
check(liveContext["live"] as? String == "1", "a live payload keeps its own keys")
check(liveContext[PhoneWatchHealthFinish.replayKey] as? String == "replay-a", "a live payload carries the replay token")
check(WatchTrailReplay.shouldReplay(lastToken: nil, token: "replay-a"), "the first replay token resets the ack")
check(!WatchTrailReplay.shouldReplay(lastToken: "replay-a", token: "replay-a"), "repeating the replay token does not reset the ack")
check(WatchTrailReplay.shouldReplay(lastToken: "replay-a", token: "replay-b"), "a new replay token resets the ack again")
check(WatchTrailReplay.token(from: " replay-a ") == "replay-a", "a replay token string is trimmed")
check(WatchTrailReplay.merging(["live": "1"], token: nil)["live"] as? String == "1", "a missing replay token leaves the payload alone")

let phoneStart: TimeInterval = 1_700_000_100
var latch = WatchFinishLatch()
check(latch.receive(uuid: "early", startedAt: phoneStart) == .hold, "a UUID before the waiter is held")
check(
    latch.takePending(phoneStartedAt: phoneStart, watchStartedAt: nil, now: phoneStart + 10) == "early",
    "the finish request uses the UUID that arrived first"
)
check(latch.receive(uuid: "late-old", startedAt: phoneStart - 600) == .hold, "another workout's UUID waits to be checked")
check(
    latch.takePending(phoneStartedAt: phoneStart, watchStartedAt: nil, now: phoneStart + 10) == nil,
    "a UUID from another workout is not reused"
)
latch.open(phoneStartedAt: phoneStart, watchStartedAt: phoneStart, now: phoneStart + 10)
check(latch.receive(uuid: "queued", startedAt: nil) == .hold, "a queued result without a start waits until we ask")
latch.noteSent()
check(latch.receive(uuid: "live", startedAt: nil) == .resume("live"), "a reply after the ask can omit the start")
check(latch.waiterOpen == false, "a delivered UUID closes the waiter")
check(latch.receive(uuid: "after", startedAt: phoneStart) == .hold, "a UUID after the waiter closed is not kept")
check(
    latch.takePending(phoneStartedAt: phoneStart, watchStartedAt: phoneStart, now: phoneStart + 30) == nil,
    "a late UUID is not handed to the next finish"
)
latch.open(phoneStartedAt: phoneStart, watchStartedAt: phoneStart, now: phoneStart + 40)
check(latch.receive(uuid: nil, startedAt: nil) == .resume(nil), "a timeout resumes with no UUID")
check(latch.receive(uuid: "after-timeout", startedAt: phoneStart) == .hold, "a UUID after timeout is not kept")
latch.open(phoneStartedAt: phoneStart, watchStartedAt: phoneStart, now: phoneStart + 50)
check(
    latch.receive(uuid: "after-timeout", startedAt: phoneStart) == .resume("after-timeout"),
    "the same UUID can answer the retry"
)
check(PhoneWatchHealthFinish.parseRequest(finishResult) == nil, "a finish result is not a request")
let abort = PhoneWatchHealthFinish.abortData()
check(PhoneWatchHealthFinish.isAbort(abort), "abort payload is recognized")
check(PhoneWatchHealthFinish.parseRequest(abort) == nil, "abort is not a finish request")
check(PhoneWatchHealthFinish.parseResult(abort) == nil, "abort is not a finish result")
check(!PhoneWatchHealthFinish.isAbort(finishRequest), "finish request is not an abort")
check(!PhoneWatchHealthFinish.isAbort(finishResult), "finish result is not an abort")
let aborted = PhoneWatchHealthFinish.abortedData()
check(PhoneWatchHealthFinish.isAborted(aborted), "aborted payload is recognized")
check(!PhoneWatchHealthFinish.isAbort(aborted), "aborted is not an abort request")
check(PhoneWatchHealthFinish.parseRequest(aborted) == nil, "aborted is not a finish request")
check(PhoneWatchHealthFinish.parseResult(aborted) == nil, "aborted is not a saved UUID")
check(!PhoneWatchHealthFinish.isAborted(abort), "abort request is not an aborted result")
check(!PhoneWatchHealthFinish.isAborted(finishResult), "finish result is not aborted")
let busy = PhoneWatchHealthFinish.busyData()
check(PhoneWatchHealthFinish.isBusy(busy), "busy payload is recognized")
check(!PhoneWatchHealthFinish.isAborted(busy), "busy is not an aborted result")
check(!PhoneWatchHealthFinish.isAbort(busy), "busy is not an abort request")
check(PhoneWatchHealthFinish.parseResult(busy) == nil, "busy is not a saved UUID")
check(!PhoneWatchHealthFinish.isBusy(aborted), "aborted is not busy")
check(!PhoneWatchHealthFinish.isBusy(finishResult), "finish result is not busy")

let stepPace = TrackNoise.paceSecPerKilometer(movedMeters: 12, seconds: 6)
check(stepPace != nil, "a 12 m step in 6 s is a pace")
if let stepPace {
    check(abs(stepPace - 500) < 0.01, "12 m / 6 s is 500 s/km")
}
check(TrackNoise.paceSecPerKilometer(movedMeters: 3, seconds: 10) == nil, "standing speed is not a pace")
check(TrackNoise.paceSecPerKilometer(movedMeters: 40, seconds: 90) == nil, "a long gap is not an instant pace")
check(TrackNoise.paceSecPerKilometer(movedMeters: 0, seconds: 5) == nil, "no movement is not a pace")
check(TrackNoise.paceSecPerKilometer(movedMeters: 10, seconds: 0) == nil, "zero interval is not a pace")
check(TrackNoise.paceSecPerKilometer(movedMeters: 40, seconds: 0.5) == nil, "a sprint-faster step is not a pace")
let rolling = TrackNoise.rollingPaceSecPerKilometer([
    TrackNoise.PaceSample(elapsed: 0, distanceMeters: 800),
    TrackNoise.PaceSample(elapsed: 20, distanceMeters: 826)
], now: 20)
check(rolling != nil, "20 s of distance is a live pace")
if let rolling {
    check(abs(rolling - (1000 / 1.3)) < 0.01, "26 m in 20 s is 1.3 m/s")
}
check(
    TrackNoise.rollingPaceSecPerKilometer([
        TrackNoise.PaceSample(elapsed: 10, distanceMeters: 20)
    ], now: 10) == nil,
    "one distance sample is not a pace"
)
check(
    TrackNoise.rollingPaceSecPerKilometer([
        TrackNoise.PaceSample(elapsed: 10, distanceMeters: 100),
        TrackNoise.PaceSample(elapsed: 10.5, distanceMeters: 102)
    ], now: 10.5) == nil,
    "a half-second window is not a live pace"
)
let batched = (0...20).map { second -> TrackNoise.PaceSample in
    let chunk = (second / 5) * 5
    return TrackNoise.PaceSample(elapsed: TimeInterval(second), distanceMeters: 800 + Double(chunk) * (1000 / 240))
}
let batchedPace = TrackNoise.rollingPaceSecPerKilometer(batched, now: 20)
check(batchedPace != nil, "distance reported every 5 s is a live pace")
if let batchedPace {
    check(abs(batchedPace - 240) < 0.01, "4:00/km batches stay 4:00/km")
}
check(
    TrackNoise.rollingPaceSecPerKilometer([
        TrackNoise.PaceSample(elapsed: 0, distanceMeters: 800),
        TrackNoise.PaceSample(elapsed: 10, distanceMeters: 1050),
        TrackNoise.PaceSample(elapsed: 20, distanceMeters: 1050)
    ], now: 20) == nil,
    "a delayed distance dump is not a live pace"
)
let afterDump = TrackNoise.rollingPaceSecPerKilometer([
    TrackNoise.PaceSample(elapsed: 0, distanceMeters: 800),
    TrackNoise.PaceSample(elapsed: 10, distanceMeters: 1050),
    TrackNoise.PaceSample(elapsed: 18, distanceMeters: 1060.4),
    TrackNoise.PaceSample(elapsed: 25, distanceMeters: 1060.4)
], now: 25)
check(afterDump != nil, "movement after a distance dump is a live pace")
if let afterDump {
    check(abs(afterDump - (1000 / 1.3)) < 0.01, "the dump is left out of the pace")
}
check(
    TrackNoise.rollingPaceSecPerKilometer([
        TrackNoise.PaceSample(elapsed: 0, distanceMeters: 100),
        TrackNoise.PaceSample(elapsed: 2, distanceMeters: 106),
        TrackNoise.PaceSample(elapsed: 10, distanceMeters: 106)
    ], now: 10) == nil,
    "flat seconds after one short update are not a slow pace"
)
let batchedTail = (0...19).map { second -> TrackNoise.PaceSample in
    let chunk = (second / 5) * 5
    return TrackNoise.PaceSample(elapsed: TimeInterval(second), distanceMeters: 800 + Double(chunk) * (1000 / 240))
}
let batchedTailPace = TrackNoise.rollingPaceSecPerKilometer(batchedTail, now: 19)
check(batchedTailPace != nil, "a flat tail after a distance batch is still a live pace")
if let batchedTailPace {
    check(abs(batchedTailPace - 240) < 0.01, "flat seconds after the last report stay out of the pace")
}
let slid = (0...29).map { second -> TrackNoise.PaceSample in
    let chunk = (second / 10) * 10
    return TrackNoise.PaceSample(elapsed: TimeInterval(second), distanceMeters: 800 + Double(chunk / 10) * 13)
}
let slidPace = TrackNoise.rollingPaceSecPerKilometer(slid, now: 29)
check(slidPace != nil, "a slid window between distance reports is a live pace")
if let slidPace {
    check(abs(slidPace - (1000 / 1.3)) < 0.01, "a flat sample at the window edge does not speed the pace up")
}

if failures.isEmpty {
    print("phone-watch-live-check: ok")
    exit(0)
}

print("phone-watch-live-check failed:")
for failure in failures {
    print("- \(failure)")
}
exit(1)
