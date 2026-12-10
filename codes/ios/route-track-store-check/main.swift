import Foundation

// swiftc -swift-version 5 codes/ios/Shared/Models.swift codes/ios/Shared/SampleLibrary.swift \
//   codes/ios/Shared/AccountIdentity.swift codes/ios/Shared/Database.swift \
//   codes/ios/Shared/TrainingEstimate.swift codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/GPXFile.swift \
//   codes/ios/Shared/Formatting.swift codes/ios/Shared/RouteStats.swift \
//   codes/ios/Shared/RouteGPXStore.swift \
//   codes/ios/Shared/WorkoutTrackStore.swift \
//   codes/ios/Shared/RouteTrackStore.swift \
//   codes/ios/route-track-store-check/main.swift \
//   -o /tmp/route-track-store-check && /tmp/route-track-store-check

/// SampleLibrary's preset route names this. The check does not compile LiveSession.
enum MapOrigin {
    static let fallback = GeoPoint(latitude: 31.24, longitude: 121.49, altitude: 12, timestamp: nil)
}

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func near(_ a: Double, _ b: Double, _ eps: Double, _ message: String) {
    check(abs(a - b) <= eps, message)
}

check(RouteTrackStore.summaryLimit == 64, "list summary keeps at most 64 points")
check(RouteTrackStore.folder == "route-tracks", "tracks live under route-tracks")
check(
    RouteTrackStore.filename(for: "preset-running") == "route-tracks/preset-running.json",
    "per-route track filename sanitizes the route id"
)

let short = (0..<12).map { index in
    GeoPoint(latitude: 31.2 + Double(index) * 0.001, longitude: 121.5, altitude: 10, timestamp: nil)
}
check(RouteTrackStore.summarize(short).count == 12, "short tracks are not padded or trimmed")

let long = (0..<400).map { index in
    GeoPoint(
        latitude: 31.0 + Double(index) * 0.0001,
        longitude: 121.0 + Double(index) * 0.0001,
        altitude: Double(index),
        timestamp: nil
    )
}
let summary = RouteTrackStore.summarize(long)
check(summary.count == RouteTrackStore.summaryLimit, "long tracks compress to the summary limit")
near(summary.first!.latitude, long.first!.latitude, 0.0000001, "summary keeps the start")
near(summary.last!.latitude, long.last!.latitude, 0.0000001, "summary keeps the end")

let routeID = "route-track-check-1"
RouteTrackStore.delete(routeID: routeID)

var route = SavedRoute(
    id: routeID,
    name: "长线",
    points: long,
    kind: .gpx,
    importedAt: Date(timeIntervalSince1970: 1_700_000_000)
)
check(route.listPointCount == 400, "listPointCount falls back to embedded points")
check(route.trackFilename == nil, "new routes start without a side file")

let expectedDistance = RouteStats.distance(long)
let expectedAscent = RouteStats.ascent(long)

check(RouteTrackStore.detach(&route), "detach moves a long track out of the route")
check(route.points.count == RouteTrackStore.summaryLimit, "detach leaves a list summary")
check(route.pointCount == 400, "detach keeps the full point count")
check(route.trackFilename == RouteTrackStore.filename(for: routeID), "detach writes the side file name")
near(route.trackDistanceMeters, expectedDistance, 0.01, "detach caches full-track distance")
near(route.trackAscentMeters, expectedAscent, 0.01, "detach caches full-track ascent")
check(route.listPointCount == 400, "list chrome uses the full count after detach")

let restored = RouteTrackStore.points(for: route)
check(restored.count == 400, "points(for:) reloads the full track")
near(restored[200].latitude, long[200].latitude, 0.0000001, "reloaded mid point matches")
let cachedAgain = RouteTrackStore.points(for: route)
check(cachedAgain.count == 400, "points(for:) serves a cached full track on repeat reads")
near(cachedAgain[200].latitude, long[200].latitude, 0.0000001, "cached mid point matches")

check(!RouteTrackStore.detach(&route), "second detach is a no-op when already stored")

// Short replace keeps the old side file until phone.json is saved, then deletes it.
let presetID = "preset-running-replace"
RouteTrackStore.delete(routeID: presetID)
var preset = SavedRoute(
    id: presetID,
    name: "预设跑步",
    points: long,
    kind: .presetRunning
)
check(RouteTrackStore.detach(&preset), "preset long detach writes a side file")
let previousFilename = preset.trackFilename
check(
    RouteTrackStore.load(filename: previousFilename)?.count == 400,
    "preset side file exists before replace"
)
preset.points = short
preset.trackFilename = nil
preset.pointCount = 0
preset.trackDistanceMeters = 0
preset.trackAscentMeters = 0
check(RouteTrackStore.detach(&preset), "short replace stamps inline metrics")
check(preset.trackFilename == nil, "short replace stays inline")
check(
    RouteTrackStore.load(filename: previousFilename)?.count == 400,
    "old side file stays until after phone.json save"
)
RouteTrackStore.delete(filename: previousFilename)
check(
    RouteTrackStore.load(filename: previousFilename) == nil,
    "cleanup after save removes the previous side file"
)

// Long → long overwrite must be restorable when phone.json save fails.
let overwriteID = "preset-running-overwrite"
RouteTrackStore.delete(routeID: overwriteID)
var first = SavedRoute(id: overwriteID, name: "旧预设", points: long, kind: .presetRunning)
check(RouteTrackStore.detach(&first), "first long detach writes the shared path")
let firstBackup = RouteTrackStore.load(filename: first.trackFilename)!
let secondLong = (0..<400).map { index in
    GeoPoint(
        latitude: 30.0 + Double(index) * 0.0001,
        longitude: 120.0 + Double(index) * 0.0001,
        altitude: Double(index),
        timestamp: nil
    )
}
check(RouteTrackStore.save(secondLong, routeID: overwriteID) != nil, "second long overwrites the shared path")
near(
    RouteTrackStore.load(filename: RouteTrackStore.filename(for: overwriteID))!.first!.latitude,
    30.0,
    0.0000001,
    "overwrite replaced the on-disk start"
)
check(RouteTrackStore.save(firstBackup, routeID: overwriteID) != nil, "failed-save path can restore the backup")
near(
    RouteTrackStore.load(filename: RouteTrackStore.filename(for: overwriteID))!.first!.latitude,
    long.first!.latitude,
    0.0000001,
    "restored backup matches the original track"
)
RouteTrackStore.delete(routeID: overwriteID)

var shortRoute = SavedRoute(
    id: "short-line",
    name: "短线",
    points: short,
    kind: .gpx
)
check(RouteTrackStore.detach(&shortRoute), "short detach stamps counts and metrics")
check(shortRoute.trackFilename == nil, "short tracks stay in phone.json")
check(shortRoute.points.count == 12, "short detach keeps embedded points")
check(shortRoute.pointCount == 12, "short detach stamps pointCount")
near(shortRoute.trackDistanceMeters, RouteStats.distance(short), 0.01, "short detach caches distance")

var routes = [route]
routes[0].points = long
routes[0].trackFilename = nil
routes[0].pointCount = 0
routes[0].trackDistanceMeters = 0
routes[0].trackAscentMeters = 0
RouteTrackStore.delete(routeID: routeID)
check(RouteTrackStore.migrate(&routes), "migrate detaches long embedded routes")
check(routes[0].points.count == RouteTrackStore.summaryLimit, "migrate leaves summaries in phone.json rows")
check(RouteTrackStore.points(for: routes[0]).count == 400, "migrate keeps full tracks on disk")

let oldJSON = """
{"id":"old","name":"旧路线","points":[{"latitude":31.2,"longitude":121.5,"altitude":4},{"latitude":31.21,"longitude":121.51,"altitude":5}],"kind":"gpx","creator":"阿宁"}
""".data(using: .utf8)!
let oldRoute = try! JSONDecoder().decode(SavedRoute.self, from: oldJSON)
check(oldRoute.trackFilename == nil, "old saves have no track file")
check(oldRoute.pointCount == 2, "old saves default pointCount to embedded length")
check(oldRoute.trackDistanceMeters == 0, "old saves have no cached distance yet")
check(oldRoute.trackAscentMeters == 0, "old saves have no cached ascent yet")
check(oldRoute.climbMethod == nil, "old saves have no climb method yet")
check(route.climbMethod == .step, "a smooth track keeps the 3m step")

var noisy: [GeoPoint] = []
for index in 0..<180 {
    let rise = index <= 90 ? Double(index) : Double(180 - index)
    let spike = index % 2 == 0 ? 16.0 : -16.0
    noisy.append(
        GeoPoint(
            latitude: 30.2,
            longitude: 120.0 + Double(index) * 0.00005,
            altitude: rise + spike,
            timestamp: nil
        )
    )
}
let noisyID = "route-track-noisy"
RouteTrackStore.delete(routeID: noisyID)
var noisyRoute = SavedRoute(id: noisyID, name: "毛刺", points: noisy, kind: .gpx)
check(RouteTrackStore.detach(&noisyRoute), "noisy detach caches a climb method")
check(noisyRoute.climbMethod == .smoothed, "noisy detach chooses the smoothed profile")
near(
    noisyRoute.trackAscentMeters,
    RouteStats.ascent(noisy, method: .smoothed),
    0.01,
    "list climb uses the smoothed total"
)
noisyRoute.factOverrides = RouteFactOverrides(
    totals: RouteTotalOverrides(ascentMeters: 1600)
)
noisyRoute.climbMethod = nil
noisyRoute.trackAscentMeters = 1600
check(RouteTrackStore.detach(&noisyRoute), "a published total still resolves the method")
check(noisyRoute.climbMethod == .smoothed, "published total still classifies the track")
near(noisyRoute.trackAscentMeters, 1600, 0.01, "published total stays on the list card")
noisyRoute.trackDistanceMeters = 0
noisyRoute.trackAscentMeters = 0
noisyRoute.climbMethod = nil
check(RouteTrackStore.detach(&noisyRoute), "a cleared list cache is filled again")
check(noisyRoute.trackDistanceMeters > 1, "cleared distance does not stay at 0")
check(noisyRoute.trackAscentMeters > 1, "cleared climb does not stay at 0 while an override exists")
check(!RouteTrackStore.detach(&noisyRoute), "a filled cache is not rewritten on the next launch")
RouteTrackStore.delete(routeID: noisyID)

RouteTrackStore.delete(routeID: routeID)

if failures.isEmpty {
    print("route-track-store-check: ok")
    exit(0)
}

print("route-track-store-check failed:")
for failure in failures {
    print("- \(failure)")
}
exit(1)
