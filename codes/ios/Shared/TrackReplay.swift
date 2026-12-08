import Foundation

#if canImport(CoreLocation)
import CoreLocation
#endif

/// Progressive track playback for the workout-detail map.
/// Progress is a 0…1 fraction of path length (same meters as `RouteStats.distance`).
enum TrackReplay {
    /// Meters the cursor must leave the start before the 起 pin appears.
    static let startRevealMeters: Double = 20

    struct Frame: Equatable {
        /// Polyline drawn so far. Empty until the cursor has moved enough for two points.
        var drawnRoute: [GeoPoint]
        /// Runner puck. Nil once the replay has finished.
        var cursor: GeoPoint?
        /// Degrees clockwise from true north, or nil when heading is unknown.
        var courseDegrees: Double?
        var showsStart: Bool
        var showsEnd: Bool
        var traveledMeters: Double
        var finished: Bool
    }

    /// One map frame for `progress` clamped to 0…1.
    static func frame(
        route: [GeoPoint],
        progress: Double,
        startRevealMeters: Double = startRevealMeters
    ) -> Frame {
        guard route.count >= 2 else {
            return Frame(
                drawnRoute: [],
                cursor: route.first,
                courseDegrees: nil,
                showsStart: false,
                showsEnd: false,
                traveledMeters: 0,
                finished: false
            )
        }
        let total = RouteStats.distance(route)
        let clamped = min(1, max(0, progress))
        if total <= 1 {
            let done = clamped >= 1
            return Frame(
                drawnRoute: done ? route : [],
                cursor: done ? nil : route.first,
                courseDegrees: nil,
                showsStart: done,
                showsEnd: done,
                traveledMeters: done ? total : 0,
                finished: done
            )
        }
        let meters = clamped * total
        let finished = clamped >= 1 - 0.000_000_1
        if finished {
            return Frame(
                drawnRoute: route,
                cursor: nil,
                courseDegrees: nil,
                showsStart: true,
                showsEnd: true,
                traveledMeters: total,
                finished: true
            )
        }
        let sample = point(along: route, meters: meters)
        let drawn = prefix(along: route, meters: meters)
        return Frame(
            drawnRoute: drawn.count >= 2 ? drawn : [],
            cursor: sample?.point ?? route.first,
            courseDegrees: sample?.courseDegrees,
            showsStart: meters >= startRevealMeters,
            showsEnd: false,
            traveledMeters: meters,
            finished: false
        )
    }

    /// Kilometer discs whose path distance has already been reached.
    static func revealedKilometers(
        _ markers: [KilometerMarker],
        traveledMeters: Double
    ) -> [KilometerMarker] {
        markers.filter { $0.distanceMeters <= traveledMeters + 0.5 }
    }

    /// Playback duration from path length. About 1.8 s per km, clamped 9…20 s.
    static func durationSeconds(distanceMeters: Double) -> Double {
        let raw = max(0, distanceMeters) / 1000 * 1.8
        return min(20, max(9, raw))
    }

    /// Max chord length while building a progressive stroke. Long GPS hops get
    /// subdivided so the growing tip advances continuously instead of jumping.
    static let drawStepMeters: Double = 4

    /// Route points from the start through `meters`, ending on an interpolated vertex.
    /// Intermediate vertices are densified so MapKit draws a continuous tip.
    static func prefix(along route: [GeoPoint], meters: Double) -> [GeoPoint] {
        guard route.count >= 2 else { return Array(route.prefix(1)) }
        if meters <= 0 { return [route[0]] }
        var traveled = 0.0
        var points: [GeoPoint] = [route[0]]
        for index in 1..<route.count {
            let start = route[index - 1]
            let end = route[index]
            let length = RouteStats.metersBetween(start, end)
            guard length.isFinite, length > 0 else {
                points.append(end)
                continue
            }
            if traveled + length >= meters - 0.000_000_1 {
                let remain = meters - traveled
                appendDensified(from: start, to: end, length: length, throughMeters: remain, onto: &points)
                return points
            }
            appendDensified(from: start, to: end, length: length, throughMeters: length, onto: &points)
            traveled += length
        }
        return route
    }

    /// Appends points along `start`→`end` up to `throughMeters`, stepping by `drawStepMeters`.
    private static func appendDensified(
        from start: GeoPoint,
        to end: GeoPoint,
        length: Double,
        throughMeters: Double,
        onto points: inout [GeoPoint]
    ) {
        let capped = min(length, max(0, throughMeters))
        guard capped > 0.000_000_1 else { return }
        if capped >= length - 0.000_000_1 {
            let steps = max(1, Int((length / drawStepMeters).rounded(.down)))
            if steps > 1 {
                for step in 1..<steps {
                    let fraction = Double(step) / Double(steps)
                    let sample = interpolate(start, end, fraction)
                    if let last = points.last, nearlySame(last, sample) { continue }
                    points.append(sample)
                }
            }
            if let last = points.last, nearlySame(last, end) { return }
            points.append(end)
            return
        }
        let steps = max(1, Int((capped / drawStepMeters).rounded(.up)))
        for step in 1...steps {
            let meters = min(capped, Double(step) * (capped / Double(steps)))
            let fraction = meters / length
            let sample = interpolate(start, end, fraction)
            if let last = points.last, nearlySame(last, sample) { continue }
            points.append(sample)
        }
    }

    private static func nearlySame(_ a: GeoPoint, _ b: GeoPoint) -> Bool {
        abs(a.latitude - b.latitude) < 0.000_000_1
            && abs(a.longitude - b.longitude) < 0.000_000_1
    }

    /// Point and heading at path distance `meters`.
    static func point(
        along route: [GeoPoint],
        meters: Double
    ) -> (point: GeoPoint, courseDegrees: Double?)? {
        guard let first = route.first else { return nil }
        guard route.count >= 2 else { return (first, nil) }
        if meters <= 0 {
            return (first, headingDegrees(from: route[0], to: route[1]))
        }
        var traveled = 0.0
        for index in 1..<route.count {
            let start = route[index - 1]
            let end = route[index]
            let length = RouteStats.metersBetween(start, end)
            guard length.isFinite, length > 0 else { continue }
            if traveled + length >= meters - 0.000_000_1 {
                let fraction = min(1, max(0, (meters - traveled) / length))
                return (interpolate(start, end, fraction), headingDegrees(from: start, to: end))
            }
            traveled += length
        }
        let last = route[route.count - 1]
        let previous = route[route.count - 2]
        return (last, headingDegrees(from: previous, to: last))
    }

    private static func interpolate(_ start: GeoPoint, _ end: GeoPoint, _ fraction: Double) -> GeoPoint {
        GeoPoint(
            latitude: start.latitude + (end.latitude - start.latitude) * fraction,
            longitude: start.longitude + (end.longitude - start.longitude) * fraction,
            altitude: start.altitude + (end.altitude - start.altitude) * fraction,
            timestamp: start.timestamp
        )
    }

    static func headingDegrees(from start: GeoPoint, to end: GeoPoint) -> Double? {
        let dLat = end.latitude - start.latitude
        let dLon = end.longitude - start.longitude
        guard abs(dLat) > 0.000_000_1 || abs(dLon) > 0.000_000_1 else { return nil }
        let midLat = (start.latitude + end.latitude) * 0.5 * .pi / 180
        let north = dLat * 111_320
        let east = dLon * 111_320 * cos(midLat)
        var degrees = atan2(east, north) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        return degrees
    }
}

/// Clips a cumulative-meter polyline to the distance the replay cursor has reached.
/// The map strokes this cut and parks the avatar on the same tip, so the line cannot lag behind.
enum TrackReveal {
    struct Cut: Equatable {
        /// Leading vertices that lie on the revealed path.
        /// When `tip` is nil, stroke exactly these vertices.
        /// When `tip` is set, stroke them and blend from the last toward the next vertex.
        var included: Int
        var tip: Double?
    }

    /// `meters` is path distance at each vertex, starting at 0.
    /// Returns nil while `limit` is still on the first vertex, so nothing is stroked ahead of a stationary cursor.
    static func cut(meters: [Double], limit: Double) -> Cut? {
        guard meters.count >= 2, limit.isFinite else { return nil }
        if !(limit > meters[0]) { return nil }
        let lastIndex = meters.count - 1
        if limit >= meters[lastIndex] {
            return Cut(included: meters.count, tip: nil)
        }
        var index = 1
        while index < lastIndex, meters[index] < limit {
            index += 1
        }
        let start = meters[index - 1]
        let end = meters[index]
        let span = end - start
        guard span > 0 else {
            return Cut(included: min(meters.count, index + 1), tip: nil)
        }
        let tip = (limit - start) / span
        if tip <= 0.000_000_1 {
            return Cut(included: index, tip: nil)
        }
        if tip >= 1 - 0.000_000_1 {
            return Cut(included: min(meters.count, index + 1), tip: nil)
        }
        return Cut(included: index, tip: tip)
    }
}
