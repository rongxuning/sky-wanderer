import Foundation

// swiftc -swift-version 5 codes/ios/Shared/Models.swift \
//   codes/ios/Shared/RouteStats.swift codes/ios/Shared/TrackReplay.swift \
//   codes/ios/track-replay-check/main.swift \
//   -o /tmp/track-replay-check && /tmp/track-replay-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func near(_ actual: Double, _ expected: Double, tolerance: Double, _ message: String) {
    check(abs(actual - expected) <= tolerance, "\(message): \(actual) !~ \(expected)")
}

func point(_ lat: Double, _ lon: Double, _ alt: Double = 0) -> GeoPoint {
    GeoPoint(latitude: lat, longitude: lon, altitude: alt)
}

/// Roughly one kilometer east of the origin at the equator.
func kmEast(_ count: Double) -> GeoPoint {
    point(0, count * (1000 / 111_320))
}

let outAndBack = [
    point(0, 0),
    kmEast(1),
    kmEast(2),
    kmEast(1),
    point(0, 0)
]
let total = RouteStats.distance(outAndBack)
check(total > 3_900, "sample track is about 4 km")

let start = TrackReplay.frame(route: outAndBack, progress: 0)
check(start.drawnRoute.isEmpty, "nothing drawn at the start")
check(start.cursor != nil, "avatar sits on the start")
check(!start.showsStart, "起 stays hidden until the avatar leaves")
check(!start.showsEnd, "终 stays hidden during playback")
check(!start.finished, "progress 0 is not finished")

let early = TrackReplay.frame(route: outAndBack, progress: 10 / total)
check(!early.showsStart, "under 20 m still hides 起")
check(early.cursor != nil, "avatar is still on the map early on")

let leftStart = TrackReplay.frame(route: outAndBack, progress: 40 / total)
check(leftStart.showsStart, "起 appears after the avatar leaves")
check(leftStart.drawnRoute.count >= 2, "route draws once the cursor has moved")
check(!leftStart.showsEnd, "终 still hidden mid-run")

let mid = TrackReplay.frame(route: outAndBack, progress: 0.5)
check(mid.drawnRoute.count >= 2, "mid playback keeps a polyline")
check(mid.cursor != nil, "avatar stays until the finish")
near(mid.traveledMeters, total * 0.5, tolerance: 2, "traveled meters follow progress")

let markers = RouteKilometers.markers(along: outAndBack)
check(markers.count >= 3, "sample has kilometer discs")
check(
    TrackReplay.revealedKilometers(markers, traveledMeters: 0).isEmpty,
    "no discs before the first kilometer"
)
check(
    TrackReplay.revealedKilometers(markers, traveledMeters: 1_000).map(\.kilometer) == [1],
    "km 1 appears at 1000 m"
)
check(
    TrackReplay.revealedKilometers(markers, traveledMeters: 2_500).map(\.kilometer) == [1, 2],
    "km 1 and 2 appear by 2500 m"
)

let done = TrackReplay.frame(route: outAndBack, progress: 1)
check(done.finished, "progress 1 finishes")
check(done.cursor == nil, "avatar leaves at the finish")
check(done.showsStart && done.showsEnd, "起 and 终 both show when finished")
check(done.drawnRoute.count == outAndBack.count, "finished frame draws the full track")
check(
    TrackReplay.revealedKilometers(markers, traveledMeters: done.traveledMeters).count == markers.count,
    "every kilometer disc is revealed at the end"
)

let prefix = TrackReplay.prefix(along: outAndBack, meters: 500)
check(prefix.count >= 2, "prefix keeps at least two points")
check(prefix.count > 10, "long chords are densified for a continuous stroke")
near(RouteStats.distance(prefix), 500, tolerance: 2, "prefix length matches the request")

let sample = TrackReplay.point(along: outAndBack, meters: 1_000)
check(sample != nil, "sample exists at 1 km")
near(sample!.point.longitude, kmEast(1).longitude, tolerance: 0.0001, "1 km sample sits on the first kilometer")

near(TrackReplay.durationSeconds(distanceMeters: 10_000), 18, tolerance: 0.01, "10 km ≈ 18 s")
near(TrackReplay.durationSeconds(distanceMeters: 1_000), 9, tolerance: 0.01, "short tracks floor at 9 s")
near(TrackReplay.durationSeconds(distanceMeters: 20_000), 20, tolerance: 0.01, "long tracks cap at 20 s")

check(TrackReplay.frame(route: [], progress: 0.5).cursor == nil, "empty route has no cursor")
check(TrackReplay.frame(route: [point(0, 0)], progress: 0).cursor != nil, "single point still shows a cursor")

var vertexMeters = [0.0]
var vertexTraveled = 0.0
for index in 1..<outAndBack.count {
    vertexTraveled += RouteStats.metersBetween(outAndBack[index - 1], outAndBack[index])
    vertexMeters.append(vertexTraveled)
}
check(TrackReveal.cut(meters: vertexMeters, limit: 0) == nil, "no stroke while the cursor is still on the start")
let firstStep = TrackReveal.cut(meters: vertexMeters, limit: 1)
check(firstStep != nil, "the stroke exists as soon as the cursor leaves the start")
check(firstStep?.included == 1, "the first step still starts on the opening vertex")
check((firstStep?.tip ?? 0) > 0 && (firstStep?.tip ?? 1) < 0.01, "the first step is a short tip, not a whole segment")

let limit = total * 0.37
let cut = TrackReveal.cut(meters: vertexMeters, limit: limit)
let cursor = TrackReplay.point(along: outAndBack, meters: limit)
check(cut != nil && cursor != nil, "mid-run stroke and cursor both exist")
if let cut, let cursor, let tip = cut.tip {
    let start = outAndBack[cut.included - 1]
    let end = outAndBack[cut.included]
    let latitude = start.latitude + (end.latitude - start.latitude) * tip
    let longitude = start.longitude + (end.longitude - start.longitude) * tip
    near(latitude, cursor.point.latitude, tolerance: 0.000_000_1, "stroke tip latitude matches the cursor")
    near(longitude, cursor.point.longitude, tolerance: 0.000_000_1, "stroke tip longitude matches the cursor")
} else {
    check(false, "mid-run cut ends on an interpolated tip")
}
check(
    TrackReveal.cut(meters: vertexMeters, limit: vertexMeters.last ?? 0) == TrackReveal.Cut(included: vertexMeters.count, tip: nil),
    "the finish includes every vertex"
)

if failures.isEmpty {
    print("track-replay-check: ok")
} else {
    print("track-replay-check: \(failures.count) failure(s)")
    failures.forEach { print(" - \($0)") }
    exit(1)
}
