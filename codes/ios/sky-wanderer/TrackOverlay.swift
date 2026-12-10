import MapKit
import UIKit

enum TrackPaint {
    /// Sky primary `#1E88FE`. Start, live, record, library, and share.
    static let primary = UIColor(red: 30.0 / 255, green: 136.0 / 255, blue: 254.0 / 255, alpha: 1)
    /// Record-list thumbnail track `#1E7DD6`.
    static let recordList = UIColor(red: 30.0 / 255, green: 125.0 / 255, blue: 214.0 / 255, alpha: 1)
    /// Planned line on the live map, so it stays distinct from the recording.
    static let planned = UIColor(red: 142.0 / 255, green: 142.0 / 255, blue: 147.0 / 255, alpha: 1)
    static let casing = UIColor.white.withAlphaComponent(0.92)
    static let casingPoints: CGFloat = 8
    static let solidInnerPoints: CGFloat = 4.5
    /// List stroke; no white casing so the blue reads as one solid line.
    static let recordListInnerPoints: CGFloat = 5
    static let recordListCasingPoints: CGFloat = 0
    static let elevationInnerPoints: CGFloat = 4
    static let paceInnerPoints: CGFloat = 4.5
}

enum TrackStyle {
    case solid(UIColor)
    /// Record-list thumbnail: `#1E7DD6` stroke without a white casing.
    case recordList
    /// Route detail. Green (0.18, 0.78, 0.22) → yellow → red on this route's own altitudes.
    case elevation
    /// Workout detail. Zone palette on this route's own pace, soft-blended between stops.
    case pace
}

struct ElevationTrackRun {
    var coordinates: [CLLocationCoordinate2D]
    /// Path distance from the start of the route, one entry per coordinate.
    /// Empty asks the overlay to measure the coordinates itself.
    var meters: [Double] = []
    var color: UIColor
}

enum ElevationTrack {
    private static let steps = 48

    static func make(points: [GeoPoint]) -> [ElevationTrackRun] {
        guard points.count >= 2, let bounds = ElevationScale.bounds(points) else { return [] }
        let vertices = coloredVertices(points, bounds: bounds)
        guard let first = vertices.first else { return [] }
        var runs: [ElevationTrackRun] = []
        var coordinates: [CLLocationCoordinate2D] = [first.coordinate]
        var runBucket = first.bucket
        func flush() {
            guard coordinates.count >= 2 else { return }
            runs.append(ElevationTrackRun(coordinates: coordinates, color: color(for: runBucket)))
        }
        for vertex in vertices.dropFirst() {
            if vertex.bucket != runBucket {
                flush()
                coordinates = [coordinates.last ?? vertex.coordinate, vertex.coordinate]
                runBucket = vertex.bucket
            } else {
                coordinates.append(vertex.coordinate)
            }
        }
        flush()
        return runs
    }

    private static func coloredVertices(
        _ points: [GeoPoint],
        bounds: (low: Double, high: Double)
    ) -> [(coordinate: CLLocationCoordinate2D, bucket: Int)] {
        var vertices: [(coordinate: CLLocationCoordinate2D, bucket: Int)] = []
        vertices.append((points[0].coordinate, bucket(points[0].altitude, bounds: bounds)))
        for index in 1..<points.count {
            let previous = points[index - 1]
            let point = points[index]
            let from = bucket(previous.altitude, bounds: bounds)
            let to = bucket(point.altitude, bounds: bounds)
            let gap = abs(to - from)
            if gap > 1 {
                for step in 1..<gap {
                    let fraction = Double(step) / Double(gap)
                    let altitude = previous.altitude + (point.altitude - previous.altitude) * fraction
                    vertices.append((interpolate(previous, point, fraction), bucket(altitude, bounds: bounds)))
                }
            }
            vertices.append((point.coordinate, to))
        }
        return vertices
    }

    private static func interpolate(_ start: GeoPoint, _ end: GeoPoint, _ fraction: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: start.latitude + (end.latitude - start.latitude) * fraction,
            longitude: start.longitude + (end.longitude - start.longitude) * fraction
        )
    }

    private static func bucket(_ altitude: Double, bounds: (low: Double, high: Double)) -> Int {
        let unit = ElevationScale.unit(altitude: altitude, low: bounds.low, high: bounds.high)
        let index = Int((unit * Double(steps - 1)).rounded())
        return min(steps - 1, max(0, index))
    }

    private static func color(for bucket: Int) -> UIColor {
        let unit = Double(bucket) / Double(max(steps - 1, 1))
        let rgb = ElevationScale.rgb(unit: unit)
        return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }
}

enum PaceTrack {
    private static let steps = 48

    static func make(points: [GeoPoint]) -> [ElevationTrackRun] {
        let paces = vertexPaces(points)
        guard points.count >= 2, paces.count == points.count,
              paces.contains(where: { $0 != nil }) else { return [] }
        let vertices = coloredVertices(points, paces: paces)
        guard let first = vertices.first else { return [] }
        var runs: [ElevationTrackRun] = []
        var coordinates: [CLLocationCoordinate2D] = [first.coordinate]
        var meters: [Double] = [first.meters]
        var runBucket = first.bucket
        func flush() {
            guard coordinates.count >= 2 else { return }
            runs.append(ElevationTrackRun(coordinates: coordinates, meters: meters, color: color(for: runBucket)))
        }
        for vertex in vertices.dropFirst() {
            if vertex.bucket != runBucket {
                flush()
                coordinates = [coordinates.last ?? vertex.coordinate, vertex.coordinate]
                meters = [meters.last ?? vertex.meters, vertex.meters]
                runBucket = vertex.bucket
            } else {
                coordinates.append(vertex.coordinate)
                meters.append(vertex.meters)
            }
        }
        flush()
        return runs
    }

    /// Pace at each vertex from the adjacent timestamped segment. Missing times stay nil.
    private static func vertexPaces(_ points: [GeoPoint]) -> [Double?] {
        guard points.count >= 2 else { return Array(repeating: nil, count: points.count) }
        var segmentPace: [Double?] = Array(repeating: nil, count: max(points.count - 1, 0))
        for index in 1..<points.count {
            guard let start = points[index - 1].timestamp,
                  let end = points[index].timestamp else { continue }
            let dt = end.timeIntervalSince(start)
            let meters = RouteStats.metersBetween(points[index - 1], points[index])
            guard dt > 0, meters > 1 else { continue }
            let pace = dt / (meters / 1_000)
            guard pace.isFinite, pace > 0, pace < 3_600 else { continue }
            segmentPace[index - 1] = pace
        }
        var paces: [Double?] = Array(repeating: nil, count: points.count)
        for index in points.indices {
            if index > 0, let pace = segmentPace[index - 1] {
                paces[index] = pace
            } else if index < segmentPace.count, let pace = segmentPace[index] {
                paces[index] = pace
            }
        }
        // Fill gaps from the nearest known pace so the stroke stays continuous.
        var last: Double?
        for index in paces.indices {
            if let pace = paces[index] {
                last = pace
            } else if let last {
                paces[index] = last
            }
        }
        last = nil
        for index in paces.indices.reversed() {
            if let pace = paces[index] {
                last = pace
            } else if let last {
                paces[index] = last
            }
        }
        return paces
    }

    private static func coloredVertices(
        _ points: [GeoPoint],
        paces: [Double?]
    ) -> [(coordinate: CLLocationCoordinate2D, bucket: Int, meters: Double)] {
        var vertices: [(coordinate: CLLocationCoordinate2D, bucket: Int, meters: Double)] = []
        /// Fallback stays in Z1 (有氧基础) when a vertex still has no pace.
        func pace(at index: Int) -> Double {
            paces[index] ?? PaceScale.edges()[0]
        }
        var traveled = 0.0
        vertices.append((points[0].coordinate, PaceScale.bucket(pace: pace(at: 0), steps: steps), 0))
        for index in 1..<points.count {
            let previous = points[index - 1]
            let point = points[index]
            let segment = RouteStats.metersBetween(previous, point)
            let length = segment.isFinite && segment > 0 ? segment : 0
            let fromPace = pace(at: index - 1)
            let toPace = pace(at: index)
            let from = PaceScale.bucket(pace: fromPace, steps: steps)
            let to = PaceScale.bucket(pace: toPace, steps: steps)
            let gap = abs(to - from)
            if gap > 1 {
                for step in 1..<gap {
                    let fraction = Double(step) / Double(gap)
                    let blended = fromPace + (toPace - fromPace) * fraction
                    vertices.append((
                        interpolate(previous, point, fraction),
                        PaceScale.bucket(pace: blended, steps: steps),
                        traveled + length * fraction
                    ))
                }
            }
            traveled += length
            vertices.append((point.coordinate, to, traveled))
        }
        return vertices
    }

    private static func interpolate(_ start: GeoPoint, _ end: GeoPoint, _ fraction: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: start.latitude + (end.latitude - start.latitude) * fraction,
            longitude: start.longitude + (end.longitude - start.longitude) * fraction
        )
    }

    private static func color(for bucket: Int) -> UIColor {
        let last = Double(max(steps - 1, 1))
        let zoneIndex = Double(bucket) / last * Double(PaceRGB.stops.count - 1)
        let stops = PaceRGB.stops
        let floored = Int(zoneIndex.rounded(.down))
        let rgb: PaceRGB
        if floored >= stops.count - 1 {
            rgb = stops[stops.count - 1]
        } else if floored < 0 {
            rgb = stops[0]
        } else {
            let fraction = zoneIndex - Double(floored)
            rgb = fraction <= 0
                ? stops[floored]
                : stops[floored].mixed(with: stops[floored + 1], fraction: fraction)
        }
        return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }
}

/// White casing plus an inner stroke. MapKit polylines cannot pair those, so every
/// phone map uses this overlay, including the system-map fallback.
final class TrackOverlay: NSObject, MKOverlay {
    struct Run {
        var mapPoints: [MKMapPoint]
        var meters: [Double]
        var color: UIColor
        var bounds: MKMapRect
    }

    struct Sample {
        var coordinate: CLLocationCoordinate2D
        var courseDegrees: Double?
    }

    private(set) var casing: [MKMapPoint]
    /// Path meters along `casing`. Replay clips the stroke with these instead of rebuilding the line.
    private(set) var casingMeters: [Double]
    private(set) var runs: [Run]
    let innerWidth: CGFloat
    let casingWidth: CGFloat
    private(set) var boundingMapRect: MKMapRect
    private(set) var coordinate: CLLocationCoordinate2D
    /// Solid strokes can grow in place during track replay without remove/add flicker.
    let isSolid: Bool
    /// 0…1 draws the pace (or solid) stroke from the start through this fraction of the path.
    /// Nil draws the whole track. The avatar uses `sample(atFraction:)` so it sits on the same tip.
    var revealFraction: Double?

    init(points: [GeoPoint], style: TrackStyle, lockedBounds: MKMapRect? = nil) {
        let source = points.filter { $0.latitude.isFinite && $0.longitude.isFinite }
        let measured = Self.cumulativeMeters(source)
        var built: [ElevationTrackRun]
        switch style {
        case .solid(let color):
            innerWidth = TrackPaint.solidInnerPoints
            casingWidth = TrackPaint.casingPoints
            isSolid = true
            if source.count >= 2 {
                built = [ElevationTrackRun(coordinates: source.map(\.coordinate), meters: measured, color: color)]
            } else {
                built = []
            }
        case .recordList:
            innerWidth = TrackPaint.recordListInnerPoints
            casingWidth = TrackPaint.recordListCasingPoints
            isSolid = false
            if source.count >= 2 {
                built = [ElevationTrackRun(coordinates: source.map(\.coordinate), meters: measured, color: TrackPaint.recordList)]
            } else {
                built = []
            }
        case .elevation:
            innerWidth = TrackPaint.elevationInnerPoints
            casingWidth = TrackPaint.casingPoints
            isSolid = false
            built = ElevationTrack.make(points: source)
            if built.isEmpty, source.count >= 2 {
                let rgb = ElevationRGB.mid
                built = [
                    ElevationTrackRun(
                        coordinates: source.map(\.coordinate),
                        meters: measured,
                        color: UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
                    )
                ]
            }
        case .pace:
            innerWidth = TrackPaint.paceInnerPoints
            casingWidth = TrackPaint.casingPoints
            isSolid = false
            built = PaceTrack.make(points: source)
            if built.isEmpty, source.count >= 2 {
                built = [
                    ElevationTrackRun(
                        coordinates: source.map(\.coordinate),
                        meters: measured,
                        color: TrackPaint.primary
                    )
                ]
            }
        }
        let assembled = Self.assemble(source: source, measured: measured, built: built, lockedBounds: lockedBounds)
        casing = assembled.casing
        casingMeters = assembled.casingMeters
        runs = assembled.runs
        boundingMapRect = assembled.boundingMapRect
        coordinate = assembled.coordinate
        revealFraction = nil
        super.init()
    }

    /// Point on the casing at `fraction` of path length. Display-space, same tip the renderer strokes.
    func sample(atFraction fraction: Double) -> Sample? {
        guard let first = casing.first, casing.count >= 2, casingMeters.count == casing.count else {
            return casing.first.map { Sample(coordinate: $0.coordinate, courseDegrees: nil) }
        }
        let total = casingMeters[casingMeters.count - 1]
        let clamped = min(1, max(0, fraction))
        if clamped <= 0 || total <= 0 {
            return Sample(
                coordinate: first.coordinate,
                courseDegrees: Self.heading(from: first.coordinate, to: casing[1].coordinate)
            )
        }
        guard let cut = TrackReveal.cut(meters: casingMeters, limit: clamped * total) else {
            return Sample(
                coordinate: first.coordinate,
                courseDegrees: Self.heading(from: first.coordinate, to: casing[1].coordinate)
            )
        }
        if let tip = cut.tip, cut.included < casing.count {
            let start = casing[cut.included - 1]
            let end = casing[cut.included]
            return Sample(
                coordinate: Self.blend(start, end, tip).coordinate,
                courseDegrees: Self.heading(from: start.coordinate, to: end.coordinate)
            )
        }
        let index = min(casing.count - 1, max(0, cut.included - 1))
        let previous = max(0, index - 1)
        return Sample(
            coordinate: casing[index].coordinate,
            courseDegrees: Self.heading(from: casing[previous].coordinate, to: casing[index].coordinate)
        )
    }

    static func blend(_ start: MKMapPoint, _ end: MKMapPoint, _ fraction: Double) -> MKMapPoint {
        MKMapPoint(
            x: start.x + (end.x - start.x) * fraction,
            y: start.y + (end.y - start.y) * fraction
        )
    }

    private static func heading(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) -> Double? {
        TrackReplay.headingDegrees(
            from: GeoPoint(latitude: start.latitude, longitude: start.longitude, altitude: 0),
            to: GeoPoint(latitude: end.latitude, longitude: end.longitude, altitude: 0)
        )
    }

    static func cumulativeMeters(_ points: [GeoPoint]) -> [Double] {
        var meters: [Double] = []
        meters.reserveCapacity(points.count)
        var traveled = 0.0
        for index in points.indices {
            if index > 0 {
                let step = RouteStats.metersBetween(points[index - 1], points[index])
                if step.isFinite, step > 0 {
                    traveled += step
                }
            }
            meters.append(traveled)
        }
        return meters
    }

    /// Rewrites a solid stroke’s geometry and keeps `boundingMapRect` unchanged. MapKit
    /// reads the bounds only when the overlay is added, so callers must only use this
    /// when the new points stay inside the current rect.
    func updateSolid(points: [GeoPoint], color: UIColor) {
        guard isSolid else { return }
        let source = points.filter { $0.latitude.isFinite && $0.longitude.isFinite }
        let measured = Self.cumulativeMeters(source)
        let built: [ElevationTrackRun]
        if source.count >= 2 {
            built = [ElevationTrackRun(coordinates: source.map(\.coordinate), meters: measured, color: color)]
        } else {
            built = []
        }
        let assembled = Self.assemble(source: source, measured: measured, built: built, lockedBounds: boundingMapRect)
        casing = assembled.casing
        casingMeters = assembled.casingMeters
        runs = assembled.runs
        boundingMapRect = assembled.boundingMapRect
        coordinate = assembled.coordinate
    }

    private static func assemble(
        source: [GeoPoint],
        measured: [Double],
        built: [ElevationTrackRun],
        lockedBounds: MKMapRect?
    ) -> (casing: [MKMapPoint], casingMeters: [Double], runs: [Run], boundingMapRect: MKMapRect, coordinate: CLLocationCoordinate2D) {
        let casing = source.map { MKMapPoint($0.coordinate) }
        let casingMeters = measured.count == casing.count ? measured : cumulativeMeters(source)
        var runs: [Run] = []
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        func absorb(_ mapPoint: MKMapPoint) {
            minX = min(minX, mapPoint.x)
            maxX = max(maxX, mapPoint.x)
            minY = min(minY, mapPoint.y)
            maxY = max(maxY, mapPoint.y)
        }
        for mapPoint in casing { absorb(mapPoint) }
        for piece in built {
            let mapPoints = piece.coordinates.map { MKMapPoint($0) }
            guard let first = mapPoints.first, mapPoints.count >= 2 else { continue }
            let meters = piece.meters.count == mapPoints.count ? piece.meters : measure(piece.coordinates)
            var left = first.x
            var right = first.x
            var top = first.y
            var bottom = first.y
            for mapPoint in mapPoints {
                left = min(left, mapPoint.x)
                right = max(right, mapPoint.x)
                top = min(top, mapPoint.y)
                bottom = max(bottom, mapPoint.y)
                absorb(mapPoint)
            }
            runs.append(
                Run(
                    mapPoints: mapPoints,
                    meters: meters,
                    color: piece.color,
                    bounds: MKMapRect(x: left, y: top, width: max(right - left, 1), height: max(bottom - top, 1))
                )
            )
        }
        if let lockedBounds, lockedBounds.size.width > 1, lockedBounds.size.height > 1 {
            let mid = MKMapPoint(x: lockedBounds.midX, y: lockedBounds.midY)
            return (casing, casingMeters, runs, lockedBounds, mid.coordinate)
        }
        if minX <= maxX, casing.count >= 2 {
            let pad = 512.0
            let rect = MKMapRect(
                x: minX - pad,
                y: minY - pad,
                width: max(maxX - minX, 1) + pad * 2,
                height: max(maxY - minY, 1) + pad * 2
            )
            return (casing, casingMeters, runs, rect, MKMapPoint(x: rect.midX, y: rect.midY).coordinate)
        }
        let fallback = source.first?.coordinate ?? CLLocationCoordinate2D()
        return (casing, casingMeters, runs, .world, fallback)
    }

    /// Path meters for a coordinate chain that did not bring its own distances.
    private static func measure(_ coordinates: [CLLocationCoordinate2D]) -> [Double] {
        let points = coordinates.map {
            GeoPoint(latitude: $0.latitude, longitude: $0.longitude, altitude: 0)
        }
        return cumulativeMeters(points)
    }
}

final class TrackOverlayRenderer: MKOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let track = overlay as? TrackOverlay, track.casing.count >= 2 else { return }
        let scale = max(zoomScale, 0.000001)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let limit = revealLimit(track)
        if track.casingWidth > 0 {
            context.setStrokeColor(TrackPaint.casing.cgColor)
            context.setLineWidth(track.casingWidth / scale)
            stroke(track.casing, meters: track.casingMeters, limit: limit, in: context)
        }

        let pad = 64 / Double(scale)
        let visible = MKMapRect(
            x: mapRect.origin.x - pad,
            y: mapRect.origin.y - pad,
            width: mapRect.size.width + pad * 2,
            height: mapRect.size.height + pad * 2
        )
        context.setLineWidth(track.innerWidth / scale)
        for run in track.runs where run.bounds.intersects(visible) {
            if let limit, let opened = run.meters.first, opened > limit {
                continue
            }
            context.setStrokeColor(run.color.cgColor)
            stroke(run.mapPoints, meters: run.meters, limit: limit, in: context)
        }
    }

    /// Nil draws the whole stroke. A fraction clips every colored run to the same path distance.
    private func revealLimit(_ track: TrackOverlay) -> Double? {
        guard let fraction = track.revealFraction, let total = track.casingMeters.last, total > 0 else {
            return nil
        }
        return min(1, max(0, fraction)) * total
    }

    private func stroke(
        _ mapPoints: [MKMapPoint],
        meters: [Double],
        limit: Double?,
        in context: CGContext
    ) {
        guard mapPoints.count >= 2, let start = mapPoints.first else { return }
        let cut: TrackReveal.Cut?
        if let limit {
            guard meters.count == mapPoints.count else { return }
            cut = TrackReveal.cut(meters: meters, limit: limit)
        } else {
            cut = TrackReveal.Cut(included: mapPoints.count, tip: nil)
        }
        guard let cut, cut.included >= 1 else { return }
        context.beginPath()
        context.move(to: point(for: start))
        let full = min(cut.included, mapPoints.count)
        if full > 1 {
            for mapPoint in mapPoints[1..<full] {
                context.addLine(to: point(for: mapPoint))
            }
        }
        if let tip = cut.tip, cut.included < mapPoints.count {
            let from = mapPoints[cut.included - 1]
            let to = mapPoints[cut.included]
            context.addLine(to: point(for: TrackOverlay.blend(from, to, tip)))
        }
        context.strokePath()
    }
}

enum TrackMapDrawing {
    static func renderer(for overlay: MKOverlay) -> MKOverlayRenderer {
        if let tiles = overlay as? MKTileOverlay {
            return MKTileOverlayRenderer(tileOverlay: tiles)
        }
        if overlay is TrackOverlay {
            return TrackOverlayRenderer(overlay: overlay)
        }
        return MKOverlayRenderer(overlay: overlay)
    }
}
