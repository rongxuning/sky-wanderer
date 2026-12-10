import Foundation

// swiftc -swift-version 5 codes/ios/Shared/Models.swift codes/ios/Shared/SampleLibrary.swift \
//   codes/ios/Shared/AccountIdentity.swift codes/ios/Shared/Database.swift \
//   codes/ios/Shared/TrainingEstimate.swift codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/HeartRateZoneProfile.swift \
//   codes/ios/Shared/HeartRateZoneMath.swift \
//   codes/ios/Shared/HeartRateZoneStore.swift \
//   codes/ios/Shared/GPXFile.swift \
//   codes/ios/Shared/Formatting.swift codes/ios/Shared/RouteStats.swift \
//   codes/ios/Shared/RouteGPXStore.swift \
//   codes/ios/Shared/WorkoutTrackStore.swift \
//   codes/ios/Shared/RouteTrackStore.swift \
//   codes/ios/Shared/RouteBandFit.swift \
//   codes/ios/route-checkpoint-check/main.swift \
//   -o /tmp/route-checkpoint-check && /tmp/route-checkpoint-check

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

func near(_ actual: Double, _ expected: Double, _ tolerance: Double, _ message: String) {
    check(abs(actual - expected) <= tolerance, "\(message): \(actual) !~ \(expected)")
}

func point(_ latitude: Double, _ longitude: Double, _ altitude: Double) -> GeoPoint {
    GeoPoint(latitude: latitude, longitude: longitude, altitude: altitude, timestamp: nil)
}

func parse(_ xml: String) -> [GPXTrack] {
    GPXFile.parse(Data(xml.utf8))
}

let oldJSON = """
{"id":"old","name":"旧路线","points":[{"latitude":31.2,"longitude":121.5,"altitude":4}],"kind":"gpx","creator":"阿宁"}
""".data(using: .utf8)!
let oldRoute = try! JSONDecoder().decode(SavedRoute.self, from: oldJSON)
check(oldRoute.id == "old", "old id")
check(oldRoute.name == "旧路线", "old name")
check(oldRoute.points.count == 1, "old points")
check(oldRoute.kind == .gpx, "old kind")
check(oldRoute.creator == "阿宁", "old creator")
check(oldRoute.waypoints.isEmpty, "old waypoints default to empty")
check(oldRoute.gpxFilename == nil, "old file reference defaults to nil")
check(oldRoute.importedAt == nil, "old import time stays nil")
check(oldRoute.startRegion == nil, "old saves have no start region yet")
check(oldRoute.favoritedAt == nil, "old saves are not favorited")
check(oldRoute.isFavorite == false, "old saves report not favorite")
check(oldRoute.trackFilename == nil, "old saves have no route track file")
check(oldRoute.pointCount == oldRoute.points.count, "old saves default pointCount to embedded length")
check(oldRoute.trackDistanceMeters == 0, "old saves have no cached track distance")
check(oldRoute.trackAscentMeters == 0, "old saves have no cached track ascent")
check(oldRoute.climbMethod == nil, "old saves have no climb method")

check(
    RouteStartRegionText.label(province: "浙江省", city: "杭州市") == "浙江省杭州市",
    "province and city join"
)
check(
    RouteStartRegionText.label(province: "上海市", city: "上海市") == "上海市",
    "municipality does not repeat"
)
check(
    RouteStartRegionText.label(province: "上海市", city: "浦东新区") == "上海市",
    "municipality drops the district"
)
check(
    RouteStartRegionText.label(province: "上海", city: "黄浦区") == "上海市",
    "short municipality name gains 市"
)
check(
    RouteStartRegionText.label(province: "浙江省", city: nil) == "浙江省",
    "province alone is enough"
)
check(
    RouteStartRegionText.label(province: nil, city: "杭州市") == "杭州市",
    "city alone is enough"
)
check(
    RouteStartRegionText.label(province: "  ", city: nil) == nil,
    "blank province is empty"
)

let regionJSON = """
{"id":"r1","name":"线","points":[{"latitude":30.2,"longitude":120.1,"altitude":4}],"kind":"gpx","creator":"阿宁","startRegion":{"province":"浙江省","city":"杭州市"}}
""".data(using: .utf8)!
let regionRoute = try! JSONDecoder().decode(SavedRoute.self, from: regionJSON)
check(regionRoute.startRegion?.label == "浙江省杭州市", "start region round-trips on decode")
let regionAgain = try! JSONDecoder().decode(
    SavedRoute.self,
    from: JSONEncoder().encode(regionRoute)
)
check(regionAgain.startRegion?.province == "浙江省", "start region province encodes")
check(regionAgain.startRegion?.city == "杭州市", "start region city encodes")
check(oldRoute.cutoffResolved == false, "old route has not read a cutoff")
check(oldRoute.factOverrides == nil, "old save has no fact overrides")

let favoritedAt = Date(timeIntervalSince1970: 1_700_400_000)
let favoriteRoute = SavedRoute(
    id: "fav",
    name: "收藏线",
    points: [point(30.2, 120.1, 4)],
    kind: .gpx,
    creator: "阿宁",
    favoritedAt: favoritedAt
)
let favoriteEncoded = try! JSONEncoder().encode(favoriteRoute)
let favoriteDecoded = try! JSONDecoder().decode(SavedRoute.self, from: favoriteEncoded)
check(favoriteDecoded.isFavorite, "favorited route round-trips as favorite")
check(
    abs((favoriteDecoded.favoritedAt ?? .distantPast).timeIntervalSince1970 - favoritedAt.timeIntervalSince1970) < 0.001,
    "favoritedAt round-trips"
)

let legacyPoint = try! JSONDecoder().decode(
    RouteWaypoint.self,
    from: Data("{\"name\":\"CP1\",\"latitude\":1,\"longitude\":2}".utf8)
)
check(legacyPoint.name == "CP1", "old waypoint name")
check(legacyPoint.elevation == nil, "old waypoint elevation stays nil")
check(legacyPoint.cutoff == nil, "old waypoint cutoff stays nil")

let round = SavedRoute(
    id: "new",
    name: "新",
    points: [point(1, 2, 3), point(1.01, 2, 4)],
    kind: .gpx,
    creator: "人",
    waypoints: [RouteWaypoint(name: "CP1", latitude: 1, longitude: 2, elevation: 9)],
    gpxFilename: "gpx/new.gpx"
)
let roundAgain = try! JSONDecoder().decode(SavedRoute.self, from: JSONEncoder().encode(round))
check(roundAgain.waypoints.count == 1, "round trip keeps a waypoint")
check(roundAgain.waypoints.first?.name == "CP1", "round trip name")
check(roundAgain.waypoints.first?.latitude == 1, "round trip latitude")
check(roundAgain.waypoints.first?.longitude == 2, "round trip longitude")
check(roundAgain.waypoints.first?.elevation == 9, "round trip elevation")
check(roundAgain.gpxFilename == "gpx/new.gpx", "round trip file name")
check(roundAgain.points.count == 2, "round trip points")
check(roundAgain.waypoints.first?.cutoff == nil, "round trip without a cutoff stays nil")
check(roundAgain.cutoffResolved == false, "round trip defaults cutoff unresolved")

let timed = SavedRoute(
    id: "timed",
    name: "时",
    points: [point(1, 2, 3)],
    kind: .gpx,
    waypoints: [RouteWaypoint(name: "CP1", latitude: 1, longitude: 2, elevation: 9, cutoff: "08:30")],
    cutoffResolved: true
)
let timedAgain = try! JSONDecoder().decode(SavedRoute.self, from: JSONEncoder().encode(timed))
check(timedAgain.waypoints.first?.cutoff == "08:30", "round trip keeps a cutoff")
check(timedAgain.cutoffResolved, "round trip keeps cutoff resolved")

let climb = [point(0, 0, 0), point(0, 0.01, 10), point(0, 0.02, 4), point(0, 0.03, 8)]
near(RouteStats.ascent(climb), 14, 0.001, "ascent")
near(RouteStats.descent(climb), 6, 0.001, "descent")
check(RouteStats.descent([point(0, 0, 5)]) == 0, "descent of one point")

// Stored routes use the same 3m baseline step as live GPS.
let flutter = [
    point(0, 0, 100),
    point(0, 0.001, 101.5),
    point(0, 0.002, 99),
    point(0, 0.003, 102),
    point(0, 0.004, 98.5),
    point(0, 0.005, 101),
    point(0, 0.006, 99.5)
]
near(RouteStats.ascent(flutter), 0, 0.001, "route sub-3m flutter is not climb")
near(RouteStats.descent(flutter), 0, 0.001, "route sub-3m flutter is not descent")
let stepped = [point(0, 0, 100), point(0, 0.001, 101), point(0, 0.002, 104)]
near(RouteStats.ascent(stepped), 4, 0.001, "route climb waits for a 3m step from baseline")

// A sub-3m rise before a checkpoint stays on the baseline and counts in the next segment.
// Map layout and pager progress must share that continuous baseline.
let boundaryLine = [point(0, 0, 100), point(0, 0.01, 101), point(0, 0.02, 104)]
let boundaryWaypoint = [RouteWaypoint(name: "中", latitude: 0, longitude: 0.01, elevation: nil)]
let boundaryProgress = RouteCheckpoints.progress(waypoints: boundaryWaypoint, points: boundaryLine)
let boundaryLayout = RouteCheckpoints.layout(waypoints: boundaryWaypoint, points: boundaryLine)
check(boundaryProgress.count == 1, "one checkpoint on the boundary line")
near(boundaryProgress[0].segmentAscentMeters, 0, 0.001, "sub-3m rise before the checkpoint is not climb yet")
near(boundaryProgress[0].ascentMeters, 0, 0.001, "cumulative climb is still zero at the checkpoint")
check(boundaryLayout.segments.count == 2, "layout adds start and finish around the checkpoint")
near(boundaryLayout.segments[0].ascentMeters, 0, 0.001, "layout first segment matches the pager")
near(boundaryLayout.segments[1].ascentMeters, 4, 0.001, "the 4m step after the checkpoint belongs to the next segment")
near(
    boundaryLayout.segments[0].ascentMeters,
    boundaryProgress[0].segmentAscentMeters,
    0.001,
    "layout and progress share the continuous baseline"
)
near(RouteStats.ascent(Array(boundaryLine[1...2])), 3, 0.001, "a fresh slice from the checkpoint would disagree")

// Live GPS. Standing still flutters ±2m; that must not become climb or drop.
var gpsElevation = ElevationNoise.Totals()
ElevationNoise.note(altitude: 10, verticalAccuracy: 4, into: &gpsElevation)
for sample in [11.5, 9.0, 12.0, 8.5, 11.0, 9.5] {
    ElevationNoise.note(altitude: sample, verticalAccuracy: 4, into: &gpsElevation)
}
near(gpsElevation.gainMeters, 0, 0.001, "sub-3m GPS flutter is not climb")
near(gpsElevation.lossMeters, 0, 0.001, "sub-3m GPS flutter is not descent")
check(abs((gpsElevation.baselineMeters ?? -1) - 10) < 0.001, "baseline stays until a real step")

ElevationNoise.note(altitude: 14, verticalAccuracy: 4, into: &gpsElevation)
near(gpsElevation.gainMeters, 4, 0.001, "a 4m rise from baseline counts")
ElevationNoise.note(altitude: 9, verticalAccuracy: 4, into: &gpsElevation)
near(gpsElevation.lossMeters, 5, 0.001, "a 5m drop from the new baseline counts")

var badVertical = ElevationNoise.Totals()
check(
    !ElevationNoise.note(altitude: 20, verticalAccuracy: 40, into: &badVertical),
    "poor verticalAccuracy is ignored"
)
check(badVertical.baselineMeters == nil, "bad fix does not set a baseline")
check(
    !ElevationNoise.note(altitude: 20, verticalAccuracy: -1, into: &badVertical),
    "invalid verticalAccuracy is ignored"
)

// Started under a bridge: the first altitudes are a bad lock. Leaving the bridge
// corrects them. That correction is not climb or descent while the opening is unconfirmed.
var bridge = ElevationNoise.Totals()
check(ElevationNoise.note(altitude: 30, verticalAccuracy: 18, into: &bridge, opening: true), "bridge baseline")
check(ElevationNoise.note(altitude: 26, verticalAccuracy: 16, into: &bridge, opening: true), "bridge step rebases")
check(bridge.rebased && bridge.gainMeters == 0 && bridge.lossMeters == 0, "unconfirmed drop is not descent")
check(ElevationNoise.note(altitude: 18, verticalAccuracy: 12, into: &bridge, opening: true), "still rebasing")
check(ElevationNoise.note(altitude: 10, verticalAccuracy: 6, into: &bridge, opening: true), "open-sky altitude replaces the bridge")
near(bridge.gainMeters, 0, 0.001, "bridge correction adds no climb")
near(bridge.lossMeters, 0, 0.001, "bridge correction adds no descent")
near(bridge.baselineMeters ?? -1, 10, 0.001, "baseline is the open-sky altitude")
for sample in [10.4, 9.7, 10.2, 9.9] {
    check(!ElevationNoise.note(altitude: sample, verticalAccuracy: 5, into: &bridge, opening: true), "flat road holds the baseline")
}
check(bridge.stableFixes >= ElevationNoise.confirmFixes, "flat samples confirm the baseline")
check(ElevationNoise.note(altitude: 14, verticalAccuracy: 5, into: &bridge, opening: true), "a real rise after settling counts")
check(!bridge.rebased, "settled rise is terrain")
near(bridge.gainMeters, 4, 0.001, "4m of real climb after the bridge")
near(bridge.lossMeters, 0, 0.001, "settled climb did not add descent")

// A single GPS spike larger than a hill step still rebases during the opening.
var spike = ElevationNoise.Totals()
ElevationNoise.note(altitude: 12, verticalAccuracy: 5, into: &spike, opening: true)
for _ in 0..<6 {
    ElevationNoise.note(altitude: 12.4, verticalAccuracy: 5, into: &spike, opening: true)
}
let climbBeforeSpike = spike.gainMeters
check(ElevationNoise.note(altitude: 28, verticalAccuracy: 5, into: &spike, opening: true), "8m-class jump rebases")
check(spike.rebased, "spike is marked as a rebase")
near(spike.gainMeters, climbBeforeSpike, 0.001, "spike adds no climb")
near(spike.lossMeters, 0, 0.001, "spike adds no descent")

check(
    TrackNoise.acceptsTrackFix(horizontalAccuracy: 8, speedMetersPerSecond: -1, movedMeters: 0, isFirst: true),
    "first fix with good accuracy is kept"
)
check(
    !TrackNoise.acceptsTrackFix(horizontalAccuracy: 35, speedMetersPerSecond: -1, movedMeters: 0, isFirst: true),
    "first fix with poor accuracy is dropped"
)
check(
    !TrackNoise.acceptsTrackFix(horizontalAccuracy: 8, speedMetersPerSecond: 0.1, movedMeters: 8, isFirst: false),
    "near-zero speed is standing still"
)
check(
    !TrackNoise.acceptsTrackFix(horizontalAccuracy: 8, speedMetersPerSecond: -1, movedMeters: 2, isFirst: false),
    "sub-5m jump is GPS wander"
)
check(
    TrackNoise.acceptsTrackFix(horizontalAccuracy: 8, speedMetersPerSecond: 1.5, movedMeters: 8, isFirst: false),
    "a real step while moving is kept"
)
check(
    !TrackNoise.acceptsTrackFix(horizontalAccuracy: 8, speedMetersPerSecond: 1.5, movedMeters: 55, isFirst: false),
    "a gap past maxStep is not a distance step (LiveSession re-anchors lastLocation)"
)

let gpsNow = Date(timeIntervalSince1970: 1_700_000_000)
check(
    TrackNoise.isFreshFix(timestamp: gpsNow.addingTimeInterval(-3), now: gpsNow),
    "a fix from a few seconds ago is the current position"
)
check(
    !TrackNoise.isFreshFix(timestamp: gpsNow.addingTimeInterval(-120), now: gpsNow),
    "a cached fix from minutes ago is not the current position"
)
check(
    !TrackNoise.acceptsCumulativeDistanceDelta(deltaMeters: 6_640, seconds: 3),
    "6.6km in the first 3s is a cached-location snap"
)
check(
    TrackNoise.acceptsCumulativeDistanceDelta(deltaMeters: 30, seconds: 0),
    "one track step can arrive in the same tick as GO"
)
check(
    TrackNoise.acceptsCumulativeDistanceDelta(deltaMeters: 5_000, seconds: 1_800),
    "rejoining a long run keeps the distance already covered"
)
var snapped = TrackNoise.CumulativeCounter()
snapped.adopt(
    6_640,
    now: gpsNow.addingTimeInterval(3),
    startedAt: gpsNow,
    accepts: TrackNoise.acceptsCumulativeDistanceDelta
)
near(snapped.displayed, 0, 0.001, "the opening snap is not added to distance")
snapped.adopt(
    6_700,
    now: gpsNow.addingTimeInterval(20),
    startedAt: gpsNow,
    accepts: TrackNoise.acceptsCumulativeDistanceDelta
)
near(snapped.displayed, 60, 0.001, "meters after the snap still count")
var snappedEnergy = TrackNoise.CumulativeCounter()
snappedEnergy.adopt(
    672,
    now: gpsNow.addingTimeInterval(3),
    startedAt: gpsNow,
    accepts: TrackNoise.acceptsCumulativeEnergyDelta
)
near(snappedEnergy.displayed, 0, 0.001, "calories that arrive with the snap are not burned")
snappedEnergy.adopt(
    675,
    now: gpsNow.addingTimeInterval(90),
    startedAt: gpsNow,
    accepts: TrackNoise.acceptsCumulativeEnergyDelta
)
near(snappedEnergy.displayed, 3, 0.001, "calories after the snap still count")

var batched = TrackNoise.CumulativeCounter()
batched.adopt(20, now: gpsNow.addingTimeInterval(10), startedAt: gpsNow, accepts: TrackNoise.acceptsCumulativeDistanceDelta)
near(batched.displayed, 20, 0.001, "a short opening step is kept")
for second in 11...17 {
    batched.adopt(
        20,
        now: gpsNow.addingTimeInterval(TimeInterval(second)),
        startedAt: gpsNow,
        accepts: TrackNoise.acceptsCumulativeDistanceDelta
    )
}
batched.adopt(80, now: gpsNow.addingTimeInterval(18), startedAt: gpsNow, accepts: TrackNoise.acceptsCumulativeDistanceDelta)
near(batched.displayed, 80, 0.001, "a 60m batch is timed from the last increase, not the last unchanged poll")

var pausedJump = TrackNoise.CumulativeCounter()
pausedJump.adopt(20, now: gpsNow.addingTimeInterval(10), startedAt: gpsNow, accepts: TrackNoise.acceptsCumulativeDistanceDelta)
pausedJump.allowLateBatch(now: gpsNow.addingTimeInterval(600))
pausedJump.adopt(6_020, now: gpsNow.addingTimeInterval(601), startedAt: gpsNow, accepts: TrackNoise.acceptsCumulativeDistanceDelta)
near(pausedJump.displayed, 20, 0.001, "a cached jump across a pause is not distance")
var lateBatch = TrackNoise.CumulativeCounter()
lateBatch.adopt(100, now: gpsNow.addingTimeInterval(10), startedAt: gpsNow, accepts: TrackNoise.acceptsCumulativeDistanceDelta)
lateBatch.allowLateBatch(now: gpsNow.addingTimeInterval(600))
lateBatch.adopt(180, now: gpsNow.addingTimeInterval(601), startedAt: gpsNow, accepts: TrackNoise.acceptsCumulativeDistanceDelta)
near(lateBatch.displayed, 180, 0.001, "an in-flight batch after resume still counts")

// In-place nest: ~40m of path inside a ~15m footprint, like the 0.04km scribble.
var nest = [point(31.22357, 121.41233, 5)]
for (index, offset) in [0.00004, -0.00005, 0.00006, -0.00003, 0.00005, -0.00004, 0.00002].enumerated() {
    let lat = 31.22357 + offset
    let lon = 121.41233 + (index % 2 == 0 ? offset : -offset)
    nest.append(point(lat, lon, 5 + Double(index)))
}
let nestPath = RouteStats.distance(nest)
check(nestPath > 20 && nestPath < 80, "fixture path is a short scribble, got \(nestPath)")
let scrubbed = TrackNoise.scrubStationaryDrift(nest)
check(scrubbed.count == 1, "stationary nest collapses to one point, got \(scrubbed.count)")

// A straight 200m line must survive scrubbing.
let straight = [
    point(31.22, 121.41, 5),
    point(31.2205, 121.41, 5),
    point(31.2210, 121.41, 5),
    point(31.2215, 121.41, 5),
    point(31.2220, 121.41, 5)
]
check(TrackNoise.scrubStationaryDrift(straight).count == straight.count, "a real out-and-back footprint is kept")

let preserved = parse("""
<gpx creator="Sky" xmlns="http://www.topografix.com/GPX/1/1">
  <metadata><name>元数据</name><author><name>阿宁</name></author></metadata>
  <trk><name></name><trkseg>
    <trkpt lat="1" lon="1"><ele>2</ele></trkpt>
    <trkpt lat="1" lon="2"><ele>3</ele></trkpt>
  </trkseg></trk>
</gpx>
""")
check(preserved.count == 1, "metadata track still parses")
check(preserved.first?.name == "元数据", "empty track name falls back to metadata")
check(preserved.first?.creator == "阿宁", "author still wins over creator")
check(preserved.first?.points.count == 2, "two track points")
check(preserved.first?.waypoints.isEmpty == true, "unnamed points are not checkpoints")
check(RouteCheckpoints.layout(waypoints: [], points: preserved[0].points).marks.isEmpty, "no fake marks")
check(RouteCheckpoints.layout(waypoints: [], points: preserved[0].points).segments.isEmpty, "no fake segments")

let bare = parse("""
<gpx creator="C"><trk><trkseg>
  <trkpt lat="1" lon="1"/>
  <trkpt lat="2" lon="2"/>
</trkseg></trk></gpx>
""")
check(bare.first?.name == "导入路线", "missing names use the fallback title")
check(bare.first?.creator == "C", "gpx creator is kept")
check(bare.first?.waypoints.isEmpty == true, "a file with no names has no checkpoints")

let fromExtensions = parse("""
<gpx creator="GPSBabel - http://www.gpsbabel.org">
  <trk><trkseg>
    <trkpt lat="1" lon="1"><ele>2</ele></trkpt>
    <trkpt lat="1" lon="2"><ele>3</ele></trkpt>
  </trkseg></trk>
  <extensions>
    <name>2026雁荡山四尖越野赛30k</name>
    <CreaterName>一路向北</CreaterName>
    <Distance>27542.774421</Distance>
    <ElevationGain>1825.954033</ElevationGain>
    <ElevationLoss>1827.789612</ElevationLoss>
  </extensions>
</gpx>
""")
check(fromExtensions.first?.name == "2026雁荡山四尖越野赛30k", "root extensions name fills the fallback title")
check(fromExtensions.first?.creator == "一路向北", "CreaterName replaces the machine gpx creator")
near(fromExtensions.first?.declaredDistanceMeters ?? -1, 27542.774421, 0.001, "extensions Distance")
near(fromExtensions.first?.declaredAscentMeters ?? -1, 1825.954033, 0.001, "extensions ElevationGain")
near(fromExtensions.first?.declaredDescentMeters ?? -1, 1827.789612, 0.001, "extensions ElevationLoss")

let authorBeatsCreator = parse("""
<gpx creator="GPSBabel">
  <metadata><author><name>作者</name></author></metadata>
  <trk><trkseg>
    <trkpt lat="1" lon="1"><ele>2</ele></trkpt>
    <trkpt lat="1" lon="2"><ele>3</ele></trkpt>
  </trkseg></trk>
  <extensions>
    <name>扩展名</name>
    <CreaterName>扩展创建人</CreaterName>
  </extensions>
</gpx>
""")
check(authorBeatsCreator.first?.name == "扩展名", "extensions name still fills when metadata has no title")
check(authorBeatsCreator.first?.creator == "作者", "author still wins over CreaterName")

let multiTrackExtensions = parse("""
<gpx creator="GPSBabel">
  <trk><name>甲</name><trkseg>
    <trkpt lat="0" lon="0"><ele>1</ele></trkpt>
    <trkpt lat="0" lon="0.01"><ele>5</ele></trkpt>
  </trkseg></trk>
  <trk><name>乙</name><trkseg>
    <trkpt lat="1" lon="1"><ele>2</ele></trkpt>
    <trkpt lat="1" lon="1.01"><ele>6</ele></trkpt>
  </trkseg></trk>
  <extensions>
    <Distance>27542.774421</Distance>
    <ElevationGain>1825.954033</ElevationGain>
    <ElevationLoss>1827.789612</ElevationLoss>
  </extensions>
</gpx>
""")
check(multiTrackExtensions.count == 2, "two tracks still parse with root extensions")
check(multiTrackExtensions[0].declaredDistanceMeters == nil, "file totals do not attach to the first of many tracks")
check(multiTrackExtensions[1].declaredDistanceMeters == nil, "file totals do not attach to the second of many tracks")
check(multiTrackExtensions[0].declaredAscentMeters == nil, "file climb does not attach to many tracks")
check(multiTrackExtensions[1].declaredDescentMeters == nil, "file descent does not attach to many tracks")

check(parse("<gpx><wpt lat=\"1\" lon=\"1\"><name>孤</name></wpt></gpx>").isEmpty, "a waypoint alone is not a route")
check(parse("<gpx><trk><name>短</name><trkseg><trkpt lat=\"1\" lon=\"1\"><name>点</name></trkpt></trkseg></trk></gpx>").isEmpty, "one point is not a route")

let numbered = RouteCheckpoints.ordered(
    [
        RouteWaypoint(name: "", latitude: 0, longitude: 0.02, elevation: nil),
        RouteWaypoint(name: "", latitude: 0, longitude: 0, elevation: nil),
    ],
    along: [point(0, 0, 0), point(0, 0.01, 1), point(0, 0.02, 0)]
)
check(numbered.map(\.name) == ["CP1", "CP2"], "empty names are numbered along the route, got \(numbered.map(\.name))")

let skipped = RouteCheckpoints.ordered(
    [
        RouteWaypoint(name: "CP1", latitude: 0, longitude: 0.01, elevation: nil),
        RouteWaypoint(name: "  ", latitude: 0, longitude: 0, elevation: nil),
    ],
    along: [point(0, 0, 0), point(0, 0.01, 1), point(0, 0.02, 0)]
)
check(skipped.map(\.name) == ["CP2", "CP1"], "numbering skips a name the file already used, got \(skipped.map(\.name))")

let orderedTracks = parse("""
<gpx version="1.1" creator="Sky">
  <wpt lat="1" lon="3"><ele>8</ele></wpt>
  <wpt lat="1.0001" lon="1"><name> </name></wpt>
  <trk><name>序</name><trkseg>
    <trkpt lat="1" lon="1"><ele>0</ele></trkpt>
    <trkpt lat="1" lon="2"><ele>5</ele><name>CP1</name></trkpt>
    <trkpt lat="1" lon="3"><ele>1</ele></trkpt>
  </trkseg></trk>
</gpx>
""")
check(orderedTracks.count == 1, "one ordered track")
check(orderedTracks[0].waypoints.map(\.name) == ["CP2", "CP1", "CP3"], "names along the route \(orderedTracks[0].waypoints.map(\.name))")
check(orderedTracks[0].waypoints[0].elevation == nil, "blank waypoint has no elevation")
check(orderedTracks[0].waypoints[1].elevation == 5, "named track point keeps ele")
check(orderedTracks[0].waypoints[2].elevation == 8, "waypoint keeps its own ele")
let orderedLayout = RouteCheckpoints.layout(waypoints: orderedTracks[0].waypoints, points: orderedTracks[0].points)
check(orderedLayout.marks.map(\.name) == ["CP2", "CP1", "CP3"], "marks stay in route order")
check(orderedLayout.marks.allSatisfy { !$0.synthetic }, "start and finish are already waypoints")
check(orderedLayout.marks[0].latitude == 1.0001, "map pin uses the waypoint latitude")
check(orderedLayout.marks[0].longitude == 1, "map pin uses the waypoint longitude")
near(orderedLayout.marks[0].changeMeters, 0, 0.001, "start checkpoint uses the snapped altitude")
near(orderedLayout.marks[1].changeMeters, 5, 0.001, "middle checkpoint uses the snapped altitude")
near(orderedLayout.marks[2].changeMeters, 1, 0.001, "end checkpoint ignores its own ele for the profile")
check(orderedLayout.segments.map(\.title) == ["CP2→CP1", "CP1→CP3"], "segment titles \(orderedLayout.segments.map(\.title))")
near(orderedLayout.segments[0].ascentMeters, 5, 0.001, "first segment climb")
near(orderedLayout.segments[0].descentMeters, 0, 0.001, "first segment descent")
near(orderedLayout.segments[1].ascentMeters, 0, 0.001, "second segment climb")
near(orderedLayout.segments[1].descentMeters, 4, 0.001, "second segment descent")
let orderedTotal = RouteStats.distance(orderedTracks[0].points)
let orderedSum = orderedLayout.segments.reduce(0) { $0 + $1.distanceMeters }
near(orderedSum, orderedTotal, 0.01, "ordered segments cover the route")

let line = [point(0, 0, 100), point(0, 0.01, 150), point(0, 0.02, 120), point(0, 0.03, 180)]
let spring = RouteCheckpoints.layout(
    waypoints: [RouteWaypoint(name: "泉", latitude: 0.0002, longitude: 0.01, elevation: 999)],
    points: line
)
check(spring.marks.map(\.name) == ["起点", "泉", "终点"], "ends are labeled when they are not waypoints \(spring.marks.map(\.name))")
check(spring.marks[0].synthetic && spring.marks[2].synthetic, "start and finish marks are synthetic")
check(!spring.marks[1].synthetic, "the named point is a real waypoint")
check(spring.marks[1].latitude == 0.0002, "泉 is drawn at its own latitude")
check(spring.marks[1].longitude == 0.01, "泉 is drawn at its own longitude")
near(spring.marks[1].changeMeters, 50, 0.001, "泉 uses the snapped track altitude, not its ele")
check(spring.marks[1].snappedIndex == 1, "泉 snaps to the nearest track point")
check(spring.segments.map(\.title) == ["起点→泉", "泉→终点"], "spring segments")
near(spring.segments[0].ascentMeters, 50, 0.001, "spring first climb")
near(spring.segments[0].descentMeters, 0, 0.001, "spring first descent")
near(spring.segments[1].ascentMeters, 60, 0.001, "spring second climb")
near(spring.segments[1].descentMeters, 30, 0.001, "spring second descent")
near(spring.segments.reduce(0) { $0 + $1.distanceMeters }, RouteStats.distance(line), 0.01, "spring segments cover the route")

let split = parse("""
<gpx creator="Sky">
  <wpt lat="10" lon="10"><name>乙点</name></wpt>
  <wpt lat="0" lon="0"><name>甲点</name><ele>4</ele></wpt>
  <trk><name>甲</name><trkseg>
    <trkpt lat="0" lon="0"><ele>1</ele></trkpt>
    <trkpt lat="0" lon="0.01"><ele>5</ele><name>甲中</name></trkpt>
    <trkpt lat="0" lon="0.02"><ele>2</ele></trkpt>
  </trkseg></trk>
  <trk><name>乙</name><trkseg>
    <trkpt lat="10" lon="10"><ele>5</ele></trkpt>
    <trkpt lat="10" lon="10.01"><ele>9</ele></trkpt>
    <trkpt lat="10" lon="10.02"><ele>6</ele></trkpt>
  </trkseg></trk>
</gpx>
""")
check(split.count == 2, "two tracks")
check(split[0].name == "甲" && split[1].name == "乙", "track names")
check(split[0].waypoints.map(\.name) == ["甲点", "甲中"], "甲 keeps its own points \(split[0].waypoints.map(\.name))")
check(split[1].waypoints.map(\.name) == ["乙点"], "乙 gets the nearer waypoint \(split[1].waypoints.map(\.name))")
check(split[0].waypoints[0].elevation == 4, "甲点 elevation")
check(split[0].waypoints[1].elevation == 5, "甲中 elevation")
let jia = RouteCheckpoints.layout(waypoints: split[0].waypoints, points: split[0].points)
let yi = RouteCheckpoints.layout(waypoints: split[1].waypoints, points: split[1].points)
check(jia.marks.map(\.name) == ["甲点", "甲中", "终点"], "甲 already starts on a waypoint \(jia.marks.map(\.name))")
check(yi.marks.map(\.name) == ["乙点", "终点"], "乙 labels the finish \(yi.marks.map(\.name))")
near(yi.segments[0].ascentMeters, 4, 0.001, "乙 climb")
near(yi.segments[0].descentMeters, 3, 0.001, "乙 descent")
near(jia.segments[0].ascentMeters, 4, 0.001, "甲 first climb")
near(jia.segments[1].descentMeters, 3, 0.001, "甲 second descent")

let routeOnly = parse("""
<gpx><rte><name>路</name>
  <rtept lat="1" lon="1"><ele>1</ele><name>起</name></rtept>
  <rtept lat="1" lon="2"><ele>5</ele></rtept>
  <rtept lat="1" lon="3"><ele>0</ele><name>终</name></rtept>
</rte></gpx>
""")
check(routeOnly.count == 1, "route becomes a track")
check(routeOnly[0].name == "路", "route name")
check(routeOnly[0].waypoints.map(\.name) == ["起", "终"], "unnamed rtept is not a checkpoint \(routeOnly[0].waypoints.map(\.name))")
let routeLayout = RouteCheckpoints.layout(waypoints: routeOnly[0].waypoints, points: routeOnly[0].points)
check(routeLayout.marks.map(\.name) == ["起", "终"], "route ends are the named points")
check(routeLayout.segments.map(\.title) == ["起→终"], "one route segment")
near(routeLayout.segments[0].ascentMeters, 4, 0.001, "route climb")
near(routeLayout.segments[0].descentMeters, 5, 0.001, "route descent")

for id in ["check-a", "check-b"] {
    RouteGPXStore.delete(filename: RouteGPXStore.filename(for: id))
}
let payload = Data("same-gpx-bytes".utf8)
let first = RouteGPXStore.save(payload, routeID: "check-a")
let second = RouteGPXStore.save(payload, routeID: "check-b")
check(first == "gpx/check-a.gpx", "first file name \(first ?? "nil")")
check(second == "gpx/check-b.gpx", "second file name \(second ?? "nil")")
check(first != second, "each route gets its own file")
check(RouteGPXStore.load(filename: first) == payload, "first file round trips")
check(RouteGPXStore.load(filename: second) == payload, "second copy has the same bytes")
RouteGPXStore.delete(filename: first)
check(RouteGPXStore.load(filename: first) == nil, "deleted file is gone")
check(RouteGPXStore.load(filename: second) == payload, "the other route keeps its copy")
RouteGPXStore.delete(filename: second)
check(RouteGPXStore.load(filename: second) == nil, "second file deleted")
check(RouteGPXStore.load(filename: nil) == nil, "nil filename does not load")
check(RouteGPXStore.load(filename: "../phone.json") == nil, "parent path is refused")
check(RouteGPXStore.load(filename: "gpx/../../phone.json") == nil, "nested parent path is refused")
check(RouteGPXStore.load(filename: "gpx/phone.json") == nil, "non-gpx name is refused")
RouteGPXStore.delete(filename: "../phone.json")
RouteGPXStore.delete(filename: nil)

check(ElevationScale.bounds([]) == nil, "no elevation bounds")
let ranged = [point(0, 0, 4), point(0, 0.01, 9), point(0, 0.02, 4)]
let rangedBounds = ElevationScale.bounds(ranged)
check(rangedBounds?.low == 4 && rangedBounds?.high == 9, "bounds use this route")
check(ElevationScale.rgb(unit: 0) == .low, "low is green")
check(ElevationScale.rgb(unit: 0.5) == .mid, "middle is yellow")
check(ElevationScale.rgb(unit: 1) == .high, "high is red")
check(ElevationScale.rgb(altitude: 4, low: 4, high: 9) == .low, "route low is green")
check(ElevationScale.rgb(altitude: 6.5, low: 4, high: 9) == .mid, "route middle is yellow")
check(ElevationScale.rgb(altitude: 9, low: 4, high: 9) == .high, "route high is red")
check(ElevationScale.rgb(unit: 0.25) == ElevationRGB.low.mixed(with: .mid, fraction: 0.5), "quarter mixes green and yellow")
check(ElevationScale.unit(altitude: 100, low: 10, high: 10.2) == 0.5, "flat route stays the middle color")
check(ElevationScale.unit(altitude: -5, low: 0, high: 10) == 0, "below the route clamps low")
check(ElevationScale.unit(altitude: 40, low: 0, high: 10) == 1, "above the route clamps high")

check(PaceScale.index(pace: 480) == 0, "Z1 stays at base blue")
check(PaceScale.index(pace: 420) == 0, "Z1 edge is base")
near(PaceScale.index(pace: 390), 0.5, 0.001, "mid Z2 blends base and endurance")
check(PaceScale.index(pace: 360) == 1, "Z2 edge is endurance")
check(PaceScale.index(pace: 330) == 2, "Z3 edge is threshold")
check(PaceScale.index(pace: 300) == 3, "Z4 edge is speed")
check(PaceScale.index(pace: 240) == 4, "sprint floor is solid red")
check(PaceScale.index(pace: 180) == 4, "faster than sprint floor stays red")
check(PaceScale.rgb(pace: 500) == .base, "slow walk is 有氧基础 blue")
check(PaceScale.rgb(pace: 360) == .endurance, "6'00\" is 有氧耐力 green")
check(PaceScale.rgb(pace: 330) == .threshold, "5'30\" is 乳酸阈值 yellow")
check(PaceScale.rgb(pace: 300) == .speed, "5'00\" is 速度耐力 orange")
check(PaceScale.rgb(pace: 240) == .sprint, "4'00\" is 冲刺能力 red")
check(
    PaceScale.rgb(pace: 390) == PaceRGB.base.mixed(with: .endurance, fraction: 0.5),
    "zone span soft-blends neighboring colors"
)
check(PaceScale.bucket(pace: 480, steps: 48) == 0, "Z1 maps to the first bucket")
check(PaceScale.bucket(pace: 240, steps: 48) == 47, "sprint maps to the last bucket")

let wave = [point(0, 0, 5), point(0, 0.01, 1), point(0, 0.02, 9), point(0, 0.03, 4)]
let profile = RouteStats.altitudeProfile(wave, limit: 2)
check(profile.contains { $0.altitudeMeters == 1 }, "profile keeps the lowest altitude")
check(profile.contains { $0.altitudeMeters == 9 }, "profile keeps the highest altitude")
check(profile.first?.distanceKilometers == 0, "profile starts at the route start")
near(profile.last?.distanceKilometers ?? -1, RouteStats.distance(wave) / 1000, 0.000001, "profile distance is the path")
check(zip(profile, profile.dropFirst()).allSatisfy { $0.distanceKilometers <= $1.distanceKilometers }, "profile distance does not go backwards")

check(RouteKilometers.markers(along: []).isEmpty, "no markers without points")
check(RouteKilometers.markers(along: [point(0, 0, 1)]).isEmpty, "no markers for one point")
let shortHop = [point(0, 0, 1), point(0, 0.001, 2)]
check(RouteStats.distance(shortHop) < 1000, "short hop is under a kilometer")
check(RouteKilometers.markers(along: shortHop).isEmpty, "partial kilometer has no marker")

let start = point(0, 0, 100)
let far = point(0, 0.02, 220)
let back = point(0, 0, 140)
let outAndBack = [start, far, back]
let pathMeters = RouteStats.distance(outAndBack)
let straightMeters = RouteStats.metersBetween(start, back)
check(straightMeters < 1, "out and back ends where it started")
check(pathMeters > 3000, "path is the walked distance")
let markers = RouteKilometers.markers(along: outAndBack)
check(markers.count == Int(pathMeters / 1000), "one marker per completed kilometer \(markers.count)")
check(markers.map(\.kilometer) == Array(1...markers.count), "markers are numbered 1, 2, 3")
check(markers.allSatisfy { $0.distanceMeters == Double($0.kilometer) * 1000 }, "markers sit on whole kilometers")
check(markers.last.map { pathMeters + 0.001 >= $0.distanceMeters } ?? false, "no marker past the path")
check(markers.last.map { pathMeters - $0.distanceMeters < 1000 } ?? false, "the last full kilometer is included")
let outbound = RouteStats.metersBetween(start, far)
let returning = markers.filter { $0.distanceMeters > outbound + 0.5 }
check(!returning.isEmpty, "later kilometers continue on the way back")
check(returning.allSatisfy { $0.longitude < far.longitude && $0.longitude >= start.longitude - 0.0000001 }, "return markers stay on the path")

let leg = RouteStats.metersBetween(start, far)
let span = [start, far]
let spanMarkers = RouteKilometers.markers(along: span)
check(spanMarkers.count == Int(leg / 1000), "long segment still counts path distance")
for marker in spanMarkers {
    let fraction = marker.distanceMeters / leg
    let latitude = start.latitude + (far.latitude - start.latitude) * fraction
    let longitude = start.longitude + (far.longitude - start.longitude) * fraction
    near(marker.latitude, latitude, 0.0000001, "km \(marker.kilometer) latitude")
    near(marker.longitude, longitude, 0.0000001, "km \(marker.kilometer) longitude")
    let altitude = start.altitude + (far.altitude - start.altitude) * fraction
    near(marker.altitude, altitude, 0.001, "km \(marker.kilometer) altitude")
}

func savedRoute(
    id: String,
    name: String,
    kind: SavedRoute.Kind = .gpx,
    file: String? = nil
) -> SavedRoute {
    SavedRoute(
        id: id,
        name: name,
        points: [point(31.2, 121.4, 5), point(31.21, 121.41, 8)],
        kind: kind,
        creator: "阿宁",
        gpxFilename: file
    )
}

var seededList = Database()
seededList.sampleRouteSeeded = true
seededList.routes = [
    savedRoute(id: SavedRoute.sampleGPXID, name: "徐汇滨江", file: "gpx/sample-xuhui-riverside.gpx"),
    savedRoute(id: "user-same-name", name: "徐汇滨江", file: "gpx/user-same-name.gpx"),
    savedRoute(id: "user-trail", name: "Shenxianju trail-30km"),
    savedRoute(id: SavedRoute.presetRunningID, name: "湖滨环线", kind: .presetRunning)
]
let retiredFiles = seededList.retireSeededSampleRoute()
check(retiredFiles == ["gpx/sample-xuhui-riverside.gpx"], "only the seed file is retired")
check(seededList.sampleRouteSeeded, "seed flag stays set after retirement")
check(!seededList.routes.contains { $0.id == SavedRoute.sampleGPXID }, "seed id is removed")
check(seededList.routes.contains { $0.id == "user-same-name" && $0.name == "徐汇滨江" }, "user import named 徐汇滨江 stays")
check(seededList.routes.contains { $0.id == "user-trail" }, "other imported route stays")
check(seededList.routes.contains { $0.kind == .presetRunning }, "preset route stays")

var freshRoutes = Database()
check(freshRoutes.retireSeededSampleRoute().isEmpty, "fresh install has no seed file")
check(freshRoutes.routes.isEmpty, "fresh install does not insert 徐汇滨江")
check(freshRoutes.sampleRouteSeeded, "fresh install records that the sample was retired")

var renamedSeed = Database()
renamedSeed.routes = [savedRoute(id: SavedRoute.sampleGPXID, name: "改过的样本")]
check(renamedSeed.retireSeededSampleRoute().isEmpty, "seed without a stored file returns no filename")
check(renamedSeed.routes.isEmpty, "renamed seed is still removed by id")

var alreadyImported = Database()
alreadyImported.routes = [savedRoute(id: "user-9", name: "导入路线")]
check(alreadyImported.retireSeededSampleRoute().isEmpty, "no seed file when the user already imported")
check(alreadyImported.routes.map(\.id) == ["user-9"], "retire does not insert a sample beside a user route")
check(alreadyImported.sampleRouteSeeded, "flag is set so a later launch cannot insert the sample")

func expectCutoff(_ text: String, _ expected: String?, _ message: String, bare: Bool = false) {
    let actual = bare
        ? RouteCutoff.parse(notes: [], bareTimes: [text])
        : RouteCutoff.parse(notes: [text])
    check(actual == expected, "\(message): \(actual ?? "nil") != \(expected ?? "nil")")
}

expectCutoff("关门时间：08:00", "08:00", "colon cutoff")
expectCutoff("关门时间:8:05", "08:05", "single hour digit")
expectCutoff("关门时间：１４：３０", "14:30", "fullwidth digits")
expectCutoff("关门 14：30", "14:30", "fullwidth colon")
expectCutoff("关门时间14点30分", "14:30", "点分")
expectCutoff("关门时间 9点半", "09:30", "半")
expectCutoff("关门时间下午2:30", "14:30", "afternoon")
expectCutoff("关门时间：下午三点半", "15:30", "chinese afternoon")
expectCutoff("关门时间十五点三十分", "15:30", "chinese hour")
expectCutoff("关门时间：次日1:05", "次日 01:05", "next day")
expectCutoff("关门时间 次日 1:20", "次日 01:20", "next day with space")
expectCutoff("14:30关门", "14:30", "time before keyword")
expectCutoff("关门时间12:00-18:30", "18:30", "range uses the closing time")
expectCutoff("关门时间10:00至14:30", "14:30", "至 range")
expectCutoff("关门时间大约 14:30", "14:30", "大约")
expectCutoff("关门时刻 23:59:30", "23:59:30", "seconds stay when they are not zero")
expectCutoff("关门时间：08:00:00", "08:00", "zero seconds are dropped")
expectCutoff("关门时间 24:00", "24:00", "24:00 is kept")
expectCutoff("Cut-off time: 7:05", "07:05", "english cut-off")
expectCutoff("CUTOFF 18:00", "18:00", "english cutoff")
expectCutoff("关门时间待定", nil, "no time")
expectCutoff("关门", nil, "keyword alone")
expectCutoff("补给：水", nil, "unrelated note")
expectCutoff("集合时间 6:00", nil, "a time without 关门 is not a cutoff")
expectCutoff("开门 6:00", nil, "open time is not a cutoff")
expectCutoff("关门时间 25:00", nil, "hour out of range")
expectCutoff("关门时间 12:99", nil, "minute out of range")
expectCutoff("下午12:00关门", "12:00", "noon stays 12")
expectCutoff("14:30", nil, "bare time in a note is not a cutoff")
expectCutoff("14:30", "14:30", "element named cutoff can be a bare time", bare: true)
expectCutoff("10:00-16:00", "16:00", "bare range uses the end", bare: true)

let cutoffTrack = parse("""
<gpx creator="Sky">
  <wpt lat="0" lon="0"><ele>1</ele><time>2024-11-11T00:00:00Z</time><name>起终点</name><cmt>关门时间：08:00</cmt></wpt>
  <wpt lat="0" lon="0.01"><name>CP1</name><cmt>补给</cmt><desc>关门时间：下午2:30</desc></wpt>
  <wpt lat="0" lon="0.02"><name>CP2</name><desc>无关门</desc><extensions><cutoff>16:00</cutoff></extensions></wpt>
  <trk><name>关门</name><trkseg>
    <trkpt lat="0" lon="0"><ele>100</ele></trkpt>
    <trkpt lat="0" lon="0.01"><ele>150</ele><name>中</name><cmt>关门 9点半</cmt></trkpt>
    <trkpt lat="0" lon="0.02"><ele>120</ele></trkpt>
    <trkpt lat="0" lon="0.03"><ele>180</ele></trkpt>
  </trkseg></trk>
</gpx>
""")
check(cutoffTrack.count == 1, "cutoff file is one track")
check(cutoffTrack[0].waypoints.map(\.name) == ["起终点", "中", "CP1", "CP2"], "cutoff names \(cutoffTrack[0].waypoints.map(\.name))")
check(cutoffTrack[0].waypoints.map(\.cutoff) == ["08:00", "09:30", "14:30", "16:00"], "cutoff values \(String(describing: cutoffTrack[0].waypoints.map(\.cutoff)))")
let orderedCutoff = RouteCheckpoints.ordered(cutoffTrack[0].waypoints, along: cutoffTrack[0].points)
check(orderedCutoff.map(\.cutoff) == ["08:00", "09:30", "14:30", "16:00"], "ordering keeps cutoff")

let noTime = parse("""
<gpx><wpt lat="1" lon="1"><name>点</name><time>2024-01-01T08:00:00Z</time><cmt>集合时间 6:00</cmt></wpt>
<trk><name>无</name><trkseg>
  <trkpt lat="1" lon="1"><ele>1</ele></trkpt>
  <trkpt lat="1" lon="2"><ele>2</ele></trkpt>
</trkseg></trk></gpx>
""")
check(noTime.first?.waypoints.count == 1, "named waypoint still imports")
check(noTime.first?.waypoints.first?.cutoff == nil, "gps time and 集合时间 are not a cutoff")

let lineForProgress = [point(0, 0, 100), point(0, 0.01, 150), point(0, 0.02, 120), point(0, 0.03, 180)]
let progress = RouteCheckpoints.progress(
    waypoints: [
        RouteWaypoint(name: "终", latitude: 0, longitude: 0.03, elevation: nil, cutoff: nil),
        RouteWaypoint(name: "起", latitude: 0, longitude: 0, elevation: nil, cutoff: "08:00"),
        RouteWaypoint(name: "泉", latitude: 0, longitude: 0.01, elevation: nil, cutoff: "  "),
    ],
    points: lineForProgress
)
check(progress.map(\.name) == ["起", "泉", "终"], "progress follows the track \(progress.map(\.name))")
check(progress[0].cutoff == "08:00", "progress keeps cutoff")
check(progress[1].cutoff == nil, "blank cutoff is nil")
check(progress[2].cutoff == nil, "missing cutoff is nil")
near(progress[0].distanceMeters, 0, 0.001, "start distance")
near(progress[0].ascentMeters, 0, 0.001, "start ascent")
near(progress[0].descentMeters, 0, 0.001, "start descent")
let middleSlice = Array(lineForProgress[0...1])
near(progress[1].distanceMeters, RouteStats.distance(middleSlice), 0.01, "middle distance")
near(progress[1].ascentMeters, RouteStats.ascent(middleSlice), 0.001, "middle ascent")
near(progress[1].descentMeters, RouteStats.descent(middleSlice), 0.001, "middle descent")
near(progress[2].distanceMeters, RouteStats.distance(lineForProgress), 0.01, "end distance matches the totals")
near(progress[2].ascentMeters, RouteStats.ascent(lineForProgress), 0.001, "end ascent matches the totals")
near(progress[2].descentMeters, RouteStats.descent(lineForProgress), 0.001, "end descent matches the totals")
check(progress[2].ascentMeters > progress[1].ascentMeters, "later point keeps the earlier climb")
let onlySpring = RouteCheckpoints.progress(
    waypoints: [RouteWaypoint(name: "泉", latitude: 0.0002, longitude: 0.01, elevation: 999)],
    points: lineForProgress
)
check(onlySpring.map(\.name) == ["泉"], "progress does not invent start or finish")
near(onlySpring[0].segmentDistanceMeters, onlySpring[0].distanceMeters, 0.01, "first card segment is start to that point")
near(onlySpring[0].segmentAscentMeters, onlySpring[0].ascentMeters, 0.001, "first card climb is start to that point")
near(onlySpring[0].segmentDescentMeters, onlySpring[0].descentMeters, 0.001, "first card descent is start to that point")
check(onlySpring[0].latitude == 0.0002, "progress keeps the waypoint latitude")
check(onlySpring[0].longitude == 0.01, "progress keeps the waypoint longitude")
near(progress[0].segmentDistanceMeters, 0, 0.001, "a waypoint on the start has an empty segment")
near(progress[1].segmentDistanceMeters, progress[1].distanceMeters, 0.01, "the next card measures from the previous point")
let cp2Leg = Array(lineForProgress[1...3])
near(progress[2].segmentDistanceMeters, RouteStats.distance(cp2Leg), 0.01, "later segment is previous point to this point")
near(progress[2].segmentAscentMeters, RouteStats.ascent(cp2Leg), 0.001, "later segment climb")
near(progress[2].segmentDescentMeters, RouteStats.descent(cp2Leg), 0.001, "later segment descent")
near(progress[2].distanceMeters, RouteStats.distance(lineForProgress), 0.01, "later cumulative distance still reaches the end")
check(RouteCheckpoints.progress(waypoints: [], points: lineForProgress).isEmpty, "no waypoints means no progress rows")
let dropped = RouteCheckpoints.progress(
    waypoints: [RouteWaypoint(name: "坏", latitude: 999, longitude: 0, elevation: nil, cutoff: "01:00")],
    points: lineForProgress
)
check(dropped.isEmpty, "an invalid waypoint is not a card")

let backfillXML = """
<gpx creator="Sky">
  <wpt lat="0" lon="0"><name>起</name><cmt>关门时间：08:00</cmt></wpt>
  <wpt lat="0" lon="0.02"><name>终</name><desc>补给点</desc></wpt>
  <trk><name>回填</name><trkseg>
    <trkpt lat="0" lon="0"><ele>1</ele></trkpt>
    <trkpt lat="0" lon="0.01"><ele>4</ele></trkpt>
    <trkpt lat="0" lon="0.02"><ele>2</ele></trkpt>
  </trkseg></trk>
</gpx>
"""
let backfillParsed = parse(backfillXML)
check(backfillParsed[0].waypoints.map(\.cutoff) == ["08:00", nil], "parsed backfill cutoffs \(String(describing: backfillParsed[0].waypoints.map(\.cutoff)))")
let backfillName = RouteGPXStore.save(Data(backfillXML.utf8), routeID: "cutoff-backfill")
var stripped = backfillParsed[0].waypoints
stripped[0].cutoff = nil
var backfillRoutes = [
    SavedRoute(
        id: "cutoff-backfill",
        name: "改名",
        points: backfillParsed[0].points,
        kind: .gpx,
        waypoints: stripped,
        gpxFilename: backfillName
    )
]
RouteGPXStore.mergeCutoffs(into: &backfillRoutes)
check(backfillRoutes[0].waypoints[0].cutoff == "08:00", "backfill copies cutoff from the file")
check(backfillRoutes[0].waypoints[1].cutoff == nil, "backfill does not invent a cutoff")
check(backfillRoutes[0].waypoints[0].name == "起", "backfill keeps the saved name")
check(backfillRoutes[0].cutoffResolved, "a read file is resolved")
check(backfillRoutes[0].points.count == 3, "backfill does not replace the track")
RouteGPXStore.delete(filename: backfillName)
RouteGPXStore.mergeCutoffs(into: &backfillRoutes)
check(backfillRoutes[0].waypoints[0].cutoff == "08:00", "a resolved route is not parsed again")

var renamedPoint = stripped
renamedPoint[0].name = "起点"
renamedPoint[0].cutoff = nil
let renamedFile = RouteGPXStore.save(Data(backfillXML.utf8), routeID: "cutoff-rename")
var renamedRoutes = [
    SavedRoute(
        id: "cutoff-rename",
        name: "回填",
        points: backfillParsed[0].points,
        kind: .gpx,
        waypoints: renamedPoint,
        gpxFilename: renamedFile
    )
]
RouteGPXStore.mergeCutoffs(into: &renamedRoutes)
check(renamedRoutes[0].waypoints[0].cutoff == "08:00", "same place still receives cutoff when the name differs")
check(renamedRoutes[0].waypoints[0].name == "起点", "a different saved name is kept")
RouteGPXStore.delete(filename: renamedFile)

let emptyFile = RouteGPXStore.save(Data(backfillXML.utf8), routeID: "cutoff-empty")
var emptyRoutes = [
    SavedRoute(
        id: "cutoff-empty",
        name: "回填",
        points: backfillParsed[0].points,
        kind: .gpx,
        gpxFilename: emptyFile
    )
]
RouteGPXStore.mergeCutoffs(into: &emptyRoutes)
check(emptyRoutes[0].waypoints.isEmpty, "backfill does not add waypoints")
check(emptyRoutes[0].cutoffResolved, "a file with no saved waypoints is still resolved")
RouteGPXStore.delete(filename: emptyFile)

let plainXML = """
<gpx><wpt lat="0" lon="0"><name>泉</name><desc>补给点</desc></wpt>
<trk><name>无门</name><trkseg>
  <trkpt lat="0" lon="0"><ele>1</ele></trkpt>
  <trkpt lat="0" lon="0.02"><ele>2</ele></trkpt>
</trkseg></trk></gpx>
"""
let plainName = RouteGPXStore.save(Data(plainXML.utf8), routeID: "cutoff-none")
let plainParsed = parse(plainXML)
var plainRoutes = [
    SavedRoute(
        id: "cutoff-none",
        name: "无门",
        points: plainParsed[0].points,
        kind: .gpx,
        waypoints: [RouteWaypoint(name: "泉", latitude: 0, longitude: 0, elevation: nil)],
        gpxFilename: plainName
    )
]
RouteGPXStore.mergeCutoffs(into: &plainRoutes)
check(plainRoutes[0].waypoints[0].cutoff == nil, "a file without 关门 stays blank")
check(plainRoutes[0].cutoffResolved, "a file without 关门 is not read on every launch")
RouteGPXStore.delete(filename: plainName)

var kept = plainRoutes
kept[0].cutoffResolved = false
kept[0].waypoints[0].cutoff = "09:00"
let keptName = RouteGPXStore.save(Data(backfillXML.utf8), routeID: "cutoff-keep")
kept[0].gpxFilename = keptName
kept[0].points = backfillParsed[0].points
RouteGPXStore.mergeCutoffs(into: &kept)
check(kept[0].waypoints[0].cutoff == "09:00", "an existing cutoff is not replaced")
RouteGPXStore.delete(filename: keptName)

let splitXML = """
<gpx creator="Sky">
  <wpt lat="0" lon="0"><name>甲</name><cmt>关门 08:00</cmt></wpt>
  <wpt lat="1" lon="1"><name>乙</name><cmt>关门 18:00</cmt></wpt>
  <trk><name>甲线</name><trkseg>
    <trkpt lat="0" lon="0"><ele>1</ele></trkpt>
    <trkpt lat="0" lon="0.01"><ele>2</ele></trkpt>
  </trkseg></trk>
  <trk><name>乙线</name><trkseg>
    <trkpt lat="1" lon="1"><ele>3</ele></trkpt>
    <trkpt lat="1" lon="1.01"><ele>4</ele></trkpt>
  </trkseg></trk>
</gpx>
"""
let splitParsed = parse(splitXML)
check(splitParsed.count == 2, "two tracks for cutoff backfill")
let splitName = RouteGPXStore.save(Data(splitXML.utf8), routeID: "cutoff-split")
func cleared(_ waypoints: [RouteWaypoint]) -> [RouteWaypoint] {
    waypoints.map { waypoint in
        var copy = waypoint
        copy.cutoff = nil
        return copy
    }
}
var splitRoutes = [
    SavedRoute(
        id: "cutoff-split-a",
        name: "甲线",
        points: splitParsed[0].points,
        kind: .gpx,
        waypoints: cleared(splitParsed[0].waypoints),
        gpxFilename: splitName
    ),
    SavedRoute(
        id: "cutoff-split-b",
        name: "乙线",
        points: splitParsed[1].points,
        kind: .gpx,
        waypoints: cleared(splitParsed[1].waypoints),
        gpxFilename: splitName
    )
]
RouteGPXStore.mergeCutoffs(into: &splitRoutes)
check(splitRoutes[0].waypoints.map(\.cutoff) == ["08:00"], "first track keeps its own cutoff \(String(describing: splitRoutes[0].waypoints.map(\.cutoff)))")
check(splitRoutes[1].waypoints.map(\.cutoff) == ["18:00"], "second track keeps its own cutoff \(String(describing: splitRoutes[1].waypoints.map(\.cutoff)))")
RouteGPXStore.delete(filename: splitName)

var missingFile = [
    SavedRoute(
        id: "cutoff-missing",
        name: "缺",
        points: backfillParsed[0].points,
        kind: .gpx,
        waypoints: [RouteWaypoint(name: "起", latitude: 0, longitude: 0, elevation: nil)],
        gpxFilename: "gpx/cutoff-missing.gpx"
    )
]
RouteGPXStore.mergeCutoffs(into: &missingFile)
check(missingFile[0].waypoints[0].cutoff == nil, "a missing file does not invent a cutoff")
check(missingFile[0].cutoffResolved == false, "a missing file can be read later")

let factJSON = """
{"id":"facts","name":"段","points":[{"latitude":0,"longitude":0,"altitude":1}],"kind":"gpx","factOverrides":{"totals":{"distanceMeters":1500},"waypoints":[{"latitude":0,"longitude":0.01,"sourceName":"泉","name":"大坑头","segmentDistanceMeters":400,"cumulativeDescentMeters":12}]}}
""".data(using: .utf8)!
let decodedFacts = try! JSONDecoder().decode(SavedRoute.self, from: factJSON)
near(decodedFacts.factOverrides?.totals?.distanceMeters ?? -1, 1500, 0.001, "decoded total override")
check(decodedFacts.factOverrides?.waypoints.first?.name == "大坑头", "decoded name override")
near(decodedFacts.factOverrides?.waypoints.first?.segmentDistanceMeters ?? -1, 400, 0.001, "decoded segment override")
check(decodedFacts.factOverrides?.waypoints.first?.cumulativeDistanceMeters == nil, "missing cumulative override stays nil")
near(decodedFacts.factOverrides?.waypoints.first?.cumulativeDescentMeters ?? -1, 12, 0.001, "decoded cumulative override")
let factsAgain = try! JSONDecoder().decode(SavedRoute.self, from: JSONEncoder().encode(decodedFacts))
near(factsAgain.factOverrides?.waypoints.first?.segmentDistanceMeters ?? -1, 400, 0.001, "override round trip")
check(factsAgain.waypoints.isEmpty, "overrides do not invent waypoints")
check(factsAgain.factOverrides?.finish == nil, "old facts have no finish override")

var trail = SavedRoute(
    id: "trail",
    name: "线",
    points: lineForProgress,
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "CP1", latitude: 0, longitude: 0.01, elevation: nil, cutoff: "08:30"),
        RouteWaypoint(name: "CP2", latitude: 0, longitude: 0.03, elevation: nil)
    ]
)
let trailRows = RouteCheckpoints.progress(waypoints: trail.waypoints, points: trail.points)
check(trailRows.map(\.name) == ["CP1", "CP2"], "fact cards follow the track \(trailRows.map(\.name))")
near(trailRows[0].segmentDistanceMeters, RouteStats.distance(Array(lineForProgress[0...1])), 0.01, "CP1 segment is start to CP1")
near(trailRows[0].segmentAscentMeters, RouteStats.ascent(Array(lineForProgress[0...1])), 0.001, "CP1 segment climb is start to CP1")
near(trailRows[0].segmentDescentMeters, RouteStats.descent(Array(lineForProgress[0...1])), 0.001, "CP1 segment descent is start to CP1")
near(trailRows[1].segmentDistanceMeters, RouteStats.distance(Array(lineForProgress[1...3])), 0.01, "CP2 segment is CP1 to CP2")
near(trailRows[1].segmentAscentMeters, RouteStats.ascent(Array(lineForProgress[1...3])), 0.001, "CP2 segment climb")
near(trailRows[1].segmentDescentMeters, RouteStats.descent(Array(lineForProgress[1...3])), 0.001, "CP2 segment descent")
near(trailRows[1].distanceMeters, RouteStats.distance(lineForProgress), 0.01, "CP2 cumulative distance is the whole track")
near(trailRows[1].ascentMeters, RouteStats.ascent(lineForProgress), 0.001, "CP2 cumulative climb is the whole track")
near(trailRows[1].descentMeters, RouteStats.descent(lineForProgress), 0.001, "CP2 cumulative descent is the whole track")

RouteFacts.applyWaypoint(
    &trail,
    progress: trailRows[1],
    name: .set("大坑头"),
    cutoff: .clear,
    segmentDistance: .set(800),
    segmentAscent: .set(trailRows[1].segmentAscentMeters),
    segmentDescent: .invalid,
    cumulativeDistance: .set(trailRows[1].distanceMeters),
    cumulativeAscent: .invalid,
    cumulativeDescent: .set(20)
)
let editedCP2 = RouteFacts.displayWaypoint(trailRows[1], route: trail)
check(editedCP2.name == "大坑头", "name override")
check(editedCP2.cutoff == nil, "cleared cutoff with no file time stays empty")
near(editedCP2.segmentDistanceMeters, 800, 0.001, "segment distance override")
near(editedCP2.segmentAscentMeters, trailRows[1].segmentAscentMeters, 0.001, "typing the computed segment climb stores nothing")
near(editedCP2.cumulativeDistanceMeters, trailRows[1].distanceMeters, 0.01, "cumulative distance stays computed when the segment changes")
near(editedCP2.cumulativeDescentMeters, 20, 0.001, "cumulative descent is stored on its own")
check(trail.factOverrides?.waypoints.count == 1, "one waypoint override")
check(trail.factOverrides?.waypoints.first?.sourceName == "CP2", "override remembers the computed name")
near(trail.factOverrides?.waypoints.first?.segmentDistanceMeters ?? -1, 800, 0.001, "segment value is stored")
check(trail.factOverrides?.waypoints.first?.cumulativeDistanceMeters == nil, "segment edit does not write cumulative distance")
near(trail.factOverrides?.waypoints.first?.cumulativeDescentMeters ?? -1, 20, 0.001, "cumulative descent is its own field")
check(trail.factOverrides?.waypoints.first?.segmentAscentMeters == nil, "matching segment climb is not stored")
check(trail.waypoints[1].name == "CP2", "the saved waypoint name stays the file name")
check(trail.waypoints[1].cutoff == nil, "the saved cutoff stays empty")
check(trail.waypoints[0].cutoff == "08:30", "the other cutoff stays")
let untouchedCP1 = RouteFacts.displayWaypoint(trailRows[0], route: trail)
check(untouchedCP1.name == "CP1", "the other card name stays")
check(untouchedCP1.cutoff == "08:30", "the other card cutoff stays")
near(untouchedCP1.segmentDistanceMeters, trailRows[0].segmentDistanceMeters, 0.01, "the other card segment stays computed")

RouteFacts.applyWaypoint(
    &trail,
    progress: trailRows[1],
    name: .set("大坑头"),
    cutoff: .set("16:00"),
    segmentDistance: .invalid,
    segmentAscent: .invalid,
    segmentDescent: .invalid,
    cumulativeDistance: .invalid,
    cumulativeAscent: .invalid,
    cumulativeDescent: .invalid
)
let keptCP2 = RouteFacts.displayWaypoint(trailRows[1], route: trail)
check(keptCP2.cutoff == "16:00", "cutoff override")
near(keptCP2.segmentDistanceMeters, 800, 0.001, "an invalid distance leaves the segment override")
near(keptCP2.cumulativeDescentMeters, 20, 0.001, "an invalid descent leaves the cumulative override")
check(trail.waypoints[1].cutoff == nil, "cutoff override does not replace the file cutoff")

let pin = RouteCheckpointMark(
    id: "w1",
    name: "CP2",
    latitude: 0,
    longitude: 0.03,
    distanceMeters: 0,
    changeMeters: 0,
    snappedIndex: 3,
    synthetic: false
)
check(RouteFacts.markName(pin, route: trail) == "大坑头", "map pin uses the name override")
var startPin = pin
startPin.name = "起点"
startPin.synthetic = true
check(RouteFacts.markName(startPin, route: trail) == "起点", "synthetic ends keep their label")

RouteFacts.applyWaypoint(
    &trail,
    progress: trailRows[1],
    name: .clear,
    cutoff: .clear,
    segmentDistance: .clear,
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .clear,
    cumulativeAscent: .clear,
    cumulativeDescent: .invalid
)
let clearedSegment = RouteFacts.displayWaypoint(trailRows[1], route: trail)
check(clearedSegment.name == "CP2", "cleared name returns to the computed name")
check(clearedSegment.cutoff == nil, "cleared cutoff returns to the file")
near(clearedSegment.segmentDistanceMeters, trailRows[1].segmentDistanceMeters, 0.01, "cleared segment distance")
near(clearedSegment.cumulativeDescentMeters, 20, 0.001, "a field left invalid is kept")
RouteFacts.applyWaypoint(
    &trail,
    progress: trailRows[1],
    name: .clear,
    cutoff: .clear,
    segmentDistance: .clear,
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .clear,
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
check(trail.factOverrides == nil, "clearing the last field drops the override")
near(RouteFacts.displayWaypoint(trailRows[1], route: trail).cumulativeDescentMeters, trailRows[1].descentMeters, 0.001, "cleared cumulative descent is computed")

RouteFacts.applyTotals(
    &trail,
    distance: .set(2222),
    ascent: .invalid,
    descent: .set(RouteStats.descent(trail.points)),
    maxElevation: .set(880)
)
near(RouteFacts.displayTotals(trail).distanceMeters, 2222, 0.001, "total distance override")
near(RouteFacts.displayTotals(trail).ascentMeters, RouteStats.ascent(trail.points), 0.001, "invalid total climb stays computed")
near(RouteFacts.displayTotals(trail).descentMeters, RouteStats.descent(trail.points), 0.001, "typing the computed descent stores nothing")
near(RouteFacts.displayTotals(trail).maxElevationMeters ?? -1, 880, 0.001, "max elevation override")
check(trail.factOverrides?.totals?.descentMeters == nil, "computed descent is not stored")
check(trail.factOverrides?.totals?.ascentMeters == nil, "invalid climb does not store a total")
RouteFacts.applyTotals(
    &trail,
    distance: .clear,
    ascent: .clear,
    descent: .clear,
    maxElevation: .clear
)
check(trail.factOverrides == nil, "cleared totals drop the override")
near(RouteFacts.displayTotals(trail).distanceMeters, RouteStats.distance(trail.points), 0.01, "cleared total distance is computed")
check(RouteFacts.displayTotals(trail).maxElevationMeters == RouteStats.maxElevation(trail.points), "cleared max elevation is computed")

let factFile = RouteGPXStore.save(Data(plainXML.utf8), routeID: "fact-gpx")
var gpxRoute = SavedRoute(
    id: "fact-gpx",
    name: "无门",
    points: plainParsed[0].points,
    kind: .gpx,
    waypoints: plainParsed[0].waypoints,
    gpxFilename: factFile
)
let gpxRows = RouteCheckpoints.progress(waypoints: gpxRoute.waypoints, points: gpxRoute.points)
check(gpxRows.count == 1, "gpx fact row")
RouteFacts.applyWaypoint(
    &gpxRoute,
    progress: gpxRows[0],
    name: .set("补给"),
    cutoff: .set("11:00"),
    segmentDistance: .set(50),
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .clear,
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
check(RouteGPXStore.load(filename: factFile) == Data(plainXML.utf8), "fact edits do not write the GPX")
check(gpxRoute.waypoints[0].name == "泉", "apply does not rename the stored waypoint")
check(gpxRoute.gpxFilename == factFile, "apply keeps the file name")
RouteGPXStore.delete(filename: factFile)

var mergeTrail = trail
mergeTrail.cutoffResolved = false
mergeTrail.gpxFilename = "gpx/missing-facts.gpx"
mergeTrail.factOverrides = RouteFactOverrides(
    totals: RouteTotalOverrides(distanceMeters: 42),
    waypoints: []
)
var mergeRoutes = [mergeTrail]
RouteGPXStore.mergeCutoffs(into: &mergeRoutes)
near(mergeRoutes[0].factOverrides?.totals?.distanceMeters ?? -1, 42, 0.001, "cutoff merge keeps fact overrides")
check(mergeRoutes[0].cutoffResolved == false, "a missing file stays unresolved")
check(mergeRoutes[0].waypoints.map(\.name) == ["CP1", "CP2"], "cutoff merge does not rewrite names")

var sharedPlace = SavedRoute(
    id: "same-place",
    name: "同点",
    points: lineForProgress,
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "甲", latitude: 0, longitude: 0.01, elevation: nil),
        RouteWaypoint(name: "乙", latitude: 0, longitude: 0.01, elevation: nil, cutoff: "12:00")
    ]
)
let sharedRows = RouteCheckpoints.progress(waypoints: sharedPlace.waypoints, points: sharedPlace.points)
check(sharedRows.map(\.name) == ["甲", "乙"], "same place keeps both names \(sharedRows.map(\.name))")
RouteFacts.applyWaypoint(
    &sharedPlace,
    progress: sharedRows[0],
    name: .set("甲改"),
    cutoff: .set("07:00"),
    segmentDistance: .set(111),
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .clear,
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
let otherCard = RouteFacts.displayWaypoint(sharedRows[1], route: sharedPlace)
check(otherCard.name == "乙", "the other card at the same place keeps its name")
check(otherCard.cutoff == "12:00", "the other card at the same place keeps its cutoff")
near(otherCard.segmentDistanceMeters, sharedRows[1].segmentDistanceMeters, 0.01, "the other card segment stays computed")
let otherPin = RouteCheckpointMark(
    id: "w1",
    name: "乙",
    latitude: 0,
    longitude: 0.01,
    distanceMeters: 0,
    changeMeters: 0,
    snappedIndex: 1,
    synthetic: false
)
check(RouteFacts.markName(otherPin, route: sharedPlace) == "乙", "the other pin does not take the renamed card")
RouteFacts.applyWaypoint(
    &sharedPlace,
    progress: sharedRows[1],
    name: .set("乙改"),
    cutoff: .set("12:00"),
    segmentDistance: .set(222),
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .clear,
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
check(sharedPlace.factOverrides?.waypoints.count == 2, "same place stores two overrides")
check(RouteFacts.displayWaypoint(sharedRows[0], route: sharedPlace).name == "甲改", "the first card keeps its own name")
near(RouteFacts.displayWaypoint(sharedRows[0], route: sharedPlace).segmentDistanceMeters, 111, 0.001, "the first card keeps its own segment")
check(RouteFacts.displayWaypoint(sharedRows[1], route: sharedPlace).name == "乙改", "the second card keeps its own name")
near(RouteFacts.displayWaypoint(sharedRows[1], route: sharedPlace).segmentDistanceMeters, 222, 0.001, "the second card keeps its own segment")
check(RouteFacts.displayWaypoint(sharedRows[1], route: sharedPlace).cutoff == "12:00", "an invalid cutoff leaves the file time")

check(RouteFacts.parseMeters("  ", kilometers: true) == .clear, "blank distance clears")
check(RouteFacts.parseMeters("1.25", kilometers: true) == .set(1250), "kilometers become meters")
check(RouteFacts.parseMeters("1.25 公里", kilometers: true) == .set(1250), "unit text is ignored")
check(RouteFacts.parseMeters("12", kilometers: false) == .set(12), "meters stay meters")
check(RouteFacts.parseMeters("abc", kilometers: false) == .invalid, "words are invalid")
check(RouteFacts.parseMeters("—", kilometers: false) == .clear, "dash clears")
check(RouteFacts.parseMeters("-3", kilometers: false) == .invalid, "negative is invalid")
check(RouteFacts.parseLabel("  大坑头 ") == .set("大坑头"), "trimmed label")
check(RouteFacts.parseLabel("—") == .clear, "dash label clears")
check(RouteFacts.parseLabel("") == .clear, "empty label clears")

func hasFinishCard(_ cards: [RouteDetailCard]) -> Bool {
    cards.contains { card in
        if case .finish = card { return true }
        return false
    }
}

func cardTitles(_ route: SavedRoute) -> [String] {
    RouteFacts.cards(for: route).map { card in
        switch card {
        case .totals:
            return "总数据"
        case .waypoint(let row):
            return RouteFacts.displayWaypoint(row, route: route).name
        case .finish:
            return "终点"
        }
    }
}

let finishLine = [point(0, 0, 100), point(0, 0.01, 160), point(0, 0.02, 140), point(0, 0.03, 200)]
var midRoute = SavedRoute(
    id: "finish-mid",
    name: "中段",
    points: finishLine,
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "CP1", latitude: 0, longitude: 0.01, elevation: nil, cutoff: "09:00"),
        RouteWaypoint(name: "CP2", latitude: 0, longitude: 0.02, elevation: nil)
    ]
)
let midRows = RouteCheckpoints.progress(waypoints: midRoute.waypoints, points: midRoute.points)
check(midRows.map(\.name) == ["CP1", "CP2"], "finish fixture follows the track")
let wholeDistance = RouteStats.distance(finishLine)
let wholeAscent = RouteStats.ascent(finishLine)
let wholeDescent = RouteStats.descent(finishLine)
check(midRows[1].distanceMeters + 1 < wholeDistance, "fixture last waypoint stops short of the end")
let computedFinish = RouteCheckpoints.finish(waypoints: midRoute.waypoints, points: midRoute.points)
check(computedFinish != nil, "a last waypoint short of the end adds a finish")
if let computedFinish {
    near(computedFinish.segmentDistanceMeters, wholeDistance - midRows[1].distanceMeters, 0.01, "finish segment distance is the last waypoint to the end")
    near(computedFinish.segmentAscentMeters, wholeAscent - midRows[1].ascentMeters, 0.001, "finish segment climb is the last waypoint to the end")
    near(computedFinish.segmentDescentMeters, wholeDescent - midRows[1].descentMeters, 0.001, "finish segment descent is the last waypoint to the end")
    near(computedFinish.distanceMeters, wholeDistance, 0.01, "finish cumulative distance is the whole track")
    near(computedFinish.ascentMeters, wholeAscent, 0.001, "finish cumulative climb is the whole track")
    near(computedFinish.descentMeters, wholeDescent, 0.001, "finish cumulative descent is the whole track")
    check(cardTitles(midRoute) == ["总数据", "CP1", "CP2", "终点"], "finish card follows the last waypoint \(cardTitles(midRoute))")
    if case .finish(let card) = RouteFacts.cards(for: midRoute).last {
        near(card.segmentDistanceMeters, computedFinish.segmentDistanceMeters, 0.01, "finish card uses the last segment")
        near(card.distanceMeters, wholeDistance, 0.01, "finish card cumulative is the track total")
    } else {
        check(false, "the last card is the finish")
    }
    let shownBeforeTotals = RouteFacts.displayFinish(computedFinish, route: midRoute)
    check(shownBeforeTotals.name == "终点", "finish title stays 终点")
    check(RouteFacts.cutoffLabel(shownBeforeTotals.cutoff) == "暂无关门时间", "finish without a cutoff says 暂无关门时间")
    check(RouteFacts.cutoffLabel(midRows[1].cutoff) == "暂无关门时间", "a waypoint without a cutoff says 暂无关门时间")
    check(RouteFacts.cutoffLabel(RouteFacts.displayWaypoint(midRows[0], route: midRoute).cutoff) == "09:00", "a waypoint cutoff stays the time")
    check(RouteFacts.cutoffLabel(nil) == "暂无关门时间", "missing cutoff label")
    check(RouteFacts.cutoffLabel("  ") == "暂无关门时间", "blank cutoff label")
    check(RouteFacts.cutoffLabel("18:30") == "18:30", "a written cutoff stays")

    RouteFacts.applyTotals(
        &midRoute,
        distance: .set(99999),
        ascent: .set(1),
        descent: .set(2),
        maxElevation: .clear
    )
    let shownDespiteTotals = RouteFacts.displayFinish(computedFinish, route: midRoute)
    near(shownDespiteTotals.cumulativeDistanceMeters, wholeDistance, 0.01, "finish cumulative ignores the totals override")
    near(shownDespiteTotals.cumulativeAscentMeters, wholeAscent, 0.001, "finish climb ignores the totals override")
    near(shownDespiteTotals.cumulativeDescentMeters, wholeDescent, 0.001, "finish descent ignores the totals override")
    near(shownDespiteTotals.segmentDistanceMeters, computedFinish.segmentDistanceMeters, 0.01, "finish segment ignores the totals override")
    near(RouteFacts.displayTotals(midRoute).distanceMeters, 99999, 0.001, "totals keep their own distance")

    RouteFacts.applyFinish(
        &midRoute,
        cutoff: .set("18:30"),
        segmentDistance: .set(321),
        segmentAscent: .set(12),
        segmentDescent: .set(computedFinish.segmentDescentMeters),
        cumulativeDistance: .set(4000),
        cumulativeAscent: .invalid,
        cumulativeDescent: .set(7)
    )
    let editedFinish = RouteFacts.displayFinish(computedFinish, route: midRoute)
    check(editedFinish.name == "终点", "a finish edit cannot rename the card")
    check(editedFinish.cutoff == "18:30", "finish cutoff is stored")
    check(RouteFacts.cutoffLabel(editedFinish.cutoff) == "18:30", "finish cutoff label uses the override")
    near(editedFinish.segmentDistanceMeters, 321, 0.001, "finish segment distance override")
    near(editedFinish.segmentAscentMeters, 12, 0.001, "finish segment climb override")
    near(editedFinish.segmentDescentMeters, computedFinish.segmentDescentMeters, 0.001, "typing the computed finish descent stores nothing")
    near(editedFinish.cumulativeDistanceMeters, 4000, 0.001, "finish cumulative distance is its own field")
    near(editedFinish.cumulativeAscentMeters, wholeAscent, 0.001, "an invalid finish climb leaves the track value")
    near(editedFinish.cumulativeDescentMeters, 7, 0.001, "finish cumulative descent is its own field")
    near(RouteFacts.displayTotals(midRoute).distanceMeters, 99999, 0.001, "a finish edit does not change totals")
    near(RouteFacts.displayTotals(midRoute).ascentMeters, 1, 0.001, "a finish edit does not change the total climb")
    check(midRoute.factOverrides?.waypoints.isEmpty == true, "finish override is not stored as a waypoint")
    check(midRoute.factOverrides?.finish?.cutoff == "18:30", "finish cutoff lives on the finish slot")
    near(midRoute.factOverrides?.finish?.cumulativeDistanceMeters ?? -1, 4000, 0.001, "finish cumulative is stored on the finish slot")
    check(midRoute.factOverrides?.finish?.segmentDescentMeters == nil, "matching finish descent is not stored")
    check(midRoute.waypoints.map(\.name) == ["CP1", "CP2"], "finish edit does not rewrite waypoints")
    check(midRoute.waypoints[1].cutoff == nil, "finish cutoff does not write the file cutoff")
    let untouchedMidCP1 = RouteFacts.displayWaypoint(midRows[0], route: midRoute)
    check(untouchedMidCP1.name == "CP1", "finish edit does not rename another card")
    check(untouchedMidCP1.cutoff == "09:00", "finish edit does not change another cutoff")
    near(untouchedMidCP1.segmentDistanceMeters, midRows[0].segmentDistanceMeters, 0.01, "finish edit does not change another segment")

    let finishEncoded = try! JSONEncoder().encode(midRoute)
    let finishDecoded = try! JSONDecoder().decode(SavedRoute.self, from: finishEncoded)
    check(finishDecoded.factOverrides?.finish?.cutoff == "18:30", "finish override round trips")
    near(finishDecoded.factOverrides?.finish?.segmentDistanceMeters ?? -1, 321, 0.001, "finish segment round trips")
    near(finishDecoded.factOverrides?.finish?.cumulativeDistanceMeters ?? -1, 4000, 0.001, "finish cumulative round trips")
    check(finishDecoded.factOverrides?.waypoints.isEmpty == true, "round trip does not invent a waypoint override")
    near(RouteFacts.displayTotals(finishDecoded).distanceMeters, 99999, 0.001, "round trip keeps totals separate")
    check(RouteFacts.displayFinish(computedFinish, route: finishDecoded).name == "终点", "round trip title stays 终点")

    RouteFacts.applyWaypoint(
        &midRoute,
        progress: midRows[0],
        name: .set("泉水"),
        cutoff: .set("09:00"),
        segmentDistance: .set(111),
        segmentAscent: .clear,
        segmentDescent: .clear,
        cumulativeDistance: .clear,
        cumulativeAscent: .clear,
        cumulativeDescent: .clear
    )
    check(RouteFacts.displayWaypoint(midRows[0], route: midRoute).name == "泉水", "waypoint rename still applies")
    near(RouteFacts.displayFinish(computedFinish, route: midRoute).segmentDistanceMeters, 321, 0.001, "a waypoint edit does not change the finish segment")
    check(RouteFacts.displayFinish(computedFinish, route: midRoute).cutoff == "18:30", "a waypoint edit does not change the finish cutoff")
    check(midRoute.factOverrides?.waypoints.count == 1, "waypoint override stays one row")
    check(midRoute.factOverrides?.waypoints.first?.sourceName == "CP1", "waypoint override keeps its own identity")

    RouteFacts.applyFinish(
        &midRoute,
        cutoff: .clear,
        segmentDistance: .clear,
        segmentAscent: .clear,
        segmentDescent: .clear,
        cumulativeDistance: .clear,
        cumulativeAscent: .clear,
        cumulativeDescent: .clear
    )
    let clearedFinish = RouteFacts.displayFinish(computedFinish, route: midRoute)
    check(clearedFinish.name == "终点", "cleared finish keeps the title")
    check(RouteFacts.cutoffLabel(clearedFinish.cutoff) == "暂无关门时间", "cleared finish cutoff is missing again")
    near(clearedFinish.segmentDistanceMeters, computedFinish.segmentDistanceMeters, 0.01, "cleared finish segment is computed")
    near(clearedFinish.cumulativeDistanceMeters, wholeDistance, 0.01, "cleared finish cumulative is the track")
    near(clearedFinish.cumulativeDescentMeters, wholeDescent, 0.001, "cleared finish descent is the track")
    check(midRoute.factOverrides?.finish == nil, "clearing the finish drops that slot")
    check(RouteFacts.displayWaypoint(midRows[0], route: midRoute).name == "泉水", "clearing the finish keeps the other card")
    near(RouteFacts.displayTotals(midRoute).distanceMeters, 99999, 0.001, "clearing the finish keeps totals")
}

var endedRoute = SavedRoute(
    id: "finish-ended",
    name: "到终点",
    points: finishLine,
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "CP1", latitude: 0, longitude: 0.01, elevation: nil),
        RouteWaypoint(name: "终点站", latitude: 0, longitude: 0.03, elevation: nil, cutoff: "20:00")
    ]
)
check(RouteCheckpoints.finish(waypoints: endedRoute.waypoints, points: endedRoute.points) == nil, "a last waypoint on the end has no finish")
check(hasFinishCard(RouteFacts.cards(for: endedRoute)) == false, "cards omit the finish when the last waypoint is the end")
check(cardTitles(endedRoute) == ["总数据", "CP1", "终点站"], "the ending waypoint stays a normal card \(cardTitles(endedRoute))")
let endedRows = RouteCheckpoints.progress(waypoints: endedRoute.waypoints, points: endedRoute.points)
check(RouteFacts.cutoffLabel(endedRows[0].cutoff) == "暂无关门时间", "the earlier card still says there is no cutoff")
check(RouteFacts.cutoffLabel(endedRows[1].cutoff) == "20:00", "the ending waypoint keeps its cutoff")

var bareRoute = SavedRoute(id: "finish-bare", name: "空", points: finishLine, kind: .gpx)
check(RouteCheckpoints.finish(waypoints: [], points: finishLine) == nil, "no waypoints means no finish")
check(RouteFacts.cards(for: bareRoute).count == 1, "no waypoints means only the totals card")
check(hasFinishCard(RouteFacts.cards(for: bareRoute)) == false, "an empty route does not add a finish card")

var startOnly = SavedRoute(
    id: "finish-start",
    name: "只有起点",
    points: finishLine,
    kind: .gpx,
    waypoints: [RouteWaypoint(name: "起", latitude: 0, longitude: 0, elevation: nil)]
)
let startOnlyFinish = RouteCheckpoints.finish(waypoints: startOnly.waypoints, points: startOnly.points)
check(startOnlyFinish != nil, "a waypoint on the start still leaves a finish segment")
if let startOnlyFinish {
    near(startOnlyFinish.segmentDistanceMeters, wholeDistance, 0.01, "start-only finish segment is the whole track")
    near(startOnlyFinish.distanceMeters, wholeDistance, 0.01, "start-only finish cumulative is the whole track")
    check(cardTitles(startOnly) == ["总数据", "起", "终点"], "start-only cards \(cardTitles(startOnly))")
}

check(RouteCheckpoints.isCombinedStartFinish(name: "起终点：神仙居北门"), "起终点 name is combined")
check(RouteCheckpoints.isCombinedStartFinish(name: "起终点"), "bare 起终点 is combined")
check(!RouteCheckpoints.isCombinedStartFinish(name: "起点"), "plain 起点 is not combined")
check(
    RouteCheckpoints.startDisplayName(from: "起终点：神仙居北门停车场") == "起点：神仙居北门停车场",
    "combined title becomes 起点"
)
check(RouteCheckpoints.startDisplayName(from: "起终点") == "起点", "bare combined becomes 起点")

// Loop: start and end share coordinates. One 起终点 waypoint must still yield 起点 + 终点 cards.
let loopLine = [
    point(0, 0, 100),
    point(0, 0.01, 160),
    point(0, 0.02, 140),
    point(0, 0.01, 120),
    point(0, 0, 100)
]
let loopDistance = RouteStats.distance(loopLine)
let loopAscent = RouteStats.ascent(loopLine)
let loopDescent = RouteStats.descent(loopLine)
var loopStart = SavedRoute(
    id: "loop-start",
    name: "环线起终点在起点",
    points: loopLine,
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "起终点：北门", latitude: 0, longitude: 0, elevation: nil, cutoff: "07:00"),
        RouteWaypoint(name: "CP1", latitude: 0, longitude: 0.01, elevation: nil, cutoff: "10:00"),
        RouteWaypoint(name: "CP2", latitude: 0, longitude: 0.02, elevation: nil)
    ]
)
check(
    cardTitles(loopStart) == ["总数据", "起点：北门", "CP1", "CP2", "终点"],
    "loop 起终点 on the start splits into 起点 and 终点 \(cardTitles(loopStart))"
)
let loopStartCards = RouteFacts.cards(for: loopStart)
if case .waypoint(let startCard) = loopStartCards[1] {
    let shownStart = RouteFacts.displayWaypoint(startCard, route: loopStart)
    check(shownStart.name == "起点：北门", "start card renames 起终点")
    check(shownStart.cutoff == "07:00", "start card keeps 起点时间")
    near(shownStart.segmentDistanceMeters, 0, 0.001, "start card segment is empty")
    near(shownStart.cumulativeDistanceMeters, 0, 0.001, "start card cumulative is empty")
    check(
        RouteFacts.timeLabel(for: startCard, cutoff: shownStart.cutoff) == "07:00",
        "start time label uses the waypoint time"
    )
} else {
    check(false, "second card is the split start")
}
if case .finish(let loopFinish) = loopStartCards.last {
    let shownFinish = RouteFacts.displayFinish(loopFinish, route: loopStart)
    near(shownFinish.cumulativeDistanceMeters, loopDistance, 0.01, "finish card cumulative is the loop")
    near(shownFinish.cumulativeAscentMeters, loopAscent, 0.001, "finish card climb is the loop")
    near(shownFinish.cumulativeDescentMeters, loopDescent, 0.001, "finish card descent is the loop")
    check(RouteFacts.cutoffLabel(shownFinish.cutoff) == "暂无关门时间", "finish 关门时间 starts empty")
} else {
    check(false, "loop cards end with 终点")
}

// 起终点 parked on the last track point (no synthetic 终点 pin). Still split.
var combinedOnEnd = SavedRoute(
    id: "combined-on-end",
    name: "起终点在终点坐标",
    points: finishLine,
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "CP1", latitude: 0, longitude: 0.01, elevation: nil),
        RouteWaypoint(name: "起终点：北门", latitude: 0, longitude: 0.03, elevation: nil, cutoff: "07:00")
    ]
)
let combinedOnEndRows = RouteCheckpoints.progress(
    waypoints: combinedOnEnd.waypoints,
    points: combinedOnEnd.points
)
check(combinedOnEndRows.last?.name.contains("起终点") == true, "combined waypoint can snap to the track end")
check(
    RouteCheckpoints.finish(waypoints: combinedOnEnd.waypoints, points: combinedOnEnd.points) != nil,
    "combined 起终点 on the track end still gets a finish card"
)
check(
    cardTitles(combinedOnEnd) == ["总数据", "起点：北门", "CP1", "终点"],
    "combined on the end still puts 起点 first and 终点 last \(cardTitles(combinedOnEnd))"
)
let combinedOnEndCards = RouteFacts.cards(for: combinedOnEnd)
guard case .waypoint(let endStart) = combinedOnEndCards[1] else {
    check(false, "combined-on-end cards start with 起点")
    fatalError("combined-on-end start card")
}
let shownCombinedStart = RouteFacts.displayWaypoint(endStart, route: combinedOnEnd)
near(shownCombinedStart.cumulativeDistanceMeters, 0, 0.001, "split start stays at zero even when the GPX point snapped to the end")
check(shownCombinedStart.cutoff == "07:00", "split start keeps 起点时间 when snapped to the end")
guard case .finish(let endFinish) = combinedOnEndCards.last else {
    check(false, "combined-on-end cards end with 终点")
    fatalError("combined-on-end finish card")
}
let shownCombinedFinish = RouteFacts.displayFinish(endFinish, route: combinedOnEnd)
near(shownCombinedFinish.cumulativeDistanceMeters, wholeDistance, 0.01, "combined-on-end finish cumulative is the whole track")
RouteFacts.applyFinish(
    &combinedOnEnd,
    cutoff: .set("18:30"),
    segmentDistance: .clear,
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .clear,
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
check(
    RouteFacts.displayFinish(endFinish, route: combinedOnEnd).cutoff == "18:30",
    "finish 关门时间 can be edited on its own"
)
check(
    RouteFacts.displayWaypoint(endStart, route: combinedOnEnd).cutoff == "07:00",
    "editing finish 关门时间 does not clear 起点时间"
)

// The editor must open the same zeroed card the pager shows, not the snapped full-track row.
guard let editorStart = RouteFacts.waypointCard(id: endStart.id, route: combinedOnEnd) else {
    check(false, "editor can resolve the split start card")
    fatalError("editor start card")
}
near(editorStart.distanceMeters, 0, 0.001, "editor start card is zeroed even when the GPX point snapped to the end")
near(editorStart.segmentDistanceMeters, 0, 0.001, "editor start segment is zeroed")
let rawEndRows = RouteCheckpoints.progress(waypoints: combinedOnEnd.waypoints, points: combinedOnEnd.points)
let rawEndDistance = rawEndRows.first(where: { $0.id == endStart.id })?.distanceMeters ?? 0
check(rawEndDistance > 1, "the raw progress row for that id still carries full-track figures")
let editorDisplay = RouteFacts.displayWaypoint(editorStart, route: combinedOnEnd)
check(editorDisplay.name == "起点：北门", "editor pre-fills the 起点 title")
// Saving the pre-filled values unchanged must not store a rename or figures.
RouteFacts.applyWaypoint(
    &combinedOnEnd,
    progress: editorStart,
    name: RouteFacts.parseLabel(editorDisplay.name),
    cutoff: RouteFacts.parseLabel(editorDisplay.cutoff ?? ""),
    segmentDistance: RouteFacts.parseMeters(Format.kilometers(editorDisplay.segmentDistanceMeters), kilometers: true),
    segmentAscent: RouteFacts.parseMeters(String(Int(editorDisplay.segmentAscentMeters.rounded())), kilometers: false),
    segmentDescent: RouteFacts.parseMeters(String(Int(editorDisplay.segmentDescentMeters.rounded())), kilometers: false),
    cumulativeDistance: RouteFacts.parseMeters(Format.kilometers(editorDisplay.cumulativeDistanceMeters), kilometers: true),
    cumulativeAscent: RouteFacts.parseMeters(String(Int(editorDisplay.cumulativeAscentMeters.rounded())), kilometers: false),
    cumulativeDescent: RouteFacts.parseMeters(String(Int(editorDisplay.cumulativeDescentMeters.rounded())), kilometers: false)
)
let afterNoopSave = RouteFacts.displayWaypoint(editorStart, route: combinedOnEnd)
check(afterNoopSave.name == "起点：北门", "a no-op save keeps the place name")
near(afterNoopSave.cumulativeDistanceMeters, 0, 0.001, "a no-op save keeps zero mileage on the start card")

// A real rename survives. The stored title is shown as typed, not re-converted.
RouteFacts.applyWaypoint(
    &combinedOnEnd,
    progress: editorStart,
    name: .set("起点：南门"),
    cutoff: .clear,
    segmentDistance: .clear,
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .clear,
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
check(
    RouteFacts.displayWaypoint(editorStart, route: combinedOnEnd).name == "起点：南门",
    "a renamed start card keeps its place name"
)
RouteFacts.applyWaypoint(
    &combinedOnEnd,
    progress: editorStart,
    name: .set("起终点：东门"),
    cutoff: .clear,
    segmentDistance: .clear,
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .clear,
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
check(
    RouteFacts.displayWaypoint(editorStart, route: combinedOnEnd).name == "起终点：东门",
    "a stored title is shown as typed"
)

let finishGPX = """
<gpx><wpt lat="0" lon="0.01"><name>CP1</name><cmt>关门 09:00</cmt></wpt>
<wpt lat="0" lon="0.02"><name>CP2</name></wpt>
<trk><name>中段</name><trkseg>
  <trkpt lat="0" lon="0"><ele>100</ele></trkpt>
  <trkpt lat="0" lon="0.01"><ele>160</ele></trkpt>
  <trkpt lat="0" lon="0.02"><ele>140</ele></trkpt>
  <trkpt lat="0" lon="0.03"><ele>200</ele></trkpt>
</trkseg></trk></gpx>
"""
let finishFile = RouteGPXStore.save(Data(finishGPX.utf8), routeID: "finish-gpx")
var gpxFinish = SavedRoute(
    id: "finish-gpx",
    name: "中段",
    points: finishLine,
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "CP1", latitude: 0, longitude: 0.01, elevation: nil, cutoff: "09:00"),
        RouteWaypoint(name: "CP2", latitude: 0, longitude: 0.02, elevation: nil)
    ],
    gpxFilename: finishFile
)
RouteFacts.applyFinish(
    &gpxFinish,
    cutoff: .set("21:00"),
    segmentDistance: .set(80),
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .set(90),
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
check(RouteGPXStore.load(filename: finishFile) == Data(finishGPX.utf8), "finish edits do not write the GPX")
check(gpxFinish.waypoints.map(\.name) == ["CP1", "CP2"], "finish apply does not rename stored waypoints")
check(gpxFinish.waypoints[0].cutoff == "09:00", "finish apply does not rewrite a waypoint cutoff")
check(gpxFinish.gpxFilename == finishFile, "finish apply keeps the file name")
check(gpxFinish.factOverrides?.finish?.cutoff == "21:00", "finish cutoff is saved on the route")
check(gpxFinish.factOverrides?.waypoints.isEmpty == true, "the GPX route does not gain a waypoint override")
RouteGPXStore.delete(filename: finishFile)

var namedEnd = SavedRoute(
    id: "finish-named",
    name: "同名",
    points: finishLine,
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "终点", latitude: 0, longitude: 0.01, elevation: nil, cutoff: "07:00"),
        RouteWaypoint(name: "CP2", latitude: 0, longitude: 0.02, elevation: nil)
    ]
)
let namedRows = RouteCheckpoints.progress(waypoints: namedEnd.waypoints, points: namedEnd.points)
let namedComputed = RouteCheckpoints.finish(waypoints: namedEnd.waypoints, points: namedEnd.points)
check(namedComputed != nil, "a waypoint named 终点 that is not the track end still has a finish card")
RouteFacts.applyWaypoint(
    &namedEnd,
    progress: namedRows[0],
    name: .set("终点改"),
    cutoff: .set("07:30"),
    segmentDistance: .set(111),
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .clear,
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
RouteFacts.applyFinish(
    &namedEnd,
    cutoff: .set("19:40"),
    segmentDistance: .set(222),
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .set(333),
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
check(RouteFacts.displayWaypoint(namedRows[0], route: namedEnd).name == "终点改", "the waypoint named 终点 keeps its own name")
check(RouteFacts.displayWaypoint(namedRows[0], route: namedEnd).cutoff == "07:30", "the waypoint named 终点 keeps its own cutoff")
near(RouteFacts.displayWaypoint(namedRows[0], route: namedEnd).segmentDistanceMeters, 111, 0.001, "the waypoint named 终点 keeps its own segment")
check(RouteFacts.displayFinish(namedComputed!, route: namedEnd).name == "终点", "the finish card does not take the waypoint name")
check(RouteFacts.displayFinish(namedComputed!, route: namedEnd).cutoff == "19:40", "the finish card keeps its own cutoff")
near(RouteFacts.displayFinish(namedComputed!, route: namedEnd).segmentDistanceMeters, 222, 0.001, "the finish card keeps its own segment")
near(RouteFacts.displayFinish(namedComputed!, route: namedEnd).cumulativeDistanceMeters, 333, 0.001, "the finish card keeps its own cumulative distance")
check(namedEnd.factOverrides?.waypoints.count == 1, "the same-name waypoint is one override row")
check(namedEnd.factOverrides?.waypoints.first?.sourceName == "终点", "the waypoint override still matches sourceName")
check(namedEnd.factOverrides?.finish?.cutoff == "19:40", "the finish slot is separate from that waypoint")
check(namedEnd.waypoints[0].name == "终点", "neither edit rewrites the GPX name")
let otherNamed = RouteFacts.displayWaypoint(namedRows[1], route: namedEnd)
check(otherNamed.name == "CP2", "the other waypoint is untouched")
check(otherNamed.cutoff == nil, "the other waypoint cutoff is untouched")
check(RouteFacts.cutoffLabel(otherNamed.cutoff) == "暂无关门时间", "the untouched waypoint still has no cutoff")

let finishJSON = """
{"id":"fin","name":"线","points":[{"latitude":0,"longitude":0,"altitude":100},{"latitude":0,"longitude":0.01,"altitude":160},{"latitude":0,"longitude":0.02,"altitude":140},{"latitude":0,"longitude":0.03,"altitude":200}],"kind":"gpx","waypoints":[{"name":"泉","latitude":0,"longitude":0.01}],"factOverrides":{"finish":{"cutoff":"19:00","cumulativeDistanceMeters":42},"waypoints":[{"latitude":0,"longitude":0.01,"sourceName":"泉","segmentDistanceMeters":5}]}}
""".data(using: .utf8)!
let decodedFinish = try! JSONDecoder().decode(SavedRoute.self, from: finishJSON)
check(decodedFinish.factOverrides?.finish?.cutoff == "19:00", "decoded finish cutoff")
near(decodedFinish.factOverrides?.finish?.cumulativeDistanceMeters ?? -1, 42, 0.001, "decoded finish cumulative")
check(decodedFinish.factOverrides?.finish?.segmentDistanceMeters == nil, "missing finish segment stays nil")
near(decodedFinish.factOverrides?.waypoints.first?.segmentDistanceMeters ?? -1, 5, 0.001, "decoded waypoint override stays separate")
check(decodedFinish.waypoints.first?.cutoff == nil, "decoded finish cutoff is not copied onto the waypoint")
let decodedRows = RouteCheckpoints.progress(waypoints: decodedFinish.waypoints, points: decodedFinish.points)
let decodedComputed = RouteCheckpoints.finish(waypoints: decodedFinish.waypoints, points: decodedFinish.points)
check(decodedComputed != nil, "decoded route still has a finish card")
check(RouteFacts.displayWaypoint(decodedRows[0], route: decodedFinish).cutoff == nil, "the waypoint does not display the finish cutoff")
near(RouteFacts.displayWaypoint(decodedRows[0], route: decodedFinish).segmentDistanceMeters, 5, 0.001, "the waypoint keeps its decoded segment")
check(RouteFacts.displayFinish(decodedComputed!, route: decodedFinish).cutoff == "19:00", "the finish card displays its own cutoff")
near(RouteFacts.displayFinish(decodedComputed!, route: decodedFinish).cumulativeDistanceMeters, 42, 0.001, "the finish card displays its own cumulative distance")
near(RouteFacts.displayFinish(decodedComputed!, route: decodedFinish).segmentDistanceMeters, decodedComputed!.segmentDistanceMeters, 0.01, "a missing finish segment stays computed")
check(RouteFacts.displayFinish(decodedComputed!, route: decodedFinish).name == "终点", "decoded finish title")

let shortTicks = ElevationProfileAxis.marks(for: midRoute)
check(shortTicks.map(\.id) == ["0", "finish"], "a short route only marks the start and finish \(shortTicks.map(\.id))")
check(shortTicks.first?.name == "0", "the first tick is 0")
check(shortTicks.last?.name == Format.kilometers(wholeDistance), "the finish tick uses Format.kilometers \(shortTicks.last?.name ?? "")")
near(shortTicks.last?.fraction ?? -1, 1, 0.000001, "the finish tick sits at the end")

let longTicks = ElevationProfileAxis.distanceTicks(totalMeters: 33_500)
check(
    longTicks.map(\.name) == ["0", "5", "10", "15", "20", "25", "30", Format.kilometers(33_500)],
    "long routes mark every 5 km plus the finish \(longTicks.map(\.name))"
)
check(longTicks.map(\.id).contains("finish"), "the finish tick is always present")
near(longTicks[1].distanceMeters, 5000, 0.001, "the first step is 5 km")
check(
    ElevationProfileAxis.distanceTicks(totalMeters: 5200).map(\.name) == ["0", Format.kilometers(5200)],
    "a tick within 500 m of the finish is dropped \(ElevationProfileAxis.distanceTicks(totalMeters: 5200).map(\.name))"
)
check(ElevationProfileAxis.distanceTicks(totalMeters: 0).isEmpty, "no ticks without distance")
check(ElevationProfileAxis.marks(for: bareRoute).map(\.id) == ["0", "finish"], "no waypoints still marks 0 and the finish")

let axisCheckpoints = ElevationProfileAxis.checkpoints(for: midRoute)
check(axisCheckpoints.map(\.name) == ["CP1", "CP2", "终点"], "checkpoint callouts follow the segment cards \(axisCheckpoints.map(\.name))")
near(axisCheckpoints[0].distanceMeters, midRows[0].distanceMeters, 0.01, "CP1 cumulative matches the card")
near(axisCheckpoints[0].nextDistanceMeters ?? -1, midRows[1].distanceMeters - midRows[0].distanceMeters, 0.01, "CP1 next distance reaches CP2")
near(axisCheckpoints[1].nextDistanceMeters ?? -1, wholeDistance - midRows[1].distanceMeters, 0.01, "CP2 next distance reaches the finish")
check(axisCheckpoints.last?.nextDistanceMeters == nil, "the finish has no next station")
check(ElevationProfileAxis.checkpoints(for: bareRoute).isEmpty, "no waypoints means no checkpoint callouts")
check(
    !ElevationProfileAxis.hidesLeader(for: axisCheckpoints[0]),
    "mid-route CP1 keeps its elevation leader"
)
check(
    !ElevationProfileAxis.hidesLeader(for: axisCheckpoints[1]),
    "mid-route CP2 keeps its elevation leader"
)
check(
    ElevationProfileAxis.hidesLeader(for: axisCheckpoints[2]),
    "synthetic finish hides the elevation leader"
)

let endedCheckpoints = ElevationProfileAxis.checkpoints(for: endedRoute)
check(endedCheckpoints.map(\.name) == ["CP1", "终点站"], "an ending waypoint is a normal callout \(endedCheckpoints.map(\.name))")
check(endedCheckpoints.last?.nextDistanceMeters == nil, "the last real waypoint has no next station when it is the end")
check(
    ElevationProfileAxis.hidesLeader(for: endedCheckpoints[1]),
    "a waypoint on the track end hides the elevation leader"
)
check(
    !ElevationProfileAxis.hidesLeader(for: endedCheckpoints[0]),
    "a mid-route waypoint on an ending route keeps its leader"
)

// Equirectangular meters at the equator: longitude degrees = meters / 111_320.
func axisLongitude(_ meters: Double) -> Double { meters / 111_320 }
let edgeMeters = [0.0, 4.0, 20.0, 500.0, 996.0, 1000.0]
let edgeLine = edgeMeters.map { point(0, axisLongitude($0), 10) }
let edgeRoute = SavedRoute(
    id: "axis-edge",
    name: "边界",
    points: edgeLine,
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "起点", latitude: 0, longitude: axisLongitude(0), elevation: nil),
        RouteWaypoint(name: "几乎零", latitude: 0, longitude: axisLongitude(4), elevation: nil),
        RouteWaypoint(name: "近处", latitude: 0, longitude: axisLongitude(20), elevation: nil),
        RouteWaypoint(name: "中间", latitude: 0, longitude: axisLongitude(500), elevation: nil),
        RouteWaypoint(name: "几乎终点", latitude: 0, longitude: axisLongitude(996), elevation: nil)
    ]
)
let edgeRows = RouteCheckpoints.progress(waypoints: edgeRoute.waypoints, points: edgeRoute.points)
let edgeTotal = RouteStats.distance(edgeLine)
check(edgeRows.count == 5, "edge fixture snaps one row per waypoint")
check(Format.kilometers(edgeRows[0].distanceMeters) == "0.00", "the start formats as 0.00")
check(Format.kilometers(edgeRows[1].distanceMeters) == "0.00", "four meters still formats as 0.00")
check(Format.kilometers(edgeRows[2].distanceMeters) == "0.02", "twenty meters formats as 0.02")
check(Format.kilometers(edgeRows[3].distanceMeters) == "0.50", "five hundred meters formats as 0.50")
check(Format.kilometers(edgeRows[4].distanceMeters) == Format.kilometers(edgeTotal), "four meters short of the end formats as the total")
let edgeTicks = ElevationProfileAxis.marks(for: edgeRoute)
check(edgeTicks.map(\.id) == ["0", "finish"], "a 1 km route has no 5 km tick \(edgeTicks.map(\.id))")
check(edgeTicks.last?.name == Format.kilometers(edgeTotal), "the short finish tick uses Format.kilometers")
let edgeCheckpoints = ElevationProfileAxis.checkpoints(for: edgeRoute)
check(edgeCheckpoints.count == 5, "every snapped waypoint becomes a callout")
check(edgeCheckpoints.map(\.name).contains("中间"), "callouts keep waypoint names")
check(
    ElevationProfileAxis.hidesLeader(for: edgeCheckpoints[0]),
    "start callout hides the elevation leader"
)
check(
    !ElevationProfileAxis.hidesLeader(for: edgeCheckpoints[1]),
    "four meters from the start still keeps its elevation leader"
)
check(
    !ElevationProfileAxis.hidesLeader(for: edgeCheckpoints[3]),
    "middle callout keeps its elevation leader"
)
check(
    !ElevationProfileAxis.hidesLeader(for: edgeCheckpoints[4]),
    "four meters short of the end keeps its elevation leader"
)
near(edgeCheckpoints[4].fraction, 0.996, 0.001, "almost-end fraction stays under the hide threshold")

let sparseMarks = [
    ElevationAxisMark(id: "a", name: "甲", distanceMeters: 20, fraction: 0.2),
    ElevationAxisMark(id: "b", name: "乙", distanceMeters: 80, fraction: 0.8)
]
let sparseLabels = ElevationProfileAxis.labels(sparseMarks, plotWidth: 300, labelWidth: { _ in 20 })
check(sparseLabels.count == sparseMarks.count, "spaced labels keep every tick")
check(sparseLabels.map(\.lane) == [0, 0], "spaced labels stay on one line \(sparseLabels.map(\.lane))")
near(sparseLabels[0].tickFraction, 0.2, 0.000001, "spaced tick stays put")
near(sparseLabels[0].labelFraction, 0.2, 0.02, "spaced label sits on its tick")
near(sparseLabels[1].labelFraction, 0.8, 0.02, "the second spaced label sits on its tick")
let denseMarks = (0..<8).map { index in
    ElevationAxisMark(
        id: "c\(index)",
        name: "检查点\(index)",
        distanceMeters: Double(index) * 10,
        fraction: Double(index) / 7
    )
}
let denseLabels = ElevationProfileAxis.labels(denseMarks, plotWidth: 160, labelWidth: { Double($0.count) * 10 })
check(denseLabels.count == denseMarks.count, "dense labels are not dropped")
for (mark, label) in zip(denseMarks, denseLabels) {
    check(label.id == mark.id, "dense label keeps \(mark.id)")
    near(label.tickFraction, mark.fraction, 0.000001, "dense tick stays on \(mark.name)")
}
let kilometerMarks = [
    ElevationAxisMark(id: "a", name: "4.20", distanceMeters: 4200, fraction: 0.13),
    ElevationAxisMark(id: "b", name: "12.80", distanceMeters: 12800, fraction: 0.40),
    ElevationAxisMark(id: "c", name: "21.50", distanceMeters: 21500, fraction: 0.67)
]
let kilometerLabels = ElevationProfileAxis.labels(kilometerMarks, plotWidth: 260, labelWidth: { Double($0.count) * 6.5 })
check(kilometerLabels.map(\.lane) == [0, 0, 0], "short kilometer labels stay on one row \(kilometerLabels.map(\.lane))")
let crowdedMarks = [
    ElevationAxisMark(id: "a", name: "10.00", distanceMeters: 10000, fraction: 0.50),
    ElevationAxisMark(id: "b", name: "10.20", distanceMeters: 10200, fraction: 0.51)
]
let crowdedLabels = ElevationProfileAxis.labels(crowdedMarks, plotWidth: 260, labelWidth: { Double($0.count) * 6.5 })
check(crowdedLabels.map(\.lane) == [0, 1], "overlapping kilometer labels use another row \(crowdedLabels.map(\.lane))")

near(ElevationProfileLayout.contentWidth(totalKilometers: 5, viewport: 300), 300, 0.001, "short routes stay at the card width")
near(ElevationProfileLayout.contentWidth(totalKilometers: 32, viewport: 300), 32 * ElevationProfileLayout.pointsPerKilometer, 0.001, "long routes stretch past the card")
near(ElevationProfileLayout.contentWidth(totalKilometers: 0, viewport: 0), 1, 0.001, "empty viewport still has a floor")

check(RouteBandFit.contentSpanScale > 1 && RouteBandFit.contentSpanScale < 1.6, "band padding is tighter than the full-screen 1.6× box")
check(
    RouteBandFit.detailContentSpanScale > 1
        && RouteBandFit.detailContentSpanScale < RouteBandFit.contentSpanScale,
    "detail padding is tighter than the shared band scale"
)
check(RouteBandFit.contentSpan(latitudes: [], longitudes: []) == nil, "no span without points")
let onePoint = RouteBandFit.contentSpan(latitudes: [31.2], longitudes: [121.5])
check(onePoint?.latitudeDelta == RouteBandFit.minimumDelta, "a point keeps the small floor")
check(onePoint?.longitudeDelta == RouteBandFit.minimumDelta, "a point floor is both axes")
near(onePoint?.centerLatitude ?? 0, 31.2, 0.0000001, "point stays on its latitude")

let trackLat = 0.04
let trackLon = 0.18
let padded = RouteBandFit.contentSpan(
    latitudes: [31.0, 31.0 + trackLat],
    longitudes: [121.0, 121.0 + trackLon]
)
check(padded != nil, "a route has a content span")
if let padded {
    near(padded.latitudeDelta, trackLat * RouteBandFit.contentSpanScale, 0.0000001, "latitude pad is the modest scale, not 1.6×")
    near(padded.longitudeDelta, trackLon * RouteBandFit.contentSpanScale, 0.0000001, "longitude pad is the modest scale")
    near(padded.centerLatitude, 31.0 + trackLat / 2, 0.0000001, "content is centered on the track")
    near(padded.centerLongitude, 121.0 + trackLon / 2, 0.0000001, "content longitude is centered")
    check(padded.latitudeDelta < trackLat * 1.6, "this fit is tighter than GeoFit.region")
}
let detailPadded = RouteBandFit.contentSpan(
    latitudes: [31.0, 31.0 + trackLat],
    longitudes: [121.0, 121.0 + trackLon],
    padding: RouteBandFit.detailContentSpanScale
)
check(detailPadded != nil, "detail padding still spans the track")
if let detailPadded, let padded {
    near(
        detailPadded.latitudeDelta,
        trackLat * RouteBandFit.detailContentSpanScale,
        0.0000001,
        "detail latitude pad uses the tighter scale"
    )
    check(detailPadded.latitudeDelta < padded.latitudeDelta, "detail span is smaller than route-detail span")
}

let untouched = RouteSpan(centerLatitude: 31, centerLongitude: 121, latitudeDelta: 0.02, longitudeDelta: 0.05)
let noChrome = RouteBandFit.visibleRegion(
    content: untouched,
    viewWidth: 390,
    viewHeight: 844,
    topFraction: 0,
    bottomFraction: 0
)
check(noChrome == untouched, "no chrome leaves the content region alone")
let tinyChrome = RouteBandFit.visibleRegion(
    content: untouched,
    viewWidth: 390,
    viewHeight: 844,
    topFraction: 0.01,
    bottomFraction: 0.01
)
check(tinyChrome == untouched, "a sliver of chrome does not move the camera")

func bandEdges(_ camera: RouteSpan, top: Double, bottom: Double) -> (south: Double, north: Double) {
    let northEdge = camera.centerLatitude + camera.latitudeDelta / 2
    let southEdge = camera.centerLatitude - camera.latitudeDelta / 2
    return (southEdge + camera.latitudeDelta * bottom, northEdge - camera.latitudeDelta * top)
}

let wideContent = RouteSpan(centerLatitude: 31, centerLongitude: 121.4, latitudeDelta: 0.012, longitudeDelta: 0.096)
let wideTop = 118.0 / 844.0
let wideBottom = 280.0 / 844.0
let wideCamera = RouteBandFit.visibleRegion(
    content: wideContent,
    viewWidth: 390,
    viewHeight: 844,
    topFraction: wideTop,
    bottomFraction: wideBottom
)
let wideBand = bandEdges(wideCamera, top: wideTop, bottom: wideBottom)
let wideContentSouth = wideContent.centerLatitude - wideContent.latitudeDelta / 2
let wideContentNorth = wideContent.centerLatitude + wideContent.latitudeDelta / 2
check(wideContentSouth >= wideBand.south - 0.0000001, "wide route stays below the title bar")
check(wideContentNorth <= wideBand.north + 0.0000001, "wide route stays above the card")
near((wideBand.south + wideBand.north) / 2, wideContent.centerLatitude, 0.000001, "wide route is centered in the band, not high above the card")
near(wideCamera.longitudeDelta, wideContent.longitudeDelta, 0.000001, "a wide route fills the width of the band")
let wideWest = wideCamera.centerLongitude - wideCamera.longitudeDelta / 2
let wideEast = wideCamera.centerLongitude + wideCamera.longitudeDelta / 2
check(wideContent.centerLongitude - wideContent.longitudeDelta / 2 >= wideWest - 0.0000001, "wide route's west edge is on screen")
check(wideContent.centerLongitude + wideContent.longitudeDelta / 2 <= wideEast + 0.0000001, "wide route's east edge is on screen")

let tallContent = RouteSpan(centerLatitude: 31, centerLongitude: 121, latitudeDelta: 0.2, longitudeDelta: 0.01)
let tallCamera = RouteBandFit.visibleRegion(
    content: tallContent,
    viewWidth: 390,
    viewHeight: 844,
    topFraction: wideTop,
    bottomFraction: wideBottom
)
let tallBand = bandEdges(tallCamera, top: wideTop, bottom: wideBottom)
near(tallBand.north - tallBand.south, tallContent.latitudeDelta, 0.000001, "a tall route fills the band's height")
near((tallBand.south + tallBand.north) / 2, tallContent.centerLatitude, 0.000001, "a tall route is centered between the title and the card")
check(tallCamera.longitudeDelta > tallContent.longitudeDelta, "a tall route keeps horizontal room")

// Workout detail: positive bias shifts the track down within spare band room.
check(
    RouteBandFit.detailContentVerticalBias > 0.08 && RouteBandFit.detailContentVerticalBias < 0.25,
    "detail bias sits the track nearer the summary card"
)
let biasedCamera = RouteBandFit.visibleRegion(
    content: wideContent,
    viewWidth: 390,
    viewHeight: 844,
    topFraction: wideTop,
    bottomFraction: wideBottom,
    verticalBias: RouteBandFit.detailContentVerticalBias
)
check(biasedCamera.centerLatitude > wideCamera.centerLatitude, "downward bias moves the camera north")
let biasedBand = bandEdges(biasedCamera, top: wideTop, bottom: wideBottom)
near(biasedBand.north - biasedBand.south, wideBand.north - wideBand.south, 0.000001, "bias keeps the same band height")
check(
    (biasedBand.south + biasedBand.north) / 2 > wideContent.centerLatitude,
    "biased content center sits below the band midpoint"
)
check(
    wideContentSouth >= biasedBand.south - 0.0000001,
    "biased wide route still clears the summary card"
)

// Tall routes already fill the band: bias must not slide them under the card.
let tallBiased = RouteBandFit.visibleRegion(
    content: tallContent,
    viewWidth: 390,
    viewHeight: 844,
    topFraction: wideTop,
    bottomFraction: wideBottom,
    verticalBias: RouteBandFit.detailContentVerticalBias
)
near(tallBiased.centerLatitude, tallCamera.centerLatitude, 0.000001, "tall routes ignore unused downward bias")
let tallBiasedBand = bandEdges(tallBiased, top: wideTop, bottom: wideBottom)
let tallContentSouth = tallContent.centerLatitude - tallContent.latitudeDelta / 2
check(
    tallContentSouth >= tallBiasedBand.south - 0.0000001,
    "biased tall route stays above the summary card"
)

let unknownSize = RouteBandFit.visibleRegion(
    content: wideContent,
    viewWidth: 0,
    viewHeight: 0,
    topFraction: 0.2,
    bottomFraction: 0.4
)
near(unknownSize.longitudeDelta, wideContent.longitudeDelta, 0.0000001, "unknown size does not invent a width")
near(unknownSize.latitudeDelta, wideContent.latitudeDelta / 0.4, 0.000001, "unknown size still opens the latitude for the band")
let shiftedCenter = wideContent.centerLatitude - unknownSize.latitudeDelta * (0.4 - 0.2) / 2
near(unknownSize.centerLatitude, shiftedCenter, 0.000001, "unknown size shifts toward the open band")

let polar = RouteBandFit.visibleRegion(
    content: RouteSpan(centerLatitude: 80, centerLongitude: 20, latitudeDelta: 0.05, longitudeDelta: 0.05),
    viewWidth: 390,
    viewHeight: 844,
    topFraction: 0.2,
    bottomFraction: 0.3
)
near(polar.longitudeDelta, 0.05, 0.0000001, "near the pole the width stays put")

let clamped = RouteBandFit.visibleRegion(
    content: wideContent,
    viewWidth: 390,
    viewHeight: 844,
    topFraction: 0.6,
    bottomFraction: 0.5
)
check(clamped.latitudeDelta.isFinite && clamped.centerLatitude < 85, "a covered screen still has a camera")
check(clamped.latitudeDelta > wideContent.latitudeDelta, "clamped chrome still makes room for the route")

func kilometerLine(_ spacing: Double, count: Int = 20) -> [RouteKilometerLabels.Disc] {
    (1...count).map { kilometer in
        RouteKilometerLabels.disc(kilometer: kilometer, at: (x: Double(kilometer) * spacing, y: 80))
    }
}

let packed = RouteKilometerLabels.visible(discs: kilometerLine(12), avoiding: [])
let spread = RouteKilometerLabels.visible(discs: kilometerLine(80), avoiding: [])
check(!packed.isEmpty && packed.count < 20, "zoomed-out kilometers thin to a subset \(packed)")
check(spread == Array(1...20), "zoomed-in kilometers show every full marker \(spread)")
check(Set(packed).isSubset(of: Set(spread)), "zooming in only adds kilometer numbers")
check(packed.allSatisfy { (1...20).contains($0) }, "thinning does not invent a kilometer")
check(packed == packed.sorted(), "thinned kilometers stay in route order")
let packedAgain = RouteKilometerLabels.visible(discs: kilometerLine(12), avoiding: [])
check(packedAgain == packed, "the same zoom keeps the same kilometers")

let markerCount = RouteKilometers.markers(along: [point(0, 0, 1), point(0, 0.02, 2)]).count
let fromRoute = RouteKilometerLabels.visible(
    discs: (1...markerCount).map { RouteKilometerLabels.disc(kilometer: $0, at: (x: Double($0) * 10, y: 0)) },
    avoiding: []
)
check(fromRoute.allSatisfy { $0 <= markerCount && $0 >= 1 }, "no disc past the last full kilometer")
check(RouteKilometerLabels.visible(discs: [], avoiding: []).isEmpty, "no discs when the route has no full kilometer")

func liveLine(_ spacing: Double, count: Int = 20) -> [RouteKilometerLabels.Disc] {
    (1...count).map { kilometer in
        RouteKilometerLabels.trackDisc(kilometer: kilometer, at: (x: Double(kilometer) * spacing, y: 80))
    }
}

let liveDisc = RouteKilometerLabels.trackDisc(kilometer: 7, at: (x: 30, y: 40))
check(liveDisc.centerX == 30 && liveDisc.centerY == 40, "a live disc sits on the track point")
check(liveDisc.radius == 11, "a live disc is the same size as a route disc")
check(RouteKilometerLabels.newestFirst(discs: liveLine(80)) == Array(1...20), "a spread-out workout shows every kilometer")
let livePacked = RouteKilometerLabels.newestFirst(discs: liveLine(12))
check(livePacked.last == 20, "the newest kilometer always shows \(livePacked)")
check(livePacked.count > 1 && livePacked.count < 20, "a zoomed-out workout thins older kilometers \(livePacked)")
check(livePacked == livePacked.sorted(), "live kilometers stay in order")
let liveLaps = (1...6).map { kilometer in
    RouteKilometerLabels.trackDisc(kilometer: kilometer, at: (x: kilometer.isMultiple(of: 2) ? 200 : 100, y: 50))
}
check(RouteKilometerLabels.newestFirst(discs: liveLaps) == [5, 6], "laps keep the newest kilometer at each spot")
let liveStacked = (1...3).map { RouteKilometerLabels.trackDisc(kilometer: $0, at: (x: 10, y: 10)) }
check(RouteKilometerLabels.newestFirst(discs: liveStacked) == [3], "kilometers on one spot leave the newest")
check(RouteKilometerLabels.newestFirst(discs: []).isEmpty, "no live discs before the first kilometer")

let km3 = RouteKilometerLabels.disc(kilometer: 3, at: (x: 10, y: 40))
check(km3.radius == 11, "one digit disc is 22 points across")
near(km3.centerY, 40 - (11 + 12), 0.001, "the disc is lifted off the track")
let km12 = RouteKilometerLabels.disc(kilometer: 12, at: (x: 0, y: 0))
check(km12.radius == 13, "two digit disc is 26 points across")
let km100 = RouteKilometerLabels.disc(kilometer: 100, at: (x: 0, y: 30))
check(km100.radius == 16, "three digit disc is 32 points across")

let clear = kilometerLine(80)
let blockedCenter = clear.first { $0.kilometer == 8 }!
let coveringName = RouteKilometerLabels.Obstacle(
    minX: blockedCenter.centerX - 2,
    minY: blockedCenter.centerY - 2,
    maxX: blockedCenter.centerX + 30,
    maxY: blockedCenter.centerY + 2
)
let withCheckpoint = RouteKilometerLabels.visible(discs: clear, avoiding: [coveringName])
check(!withCheckpoint.contains(8), "a disc on a checkpoint name stays hidden")
check(withCheckpoint.contains(1) && withCheckpoint.contains(7) && withCheckpoint.contains(9), "neighbors of a covered disc stay")
check(withCheckpoint.allSatisfy { $0 != 8 }, "the hidden disc is not replaced with another number")

let samePoint = RouteKilometerLabels.disc(kilometer: 5, at: (x: 100, y: 100))
let nameBesideDot = RouteKilometerLabels.checkpointObstacle(dotX: 100, dotY: 100, labelWidth: 48)
let sameSpot = RouteKilometerLabels.visible(discs: [samePoint], avoiding: [nameBesideDot])
check(sameSpot == [5], "a disc lifted above its own checkpoint still shows")

check(RouteZoomBaseline.publishedMultiplier(
    fittedLatitude: 0.2,
    displayedLatitude: 0.4,
    userGesture: false,
    programmatic: true
) == nil, "the opening layout does not publish 0.5×")
check(RouteZoomBaseline.publishedMultiplier(
    fittedLatitude: 0.2,
    displayedLatitude: 0.4,
    userGesture: true,
    programmatic: true
) == nil, "our own camera change is not a pinch")
near(RouteZoomBaseline.publishedMultiplier(
    fittedLatitude: 0.2,
    displayedLatitude: 0.2,
    userGesture: true,
    programmatic: false
) ?? -1, 1, 0.000001, "matching spans are 1×")
near(RouteZoomBaseline.publishedMultiplier(
    fittedLatitude: 0.2,
    displayedLatitude: 0.1,
    userGesture: true,
    programmatic: false
) ?? -1, 2, 0.000001, "a pinch in doubles the multiplier")
near(RouteZoomBaseline.publishedMultiplier(
    fittedLatitude: 0.2,
    displayedLatitude: 2,
    userGesture: true,
    programmatic: false
) ?? -1, RouteZoomBaseline.minimum, 0.000001, "zoom out stops at 0.4×")
near(RouteZoomBaseline.publishedMultiplier(
    fittedLatitude: 0.2,
    displayedLatitude: 0.001,
    userGesture: true,
    programmatic: false
) ?? -1, RouteZoomBaseline.maximum, 0.000001, "zoom in stops at 16×")

var editable = SavedRoute(
    id: "reorder-route",
    name: "排序",
    points: [
        GeoPoint(latitude: 0, longitude: 0, altitude: 0, timestamp: nil),
        GeoPoint(latitude: 0, longitude: 0.01, altitude: 10, timestamp: nil),
        GeoPoint(latitude: 0, longitude: 0.02, altitude: 20, timestamp: nil),
        GeoPoint(latitude: 0, longitude: 0.03, altitude: 30, timestamp: nil),
        GeoPoint(latitude: 0, longitude: 0.04, altitude: 40, timestamp: nil)
    ],
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "A", latitude: 0, longitude: 0.01, elevation: 10),
        RouteWaypoint(name: "B", latitude: 0, longitude: 0.02, elevation: 20),
        RouteWaypoint(name: "C", latitude: 0, longitude: 0.03, elevation: 30)
    ]
)
let beforeNames = RouteCheckpoints.progress(waypoints: editable.waypoints, points: editable.points).map(\.name)
check(beforeNames == ["A", "B", "C"], "track order starts A B C \(beforeNames)")
RouteCheckpoints.applyProgressOrder(&editable, orderedIDs: [2, 0, 1])
let afterNames = RouteCheckpoints.progress(waypoints: editable.waypoints, points: editable.points).map(\.name)
check(afterNames == ["C", "A", "B"], "progress order remaps names along the track \(afterNames)")
near(editable.waypoints[0].longitude, 0.01, 0.000001, "first slot keeps the earliest track longitude")
near(editable.waypoints[1].longitude, 0.02, 0.000001, "second slot keeps the middle track longitude")

var growing = editable
let created = RouteCheckpoints.insert(&growing, name: "新点", cutoff: "12:00")
check(created != nil, "insert returns a progress row")
check(growing.waypoints.contains(where: { $0.name == "新点" && $0.cutoff == "12:00" }), "insert appends the named checkpoint")
check(growing.waypoints.count == editable.waypoints.count + 1, "insert adds one waypoint")

// A fact override on an unnamed checkpoint follows the checkpoint when the order changes.
let unnamedLine = (0..<5).map { GeoPoint(latitude: 0, longitude: Double($0) * 0.01, altitude: Double($0) * 10, timestamp: nil) }
var unnamed = SavedRoute(
    id: "reorder-unnamed",
    name: "无名",
    points: unnamedLine,
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "", latitude: 0, longitude: 0.01, elevation: 10),
        RouteWaypoint(name: "", latitude: 0, longitude: 0.02, elevation: 20),
        RouteWaypoint(name: "", latitude: 0, longitude: 0.03, elevation: 30)
    ]
)
let unnamedRows = RouteCheckpoints.progress(waypoints: unnamed.waypoints, points: unnamed.points)
check(unnamedRows.map(\.name) == ["CP1", "CP2", "CP3"], "unnamed checkpoints are numbered by position \(unnamedRows.map(\.name))")
RouteFacts.applyWaypoint(
    &unnamed,
    progress: unnamedRows[0],
    name: .clear,
    cutoff: .set("07:00"),
    segmentDistance: .clear,
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .clear,
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
RouteCheckpoints.applyProgressOrder(&unnamed, orderedIDs: [1, 0, 2])
let movedRows = RouteCheckpoints.progress(waypoints: unnamed.waypoints, points: unnamed.points)
check(RouteFacts.displayWaypoint(movedRows[0], route: unnamed).cutoff == nil, "the card that took the first slot does not inherit the override")
check(RouteFacts.displayWaypoint(movedRows[1], route: unnamed).cutoff == "07:00", "the unnamed override moved with its checkpoint")

// Two checkpoints with the same name keep their own overrides through a swap.
var twins = SavedRoute(
    id: "reorder-twins",
    name: "同名",
    points: unnamedLine,
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "泉", latitude: 0, longitude: 0.01, elevation: 10),
        RouteWaypoint(name: "泉", latitude: 0, longitude: 0.02, elevation: 20)
    ]
)
let twinRows = RouteCheckpoints.progress(waypoints: twins.waypoints, points: twins.points)
RouteFacts.applyWaypoint(
    &twins,
    progress: twinRows[0],
    name: .clear,
    cutoff: .set("08:00"),
    segmentDistance: .clear,
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .clear,
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
RouteFacts.applyWaypoint(
    &twins,
    progress: twinRows[1],
    name: .clear,
    cutoff: .set("09:00"),
    segmentDistance: .clear,
    segmentAscent: .clear,
    segmentDescent: .clear,
    cumulativeDistance: .clear,
    cumulativeAscent: .clear,
    cumulativeDescent: .clear
)
RouteCheckpoints.applyProgressOrder(&twins, orderedIDs: [1, 0])
let swappedRows = RouteCheckpoints.progress(waypoints: twins.waypoints, points: twins.points)
check(RouteFacts.displayWaypoint(swappedRows[0], route: twins).cutoff == "09:00", "the second twin's override moved to the first slot")
check(RouteFacts.displayWaypoint(swappedRows[1], route: twins).cutoff == "08:00", "the first twin's override moved to the second slot")

// On an out-and-back, a new checkpoint is found by identity even when an earlier one sits at the same place.
let loopLongitudes = [0.0, 0.01, 0.02, 0.01, 0.0]
var looped = SavedRoute(
    id: "insert-loop",
    name: "往返",
    points: loopLongitudes.enumerated().map { GeoPoint(latitude: 0, longitude: $0.element, altitude: Double($0.offset), timestamp: nil) },
    kind: .gpx,
    waypoints: [
        RouteWaypoint(name: "A", latitude: 0, longitude: 0.02, elevation: 2),
        RouteWaypoint(name: "B", latitude: 0, longitude: 0.01, elevation: 1)
    ]
)
let loopCreated = RouteCheckpoints.insert(&looped, name: "新点", cutoff: nil)
check(loopCreated?.name == "新点", "insert returns the new row, not the checkpoint at the same place \(loopCreated?.name ?? "nil")")
let duplicateName = RouteCheckpoints.insert(&looped, name: "A", cutoff: nil)
check(duplicateName?.name == "A 2", "a repeated name gets a suffix so overrides stay separate \(duplicateName?.name ?? "nil")")

let methodRoute = SavedRoute(
    id: "method",
    name: "法",
    points: [point(0, 0, 1), point(0, 0.01, 2)],
    kind: .gpx,
    climbMethod: .smoothed
)
let methodAgain = try! JSONDecoder().decode(SavedRoute.self, from: JSONEncoder().encode(methodRoute))
check(methodAgain.climbMethod == .smoothed, "climb method round-trips")

func east(_ index: Int, _ altitude: Double) -> GeoPoint {
    point(30.25, 120.10 + Double(index) * 0.00005, altitude)
}
var smoothHill: [GeoPoint] = []
var spikedHill: [GeoPoint] = []
for index in 0..<240 {
    let rise = index <= 120 ? Double(index) : Double(240 - index)
    smoothHill.append(east(index, rise))
    let spike = index % 2 == 0 ? 18.0 : -18.0
    spikedHill.append(east(index, rise + spike))
}
check(RouteClimb.choose(along: smoothHill) == .step, "a smooth hill keeps the 3m step")
check(RouteClimb.choose(along: spikedHill) == .smoothed, "altitude spikes choose the smoothed profile")
let spikedStep = RouteStats.ascent(spikedHill)
let spikedSmooth = RouteStats.ascent(spikedHill, method: .smoothed)
check(spikedStep > spikedSmooth * 2, "the 3m gate counts the spikes \(spikedStep) vs \(spikedSmooth)")
near(spikedSmooth, 120, 30, "smoothed climb follows the hill")
near(RouteStats.descent(spikedHill, method: .smoothed), 120, 30, "smoothed descent follows the hill")
let crest = RouteWaypoint(
    name: "顶",
    latitude: 30.25,
    longitude: 120.10 + 120 * 0.00005,
    elevation: nil
)
let spikedRoute = SavedRoute(
    id: "spike",
    name: "刺",
    points: spikedHill,
    kind: .gpx,
    waypoints: [crest],
    climbMethod: .smoothed
)
let spikedRows = RouteCheckpoints.progress(
    waypoints: spikedRoute.waypoints,
    points: spikedHill,
    method: .smoothed
)
check(spikedRows.count == 1, "spiked hill has one checkpoint")
near(RouteFacts.displayTotals(spikedRoute).ascentMeters, spikedSmooth, 0.001, "detail totals use the route method")
if let finish = RouteCheckpoints.finish(waypoints: spikedRoute.waypoints, points: spikedHill, method: .smoothed) {
    near(
        spikedRows[0].segmentAscentMeters + finish.segmentAscentMeters,
        spikedSmooth,
        0.001,
        "segment climbs add to the smoothed total"
    )
    near(finish.ascentMeters, spikedSmooth, 0.001, "finish cumulative climb is the smoothed total")
} else {
    check(false, "spiked hill has a finish segment")
}

if failures.isEmpty {
    print("route-checkpoint-check ok")
} else {
    for failure in failures {
        print("FAIL \(failure)")
    }
    exit(1)
}
