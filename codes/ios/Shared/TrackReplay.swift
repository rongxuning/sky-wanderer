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

    /// Playback duration from path length. About 1.2 s per km, clamped 6…14 s.
    static func durationSeconds(distanceMeters: Double) -> Double {
        let raw = max(0, distanceMeters) / 1000 * 1.2
        return min(14, max(6, raw))
    }

    /// Route points from the start through `meters`, ending on an interpolated vertex.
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
                let fraction = min(1, max(0, (meters - traveled) / length))
                points.append(interpolate(start, end, fraction))
                return points
            }
            points.append(end)
            traveled += length
        }
        return route
    }

    /// Point and heading at path distance `meters`.
    static func point(
        along route: [GeoPoint],
        meters: Double
    ) -> (point: GeoPoint, courseDegrees: Double?)? {
        guard let first = route.first else { return nil }
        guard route.count >= 2 else { return (first, nil) }
        if meters <= 0 {
            return (first, course(from: route[0], to: route[1]))
        }
        var traveled = 0.0
        for index in 1..<route.count {
            let start = route[index - 1]
            let end = route[index]
            let length = RouteStats.metersBetween(start, end)
            guard length.isFinite, length > 0 else { continue }
            if traveled + length >= meters - 0.000_000_1 {
                let fraction = min(1, max(0, (meters - traveled) / length))
                return (interpolate(start, end, fraction), course(from: start, to: end))
            }
            traveled += length
        }
        let last = route[route.count - 1]
        let previous = route[route.count - 2]
        return (last, course(from: previous, to: last))
    }

    private static func interpolate(_ start: GeoPoint, _ end: GeoPoint, _ fraction: Double) -> GeoPoint {
        GeoPoint(
            latitude: start.latitude + (end.latitude - start.latitude) * fraction,
            longitude: start.longitude + (end.longitude - start.longitude) * fraction,
            altitude: start.altitude + (end.altitude - start.altitude) * fraction,
            timestamp: start.timestamp
        )
    }

    private static func course(from start: GeoPoint, to end: GeoPoint) -> Double? {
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
