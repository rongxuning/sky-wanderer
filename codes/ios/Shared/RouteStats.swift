#if canImport(CoreLocation)
import CoreLocation
#endif
import Foundation

struct ElevationSample: Identifiable {
    var id: Int
    var distanceKilometers: Double
    /// Meters above or below the first point. Climb is positive.
    var changeMeters: Double
}

/// Which climb total a saved route uses. Live GPS always stays on `step`.
enum RouteClimbMethod: String, Codable, Hashable {
    /// A 3 m step from a baseline. Phone GPS flutter and tracks whose altitude changes smoothly.
    case step
    /// Samples every 10 m and averages across 100 m. Imported tracks whose altitude jumps between neighbors.
    case smoothed
}

/// Climb and descent for a stored route. `step` matches live GPS. `smoothed` drops DEM spikes
/// that a 3 m gate still counts, because those spikes are taller than the gate.
enum RouteClimb {
    static let sampleMeters = 10.0
    static let smoothMeters = 100.0
    /// Grade steeper than this between neighboring points is a spike, not a trail.
    static let spikeGrade = 0.45
    /// Share of compared steps that must be spikes before smoothing is considered.
    static let spikeShare = 0.03
    /// Step totals must exceed the smoothed total by this ratio, plus `inflationGapMeters`.
    static let inflationRatio = 1.35
    static let inflationGapMeters = 40.0

    static func totals(along points: [GeoPoint], method: RouteClimbMethod) -> (gain: Double, loss: Double) {
        let prefix = prefix(along: points, method: method)
        return (prefix.gain.last ?? 0, prefix.loss.last ?? 0)
    }

    /// Running climb and descent. Index `i` is the total from the route start to that point
    /// on one profile of the whole track. A segment is the difference of two indexes.
    static func prefix(along points: [GeoPoint], method: RouteClimbMethod) -> (gain: [Double], loss: [Double]) {
        switch method {
        case .step:
            return stepPrefix(points)
        case .smoothed:
            return smoothedPrefix(points)
        }
    }

    /// `smoothed` when neighboring altitudes spike and that inflates the 3 m total.
    /// Short or smooth tracks stay on `step`.
    static func choose(along points: [GeoPoint]) -> RouteClimbMethod {
        guard points.count >= 8 else { return .step }
        var steep = 0
        var compared = 0
        for index in 1..<points.count {
            let distance = RouteStats.metersBetween(points[index - 1], points[index])
            guard distance >= 0.5 else { continue }
            compared += 1
            let grade = abs(points[index].altitude - points[index - 1].altitude) / distance
            if grade > spikeGrade { steep += 1 }
        }
        guard compared >= 20 else { return .step }
        guard Double(steep) / Double(compared) >= spikeShare else { return .step }
        let stepped = totals(along: points, method: .step)
        let smoothed = totals(along: points, method: .smoothed)
        let gainInflated = stepped.gain > smoothed.gain * inflationRatio + inflationGapMeters
        let lossInflated = stepped.loss > smoothed.loss * inflationRatio + inflationGapMeters
        return (gainInflated || lossInflated) ? .smoothed : .step
    }

    private static func stepPrefix(_ points: [GeoPoint]) -> (gain: [Double], loss: [Double]) {
        var gain = Array(repeating: 0.0, count: points.count)
        var loss = Array(repeating: 0.0, count: points.count)
        guard points.count >= 2 else { return (gain, loss) }
        var totals = ElevationNoise.Totals()
        ElevationNoise.note(altitude: points[0].altitude, verticalAccuracy: 0, into: &totals)
        for index in 1..<points.count {
            ElevationNoise.note(altitude: points[index].altitude, verticalAccuracy: 0, into: &totals)
            gain[index] = totals.gainMeters
            loss[index] = totals.lossMeters
        }
        return (gain, loss)
    }

    /// Elevation every 10 m, then a centered 100 m average, then the rise and fall of that curve.
    private static func smoothedPrefix(_ points: [GeoPoint]) -> (gain: [Double], loss: [Double]) {
        let count = points.count
        var gain = Array(repeating: 0.0, count: count)
        var loss = Array(repeating: 0.0, count: count)
        guard count >= 2 else { return (gain, loss) }
        var traveled = Array(repeating: 0.0, count: count)
        for index in 1..<count {
            traveled[index] = traveled[index - 1] + RouteStats.metersBetween(points[index - 1], points[index])
        }
        let total = traveled[count - 1]
        guard total > 0 else { return (gain, loss) }

        var samples: [Double] = []
        var cursor = 0.0
        var index = 0
        while cursor <= total + 0.000_001 {
            while index < count - 1, traveled[index + 1] < cursor {
                index += 1
            }
            if index >= count - 1 {
                samples.append(points[count - 1].altitude)
                break
            }
            let span = traveled[index + 1] - traveled[index]
            let fraction = span == 0 ? 0 : (cursor - traveled[index]) / span
            let altitude = points[index].altitude + fraction * (points[index + 1].altitude - points[index].altitude)
            samples.append(altitude)
            cursor += sampleMeters
        }
        guard samples.count >= 2 else { return (gain, loss) }

        let window = max(1, Int((smoothMeters / sampleMeters).rounded()) + 1)
        let half = window / 2
        var cumulative = [0.0]
        cumulative.reserveCapacity(samples.count + 1)
        for sample in samples {
            cumulative.append(cumulative[cumulative.count - 1] + sample)
        }
        var smooth = Array(repeating: 0.0, count: samples.count)
        for slot in samples.indices {
            let start = max(0, slot - half)
            let end = min(samples.count, slot + half + 1)
            smooth[slot] = (cumulative[end] - cumulative[start]) / Double(end - start)
        }
        var sampleGain = Array(repeating: 0.0, count: smooth.count)
        var sampleLoss = Array(repeating: 0.0, count: smooth.count)
        for slot in 1..<smooth.count {
            let delta = smooth[slot] - smooth[slot - 1]
            if delta > 0 {
                sampleGain[slot] = sampleGain[slot - 1] + delta
                sampleLoss[slot] = sampleLoss[slot - 1]
            } else {
                sampleGain[slot] = sampleGain[slot - 1]
                sampleLoss[slot] = sampleLoss[slot - 1] - delta
            }
        }
        let lastSlot = smooth.count - 1
        for pointIndex in 0..<count {
            let raw = traveled[pointIndex] / sampleMeters
            let lower = min(lastSlot, max(0, Int(raw)))
            let upper = min(lastSlot, lower + 1)
            let fraction = min(1, max(0, raw - Double(lower)))
            gain[pointIndex] = sampleGain[lower] + (sampleGain[upper] - sampleGain[lower]) * fraction
            loss[pointIndex] = sampleLoss[lower] + (sampleLoss[upper] - sampleLoss[lower]) * fraction
        }
        return (gain, loss)
    }
}

/// Phone GPS and GPX altitudes both flutter. Climb/descent waits for a real step
/// past this gap from a baseline before counting meters.
enum ElevationNoise {
    /// Meters. Sub-threshold flutter around one baseline never becomes climb or drop.
    static let gpsStepMeters = 3.0
    /// Reject vertical fixes worse than this. Negative means the fix is invalid.
    static let maxVerticalAccuracyMeters = 25.0

    /// Meters. One GPS jump this large during the opening is a sky-view correction, not a hill.
    static let openingSpikeMeters = 8.0
    /// Fixes that must agree before an opening altitude is trusted as terrain.
    static let confirmFixes = 5
    /// Vertical accuracy (meters) good enough to trust over a worse opening fix.
    static let settleAccuracyMeters = 10.0

    struct Totals: Equatable {
        var gainMeters = 0.0
        var lossMeters = 0.0
        var baselineMeters: Double?
        var baselineAccuracyMeters: Double?
        var stableFixes = 0
        /// Latest `note` moved the baseline and did not add climb or descent.
        var rebased = false
    }

    /// Updates `totals` when `altitude` clears the step from the baseline.
    /// Returns whether the baseline moved (a counted step, a rebase, or the first fix).
    ///
    /// `opening` is the first minutes of a live GPS session. A fix under a bridge
    /// often locks a wrong altitude, then corrects once the sky opens. While the
    /// baseline is still unconfirmed, or the new fix is a spike / a clearly better
    /// accuracy, that correction replaces the baseline and is not climb or descent.
    @discardableResult
    static func note(
        altitude: Double,
        verticalAccuracy: Double,
        into totals: inout Totals,
        stepMeters: Double = gpsStepMeters,
        opening: Bool = false
    ) -> Bool {
        totals.rebased = false
        guard altitude.isFinite, stepMeters > 0 else { return false }
        guard verticalAccuracy >= 0, verticalAccuracy <= maxVerticalAccuracyMeters else { return false }
        guard let baseline = totals.baselineMeters else {
            totals.baselineMeters = altitude
            totals.baselineAccuracyMeters = verticalAccuracy
            totals.stableFixes = 1
            return true
        }
        let delta = altitude - baseline
        if opening, shouldRebase(
            delta: delta,
            verticalAccuracy: verticalAccuracy,
            totals: totals,
            stepMeters: stepMeters
        ) {
            totals.baselineMeters = altitude
            totals.baselineAccuracyMeters = verticalAccuracy
            totals.stableFixes = 1
            totals.rebased = true
            return true
        }
        if abs(delta) < stepMeters {
            totals.stableFixes += 1
            if let known = totals.baselineAccuracyMeters {
                totals.baselineAccuracyMeters = min(known, verticalAccuracy)
            } else {
                totals.baselineAccuracyMeters = verticalAccuracy
            }
            return false
        }
        if delta >= stepMeters {
            totals.gainMeters += delta
            totals.baselineMeters = altitude
        } else {
            totals.lossMeters -= delta
            totals.baselineMeters = altitude
        }
        totals.baselineAccuracyMeters = verticalAccuracy
        totals.stableFixes = 1
        return true
    }

    /// Opening GPS: don't book a correction that arrives before the altitude has settled.
    private static func shouldRebase(
        delta: Double,
        verticalAccuracy: Double,
        totals: Totals,
        stepMeters: Double
    ) -> Bool {
        guard abs(delta) >= stepMeters else { return false }
        if abs(delta) >= openingSpikeMeters { return true }
        if totals.stableFixes < confirmFixes { return true }
        let accuracy = totals.baselineAccuracyMeters ?? verticalAccuracy
        return verticalAccuracy + 4 <= accuracy
    }

    /// Same step rule as live GPS, for a stored point list (GPX / sidecar track).
    /// `verticalAccuracy` is treated as perfect so every finite altitude can move the baseline.
    static func totals(along points: [GeoPoint], stepMeters: Double = gpsStepMeters) -> Totals {
        var totals = Totals()
        for point in points {
            note(
                altitude: point.altitude,
                verticalAccuracy: 0,
                into: &totals,
                stepMeters: stepMeters
            )
        }
        return totals
    }
}

/// Live GPS track. Standing still still produces a nest of short jumps; those must
/// not become the saved route or the on-map polyline.
enum TrackNoise {
    /// Meters between accepted points. Sub-step wander is discarded.
    static let minStepMeters = 5.0
    static let maxStepMeters = 40.0
    static let maxHorizontalAccuracyMeters = 20.0
    /// Valid Core Location speeds below this mean the person is standing.
    static let minSpeedMetersPerSecond = 0.45
    /// Watch GPS is often coarser than the phone's 20 m phone-track gate.
    static let maxWatchHorizontalAccuracyMeters = 80.0
    /// A watch fix can arrive tens of seconds late. Still a real step when the
    /// implied speed is a run, not a teleport.
    static let maxImpliedSpeedMetersPerSecond = 7.5
    static let maxImpliedGapMeters = 400.0
    /// Faster than a 100 m sprint. A larger step is a delayed distance catch-up.
    static let maxSpeedMetersPerSecond = 12.0
    /// Core Location's first callback is often a cached fix with a good accuracy
    /// and an old timestamp. Accuracy alone must not arm GO or start the track.
    static let maxCachedFixAge: TimeInterval = 10
    /// Active energy above this rate is the calorie side of a distance snap,
    /// not metabolism. 0.5 kcal/s is already 30 kcal/min.
    static let maxEnergyKilocaloriesPerSecond = 0.5
    /// Rolling pace needs this much movement. A shorter span is one lagged tick.
    static let minRollingPaceSeconds: TimeInterval = 8

    struct PaceSample {
        var elapsed: TimeInterval
        var distanceMeters: Double
    }

    /// Instant pace from a step whose Core Location speed is unknown.
    /// Watch fixes arrive with speed `-1`. A short step is a current pace;
    /// a long gap is not, or it collapses into the workout average.
    static func paceSecPerKilometer(
        movedMeters: Double,
        seconds: TimeInterval,
        maxSeconds: TimeInterval = 30,
        minSeconds: TimeInterval = 0.5
    ) -> Double? {
        guard movedMeters.isFinite, seconds.isFinite, movedMeters > 0 else { return nil }
        guard seconds >= minSeconds, seconds <= maxSeconds else { return nil }
        let speed = movedMeters / seconds
        guard speed > minSpeedMetersPerSecond, speed <= maxSpeedMetersPerSecond else { return nil }
        let pace = 1000 / speed
        guard pace.isFinite, pace > 0, pace < 3_600 else { return nil }
        return pace
    }

    /// Pace over the recent distance window. Needs a few seconds of movement
    /// so one stale GPS speed cannot sit on 实时 for the rest of the workout.
    /// Distance often arrives in a batch after several unchanged samples.
    /// Time that batch from the previous increase, so it is not a one-second sprint.
    /// An increase that is still faster than a sprint across that gap is a dump:
    /// pace restarts after it. Seconds after the last increase, while distance
    /// is unchanged, are not part of the pace.
    /// The oldest sample in a slid window is often still the previous batch.
    /// Timing the next batch from that sample cuts the gap and reads fast,
    /// so a segment counts only when both ends sit inside the window.
    /// The workout start (elapsed about 0) is a real baseline.
    static func rollingPaceSecPerKilometer(
        _ samples: [PaceSample],
        now: TimeInterval,
        window: TimeInterval = 20
    ) -> Double? {
        let ordered = samples.filter {
            $0.elapsed.isFinite && $0.distanceMeters.isFinite && $0.elapsed <= now
        }.sorted { $0.elapsed < $1.elapsed }
        guard ordered.count >= 2 else { return nil }
        let windowStart = now - window
        var baseline = ordered[0]
        var trustedBaseline = baseline.elapsed <= 0.5
        var start: PaceSample?
        var end = baseline
        for sample in ordered.dropFirst() {
            let moved = sample.distanceMeters - baseline.distanceMeters
            if moved <= 0 { continue }
            let dt = sample.elapsed - baseline.elapsed
            let dump = dt > 0 && moved / dt > maxSpeedMetersPerSecond
            if dump || !trustedBaseline {
                baseline = sample
                trustedBaseline = true
                start = nil
                continue
            }
            let inWindow = sample.elapsed >= windowStart && baseline.elapsed >= windowStart
            if inWindow {
                if start == nil { start = baseline }
                end = sample
            } else {
                start = nil
            }
            baseline = sample
            trustedBaseline = true
        }
        guard let start else { return nil }
        return paceSecPerKilometer(
            movedMeters: end.distanceMeters - start.distanceMeters,
            seconds: end.elapsed - start.elapsed,
            maxSeconds: window,
            minSeconds: minRollingPaceSeconds
        )
    }

    /// Saved scribbles: path shorter than this and footprint smaller than `maxStationaryDiameterMeters`.
    static let maxStationaryPathMeters = 80.0
    static let maxStationaryDiameterMeters = 30.0

    /// True when this fix was taken just now. A cached location keeps its original timestamp.
    static func isFreshFix(timestamp: Date, now: Date = Date(), maxAge: TimeInterval = maxCachedFixAge) -> Bool {
        let age = now.timeIntervalSince(timestamp)
        return age.isFinite && age >= -2 && age <= maxAge
    }

    /// HealthKit's cumulative distance is one number, not a GPS step.
    /// A cached fix snapping to the live one arrives as several kilometers in a few seconds.
    /// Up to one track step can land in the same tick as GO; anything larger needs a human speed.
    static func acceptsCumulativeDistanceDelta(deltaMeters: Double, seconds: TimeInterval) -> Bool {
        guard deltaMeters.isFinite, deltaMeters >= 0, seconds.isFinite, seconds >= 0 else { return false }
        if deltaMeters <= maxStepMeters { return true }
        guard seconds >= 0.5 else { return false }
        return deltaMeters / seconds <= maxSpeedMetersPerSecond
    }

    /// Same snap, on active energy. A resumed workout's total still passes because
    /// it is spread across the time since that workout actually started.
    static func acceptsCumulativeEnergyDelta(deltaKilocalories: Double, seconds: TimeInterval) -> Bool {
        guard deltaKilocalories.isFinite, deltaKilocalories >= 0, seconds.isFinite, seconds >= 0 else { return false }
        if deltaKilocalories <= 2 { return true }
        guard seconds >= 0.5 else { return false }
        return deltaKilocalories / seconds <= maxEnergyKilocaloriesPerSecond
    }

    /// Cumulative HealthKit counter. An impossible jump raises `baseline` instead of the displayed total,
    /// so the next real increment still counts.
    struct CumulativeCounter {
        var raw = 0.0
        var baseline = 0.0
        var markedAt: Date?
        var displayed: Double { max(0, raw - baseline) }

        mutating func adopt(
            _ next: Double,
            now: Date,
            startedAt: Date,
            accepts: (Double, TimeInterval) -> Bool
        ) {
            guard next.isFinite, next >= 0 else { return }
            guard next + 0.000_001 >= raw else { return }
            let delta = next - raw
            // HealthKit polls the same total every second. That repeat is not a new
            // sample: moving the clock here would time the next real batch over one
            // second and throw away a normal step.
            guard delta > 0 else { return }
            let since = markedAt ?? startedAt
            let dt = max(0, now.timeIntervalSince(since))
            if !accepts(delta, dt) {
                baseline += delta
            }
            raw = next
            // Accepted or not, this total is a new reading. The following batch is
            // timed from here, so a later snap cannot borrow the minutes since the
            // last good step and look like a slow run.
            markedAt = now
        }

        /// Pause does not poll. The next sample is one batch that was already on the way,
        /// timed over the longest gap the track still treats as a step — not over the
        /// whole pause, and not over a fraction of a second.
        /// A multi-kilometer snap still fails the speed check. A few hundred meters do not.
        mutating func allowLateBatch(now: Date) {
            let grace = TrackNoise.maxImpliedGapMeters / TrackNoise.maxSpeedMetersPerSecond
            markedAt = now.addingTimeInterval(-grace)
        }
    }

    /// Step gate. Phone fixes stay at `maxStepMeters`. Watch backlog gaps may be longer.
    static func stepLimit(movedMeters: Double, elapsed: TimeInterval, fromWatch: Bool) -> Double {
        guard fromWatch, elapsed >= 1, movedMeters > maxStepMeters else { return maxStepMeters }
        let speed = movedMeters / elapsed
        guard speed >= minSpeedMetersPerSecond, speed <= maxImpliedSpeedMetersPerSecond else {
            return maxStepMeters
        }
        return maxImpliedGapMeters
    }

    /// Whether this fix may extend the recorded track (map follow still uses every fix).
    static func acceptsTrackFix(
        horizontalAccuracy: Double,
        speedMetersPerSecond: Double,
        movedMeters: Double,
        isFirst: Bool,
        accuracyLimit: Double = maxHorizontalAccuracyMeters,
        maxStep: Double = maxStepMeters
    ) -> Bool {
        guard horizontalAccuracy >= 0, horizontalAccuracy < accuracyLimit else { return false }
        if isFirst { return true }
        guard movedMeters > minStepMeters, movedMeters < maxStep else { return false }
        // Negative speed means "unknown". Only reject when CL explicitly says nearly still.
        if speedMetersPerSecond >= 0, speedMetersPerSecond < minSpeedMetersPerSecond {
            return false
        }
        return true
    }

    /// Collapses an in-place GPS nest to a single point (or empty) so the detail map
    /// does not show a scribble after a stationary session.
    static func scrubStationaryDrift(_ points: [GeoPoint]) -> [GeoPoint] {
        guard points.count >= 2 else { return points }
        let path = RouteStats.distance(points)
        let diameter = footprintDiameter(points)
        if path <= maxStationaryPathMeters, diameter <= maxStationaryDiameterMeters {
            return Array(points.prefix(1))
        }
        // Short activity with a long scribbled path inside a tiny footprint.
        if path < 150, diameter > 1, path / diameter >= 4 {
            return Array(points.prefix(1))
        }
        return points
    }

    /// Bounding-box diagonal. Enough to tell an in-place nest from a real out-and-back.
    static func footprintDiameter(_ points: [GeoPoint]) -> Double {
        guard let first = points.first else { return 0 }
        var minLat = first.latitude
        var maxLat = first.latitude
        var minLon = first.longitude
        var maxLon = first.longitude
        for point in points {
            minLat = min(minLat, point.latitude)
            maxLat = max(maxLat, point.latitude)
            minLon = min(minLon, point.longitude)
            maxLon = max(maxLon, point.longitude)
        }
        return RouteStats.metersBetween(
            GeoPoint(latitude: minLat, longitude: minLon, altitude: 0, timestamp: nil),
            GeoPoint(latitude: maxLat, longitude: maxLon, altitude: 0, timestamp: nil)
        )
    }
}

enum RouteStats {
    static func distance(_ points: [GeoPoint]) -> Double {
        guard points.count >= 2 else { return 0 }
        var total = 0.0
        for index in 1..<points.count {
            total += segment(points[index - 1], points[index])
        }
        return total
    }

    static func ascent(_ points: [GeoPoint], method: RouteClimbMethod = .step) -> Double {
        guard points.count >= 2 else { return 0 }
        return RouteClimb.totals(along: points, method: method).gain
    }

    /// Meters of elevation lost. The same rule as `ascent`, in the other direction.
    static func descent(_ points: [GeoPoint], method: RouteClimbMethod = .step) -> Double {
        guard points.count >= 2 else { return 0 }
        return RouteClimb.totals(along: points, method: method).loss
    }

    static func metersBetween(_ start: GeoPoint, _ end: GeoPoint) -> Double {
        segment(start, end)
    }

    /// Equirectangular meters. Used to pick a nearest track point, not to publish distance.
    static func flatMeters(_ start: GeoPoint, _ end: GeoPoint) -> Double {
        let midLat = (start.latitude + end.latitude) * 0.5 * .pi / 180
        let north = (end.latitude - start.latitude) * 111_320
        let east = (end.longitude - start.longitude) * 111_320 * cos(midLat)
        return (north * north + east * east).squareRoot()
    }

    static func maxElevation(_ points: [GeoPoint]) -> Double? {
        points.map(\.altitude).max()
    }

    /// X is distance from the start. Y is altitude change from the first point.
    static func profile(_ points: [GeoPoint]) -> [ElevationSample] {
        guard let origin = points.first else { return [] }
        var samples = [ElevationSample(id: 0, distanceKilometers: 0, changeMeters: 0)]
        var traveled = 0.0
        for index in 1..<points.count {
            traveled += segment(points[index - 1], points[index])
            samples.append(
                ElevationSample(
                    id: index,
                    distanceKilometers: traveled / 1000,
                    changeMeters: points[index].altitude - origin.altitude
                )
            )
        }
        return downsample(samples, limit: 240)
    }

    private static func segment(_ start: GeoPoint, _ end: GeoPoint) -> Double {
        #if canImport(CoreLocation)
        let from = CLLocation(latitude: start.latitude, longitude: start.longitude)
        let to = CLLocation(latitude: end.latitude, longitude: end.longitude)
        return from.distance(from: to)
        #else
        return flatMeters(start, end)
        #endif
    }

    private static func downsample(_ samples: [ElevationSample], limit: Int) -> [ElevationSample] {
        guard samples.count > limit, limit >= 2 else { return samples }
        let last = samples.count - 1
        let step = Double(last) / Double(limit - 1)
        var indexes: [Int] = []
        var seen = Set<Int>()
        for slot in 0..<limit {
            let index = min(last, Int((Double(slot) * step).rounded()))
            if seen.insert(index).inserted {
                indexes.append(index)
            }
        }
        if let peak = samples.indices.max(by: { samples[$0].changeMeters < samples[$1].changeMeters }),
           seen.insert(peak).inserted {
            indexes.append(peak)
            indexes.sort()
        }
        return indexes.enumerated().map { offset, index in
            ElevationSample(
                id: offset,
                distanceKilometers: samples[index].distanceKilometers,
                changeMeters: samples[index].changeMeters
            )
        }
    }

    /// Absolute altitude along the path. The chart and the colored track share these altitudes.
    /// Downsampling keeps the first point, the last point, and the lowest and highest altitudes.
    static func altitudeProfile(_ points: [GeoPoint], limit: Int = 240) -> [RouteAltitudeSample] {
        guard let origin = points.first else { return [] }
        var samples = [RouteAltitudeSample(id: 0, distanceKilometers: 0, altitudeMeters: origin.altitude)]
        var traveled = 0.0
        for index in 1..<points.count {
            traveled += segment(points[index - 1], points[index])
            samples.append(
                RouteAltitudeSample(
                    id: index,
                    distanceKilometers: traveled / 1000,
                    altitudeMeters: points[index].altitude
                )
            )
        }
        return downsampleAltitude(samples, limit: limit)
    }

    private static func downsampleAltitude(_ samples: [RouteAltitudeSample], limit: Int) -> [RouteAltitudeSample] {
        guard samples.count > limit, limit >= 2 else { return samples }
        let last = samples.count - 1
        let step = Double(last) / Double(limit - 1)
        var indexes: [Int] = []
        var seen = Set<Int>()
        func add(_ index: Int) {
            if seen.insert(index).inserted {
                indexes.append(index)
            }
        }
        for slot in 0..<limit {
            add(min(last, Int((Double(slot) * step).rounded())))
        }
        if let peak = samples.indices.max(by: { samples[$0].altitudeMeters < samples[$1].altitudeMeters }) {
            add(peak)
        }
        if let trough = samples.indices.min(by: { samples[$0].altitudeMeters < samples[$1].altitudeMeters }) {
            add(trough)
        }
        indexes.sort()
        return indexes.enumerated().map { offset, index in
            RouteAltitudeSample(
                id: offset,
                distanceKilometers: samples[index].distanceKilometers,
                altitudeMeters: samples[index].altitudeMeters
            )
        }
    }
}

struct RouteAltitudeSample: Identifiable {
    var id: Int
    var distanceKilometers: Double
    var altitudeMeters: Double
}

/// Green at this route's lowest altitude, yellow in the middle, red at the highest.
struct ElevationRGB: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    static let low = ElevationRGB(red: 0.18, green: 0.78, blue: 0.22)
    static let mid = ElevationRGB(red: 0.98, green: 0.84, blue: 0.08)
    static let high = ElevationRGB(red: 0.92, green: 0.18, blue: 0.14)

    func mixed(with other: ElevationRGB, fraction: Double) -> ElevationRGB {
        let t = min(1, max(0, fraction))
        return ElevationRGB(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t
        )
    }
}

enum ElevationScale {
    /// A route this flat has no low-to-high spread, so every point uses the middle color.
    static let flatSpanMeters = 0.5

    static func bounds(_ points: [GeoPoint]) -> (low: Double, high: Double)? {
        var low = Double.greatestFiniteMagnitude
        var high = -Double.greatestFiniteMagnitude
        var found = false
        for point in points where point.altitude.isFinite {
            found = true
            low = min(low, point.altitude)
            high = max(high, point.altitude)
        }
        guard found else { return nil }
        return (low, high)
    }

    /// 0 is this route's low altitude and 1 is its high altitude.
    static func unit(altitude: Double, low: Double, high: Double) -> Double {
        guard altitude.isFinite, low.isFinite, high.isFinite else { return 0.5 }
        let span = high - low
        guard span >= flatSpanMeters else { return 0.5 }
        return min(1, max(0, (altitude - low) / span))
    }

    static func rgb(unit: Double) -> ElevationRGB {
        let t = min(1, max(0, unit.isFinite ? unit : 0.5))
        if t == 0 { return .low }
        if t == 1 { return .high }
        if t == 0.5 { return .mid }
        if t < 0.5 {
            return ElevationRGB.low.mixed(with: .mid, fraction: t / 0.5)
        }
        return ElevationRGB.mid.mixed(with: .high, fraction: (t - 0.5) / 0.5)
    }

    static func rgb(altitude: Double, low: Double, high: Double) -> ElevationRGB {
        rgb(unit: unit(altitude: altitude, low: low, high: high))
    }
}

/// Zone palette for the detail track. Same cutoffs as `ZoneScale.pace` /
/// the pace-zone card, and the same hex as `SkyTheme.Color.Zone`.
struct PaceRGB: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    /// 有氧基础 · Z1 · ≥7'00"
    static let base = PaceRGB(red: 30.0 / 255, green: 136.0 / 255, blue: 254.0 / 255)
    /// 有氧耐力 · Z2 · 6'00"–6'59"
    static let endurance = PaceRGB(red: 27.0 / 255, green: 158.0 / 255, blue: 75.0 / 255)
    /// 乳酸阈值 · Z3 · 5'30"–5'59"
    static let threshold = PaceRGB(red: 1, green: 204.0 / 255, blue: 0)
    /// 速度耐力 · Z4 · 5'00"–5'29"
    static let speed = PaceRGB(red: 1, green: 140.0 / 255, blue: 0)
    /// 冲刺能力 · Z5 · <5'00"
    static let sprint = PaceRGB(red: 198.0 / 255, green: 40.0 / 255, blue: 40.0 / 255)

    /// Slow → fast. Index matches `TrainingZone` rawValue − 1.
    static let stops: [PaceRGB] = [base, endurance, threshold, speed, sprint]

    func mixed(with other: PaceRGB, fraction: Double) -> PaceRGB {
        let t = min(1, max(0, fraction))
        return PaceRGB(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t
        )
    }
}

/// Pace-zone scale for route coloring. Edges follow `PaceZoneMath` (draft when FTPa unset).
enum PaceScale {
    /// Zone edges in sec/km, slow → fast — first four band lowers from the pace profile.
    static func edges(profile: HeartRateZoneProfile = HeartRateZoneStore.persisted()) -> [Double] {
        let bands = PaceZoneMath.bands(profile)
        let draft = PaceZoneMath.draftBands
        let source = bands.count >= 4 ? bands : draft
        return [source[0].lower, source[1].lower, source[2].lower, source[3].lower]
    }

    /// Fast end of the soft Z5 ramp. Faster than this stays solid sprint red.
    static let sprintFloor: Double = 240

    /// Continuous zone index 0…4. Crossing an edge blends the neighboring zone colors.
    static func index(
        pace: Double,
        profile: HeartRateZoneProfile = HeartRateZoneStore.persisted()
    ) -> Double {
        let edges = edges(profile: profile)
        guard pace.isFinite, pace > 0 else { return 0 }
        if pace >= edges[0] { return 0 }
        if pace >= edges[1] {
            return (edges[0] - pace) / (edges[0] - edges[1])
        }
        if pace >= edges[2] {
            return 1 + (edges[1] - pace) / (edges[1] - edges[2])
        }
        if pace >= edges[3] {
            return 2 + (edges[2] - pace) / (edges[2] - edges[3])
        }
        if pace <= sprintFloor { return 4 }
        return 3 + (edges[3] - pace) / (edges[3] - sprintFloor)
    }

    static func rgb(
        pace: Double,
        profile: HeartRateZoneProfile = HeartRateZoneStore.persisted()
    ) -> PaceRGB {
        let stops = PaceRGB.stops
        let t = min(Double(stops.count - 1), max(0, index(pace: pace, profile: profile)))
        let bucket = Int(t.rounded(.down))
        if bucket >= stops.count - 1 { return stops[stops.count - 1] }
        if bucket < 0 { return stops[0] }
        let fraction = t - Double(bucket)
        if fraction <= 0 { return stops[bucket] }
        return stops[bucket].mixed(with: stops[bucket + 1], fraction: fraction)
    }

    /// Discrete 0…`steps-1` bucket for polyline runs. Soft blends live in the index.
    static func bucket(
        pace: Double,
        steps: Int,
        profile: HeartRateZoneProfile = HeartRateZoneStore.persisted()
    ) -> Int {
        let last = max(steps - 1, 1)
        let unit = index(pace: pace, profile: profile) / Double(PaceRGB.stops.count - 1)
        return min(last, max(0, Int((unit * Double(last)).rounded())))
    }
}

struct KilometerMarker: Equatable, Identifiable {
    var kilometer: Int
    var latitude: Double
    var longitude: Double
    var altitude: Double
    var distanceMeters: Double

    var id: Int { kilometer }
}

/// Kilometer pins along the stored path. Distance is the sum of each segment, not the
/// straight line from the start to the end. A partial last kilometer has no pin.
enum RouteKilometers {
    static func markers(along points: [GeoPoint]) -> [KilometerMarker] {
        guard points.count >= 2 else { return [] }
        var markers: [KilometerMarker] = []
        var traveled = 0.0
        var nextKilometer = 1
        for index in 1..<points.count {
            let start = points[index - 1]
            let end = points[index]
            let length = RouteStats.metersBetween(start, end)
            guard length.isFinite, length > 0 else { continue }
            while traveled + length + 0.0001 >= Double(nextKilometer) * 1000 {
                let target = Double(nextKilometer) * 1000
                let fraction = min(1, max(0, (target - traveled) / length))
                markers.append(
                    KilometerMarker(
                        kilometer: nextKilometer,
                        latitude: start.latitude + (end.latitude - start.latitude) * fraction,
                        longitude: start.longitude + (end.longitude - start.longitude) * fraction,
                        altitude: start.altitude + (end.altitude - start.altitude) * fraction,
                        distanceMeters: target
                    )
                )
                nextKilometer += 1
                if nextKilometer > 100_000 { return markers }
            }
            traveled += length
        }
        return markers
    }
}

struct RouteCheckpointMark: Identifiable, Hashable {
    var id: String
    var name: String
    /// Where the pin is drawn. A real waypoint keeps its own coordinates.
    var latitude: Double
    var longitude: Double
    /// Distance from the start to the snapped track point.
    var distanceMeters: Double
    /// Altitude change of the snapped track point from the first point.
    var changeMeters: Double
    var snappedIndex: Int
    /// 起点 or 终点 added for segment math when that end is not already a waypoint.
    var synthetic: Bool

    var distanceKilometers: Double { distanceMeters / 1000 }
}

struct RouteSegmentSummary: Identifiable, Hashable {
    var id: Int
    var title: String
    var distanceMeters: Double
    var ascentMeters: Double
    var descentMeters: Double
}

struct RouteCheckpointLayout: Hashable {
    var marks: [RouteCheckpointMark]
    var segments: [RouteSegmentSummary]

    static let empty = RouteCheckpointLayout(marks: [], segments: [])
}

/// Distance, climb, and descent from the start of the route to one real waypoint.
/// The same sums `RouteStats` uses for the whole track, stopped at the snapped point.
struct RouteWaypointProgress: Identifiable, Hashable {
    var id: Int
    var name: String
    var cutoff: String?
    /// Cumulative from the route start to the snapped track point.
    var distanceMeters: Double
    var ascentMeters: Double
    var descentMeters: Double
    /// From the previous real waypoint to this one. The first card measures from the route start.
    var segmentDistanceMeters: Double
    var segmentAscentMeters: Double
    var segmentDescentMeters: Double
    /// The waypoint's own coordinates, used to match a saved override.
    var latitude: Double
    var longitude: Double
}

/// The stretch from the last real waypoint to the track end.
/// Cumulative figures are the whole track, computed on their own, not copied from the totals card.
struct RouteFinishProgress: Hashable {
    static let title = "终点"
    var segmentDistanceMeters: Double
    var segmentAscentMeters: Double
    var segmentDescentMeters: Double
    var distanceMeters: Double
    var ascentMeters: Double
    var descentMeters: Double
}

/// One page of the route detail pager: totals, a real waypoint, or the synthetic finish.
enum RouteDetailCard: Hashable {
    case totals
    case waypoint(RouteWaypointProgress)
    case finish(RouteFinishProgress)
}

/// Places GPX checkpoints on a track and splits the line into 起点 / CP / 终点 segments.
enum RouteCheckpoints {
    /// Route order. Empty names become CP1, CP2, skipping labels the file already used.
    static func ordered(_ waypoints: [RouteWaypoint], along points: [GeoPoint]) -> [RouteWaypoint] {
        let usable = waypoints.filter(isValid)
        let ranked: [(index: Int, offset: Int, waypoint: RouteWaypoint)]
        if points.count >= 2 {
            ranked = usable.enumerated().map { offset, waypoint in
                (index: nearestPointIndex(waypoint, points: points), offset: offset, waypoint: waypoint)
            }.sorted { lhs, rhs in
                if lhs.index != rhs.index { return lhs.index < rhs.index }
                return lhs.offset < rhs.offset
            }
        } else {
            ranked = usable.enumerated().map { offset, waypoint in
                (index: offset, offset: offset, waypoint: waypoint)
            }
        }
        var used = Set(ranked.map { $0.waypoint.name.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        var number = 1
        return ranked.map { item in
            let waypoint = item.waypoint
            var copy = waypoint
            let trimmed = waypoint.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                var candidate = "CP\(number)"
                number += 1
                while used.contains(candidate) {
                    candidate = "CP\(number)"
                    number += 1
                }
                used.insert(candidate)
                copy.name = candidate
            } else {
                copy.name = trimmed
            }
            return copy
        }
    }

    /// One row per real waypoint, in track order. Synthetic 起点 / 终点 are not added.
    /// Cumulative figures run from the first track point to the point this waypoint snaps to.
    /// Segment figures run from the previous waypoint's snapped point. The first row uses the
    /// route start as that previous point, so its segment is start → this waypoint.
    static func progress(
        waypoints: [RouteWaypoint],
        points: [GeoPoint],
        method: RouteClimbMethod = .step
    ) -> [RouteWaypointProgress] {
        let placed: [(offset: Int, index: Int, waypoint: RouteWaypoint)] = waypoints.enumerated().compactMap { offset, waypoint in
            guard isValid(waypoint) else { return nil }
            let index = points.isEmpty ? 0 : nearestPointIndex(waypoint, points: points)
            return (offset, index, waypoint)
        }.sorted { lhs, rhs in
            if lhs.index != rhs.index { return lhs.index < rhs.index }
            return lhs.offset < rhs.offset
        }
        let traveled = cumulative(points)
        let climbed = prefixElevation(points, loss: false, method: method)
        let dropped = prefixElevation(points, loss: true, method: method)
        return placed.enumerated().map { order, item in
            let index = traveled.indices.contains(item.index) ? item.index : 0
            let previousIndex: Int
            if order == 0 || traveled.isEmpty {
                previousIndex = 0
            } else {
                let prior = placed[order - 1].index
                previousIndex = traveled.indices.contains(prior) ? prior : 0
            }
            let lower = min(previousIndex, index)
            let upper = max(previousIndex, index)
            func at(_ values: [Double], _ position: Int) -> Double {
                guard values.indices.contains(position) else { return 0 }
                return values[position]
            }
            return RouteWaypointProgress(
                id: order,
                name: progressName(item.waypoint.name, number: order + 1),
                cutoff: progressCutoff(item.waypoint.cutoff),
                distanceMeters: at(traveled, index),
                ascentMeters: at(climbed, index),
                descentMeters: at(dropped, index),
                segmentDistanceMeters: at(traveled, upper) - at(traveled, lower),
                segmentAscentMeters: at(climbed, upper) - at(climbed, lower),
                segmentDescentMeters: at(dropped, upper) - at(dropped, lower),
                latitude: item.waypoint.latitude,
                longitude: item.waypoint.longitude
            )
        }
    }

    /// Last real waypoint → track end, when that stretch is not already the last waypoint card.
    /// Nil when there is no real waypoint, or the last one already snaps to the final track point
    /// (the same rule `layout` uses before it adds a synthetic 终点 pin).
    /// A combined 起终点 waypoint still gets a finish card even when it snaps to the track end,
    /// so the pager can show 起点 and 终点 as two pages.
    /// Segment figures are that last snapped point to the track end.
    /// Cumulative figures are the whole track from `RouteStats`, not the totals card.
    static func finish(
        waypoints: [RouteWaypoint],
        points: [GeoPoint],
        method: RouteClimbMethod = .step
    ) -> RouteFinishProgress? {
        guard points.count >= 2 else { return nil }
        let rows = progress(waypoints: waypoints, points: points, method: method)
        guard let last = rows.last else { return nil }
        let drawn = layout(waypoints: waypoints, points: points, method: method)
        let syntheticEnd = drawn.marks.last.map { $0.synthetic && $0.id == "end" } ?? false
        let combinedOnEnd = isCombinedStartFinish(name: last.name)
        guard syntheticEnd || combinedOnEnd else { return nil }
        let distance = RouteStats.distance(points)
        let ascent = RouteStats.ascent(points, method: method)
        let descent = RouteStats.descent(points, method: method)
        // Combined 起终点 on the end already owns the full cumulative; the finish segment
        // starts after the previous real card (or the route start when it is alone).
        let prior = combinedOnEnd ? rows.dropLast().last : last
        let priorDistance = prior?.distanceMeters ?? 0
        let priorAscent = prior?.ascentMeters ?? 0
        let priorDescent = prior?.descentMeters ?? 0
        return RouteFinishProgress(
            segmentDistanceMeters: distance - priorDistance,
            segmentAscentMeters: ascent - priorAscent,
            segmentDescentMeters: descent - priorDescent,
            distanceMeters: distance,
            ascentMeters: ascent,
            descentMeters: descent
        )
    }

    /// One GPX point stands for both ends — common on loop races named 起终点.
    static func isCombinedStartFinish(name: String) -> Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).contains("起终点")
    }

    /// `起终点：神仙居北门` → `起点：神仙居北门`. Plain `起终点` → `起点`.
    static func startDisplayName(from combined: String) -> String {
        let trimmed = combined.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = trimmed.range(of: "起终点") else { return "起点" }
        var rest = trimmed[range.upperBound...]
        if rest.hasPrefix("：") || rest.hasPrefix(":") {
            return "起点" + rest
        }
        let place = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return place.isEmpty ? "起点" : "起点：" + place
    }

    /// Real checkpoints, plus 起点 / 终点 when those ends are not already waypoints.
    /// No marks at all when the route has no checkpoints.
    static func layout(
        waypoints: [RouteWaypoint],
        points: [GeoPoint],
        method: RouteClimbMethod = .step
    ) -> RouteCheckpointLayout {
        let key = memoKey(waypoints: waypoints, points: points, method: method)
        if let memo, memo.key == key { return memo.layout }
        let built = build(waypoints: waypoints, points: points, method: method)
        memo = Memo(key: key, layout: built)
        return built
    }

    private struct Memo {
        var key: Int
        var layout: RouteCheckpointLayout
    }

    private static var memo: Memo?

    private static func build(
        waypoints: [RouteWaypoint],
        points: [GeoPoint],
        method: RouteClimbMethod
    ) -> RouteCheckpointLayout {
        guard points.count >= 2 else { return .empty }
        let traveled = cumulative(points)
        let origin = points[0].altitude
        let placed: [(offset: Int, mark: RouteCheckpointMark)] = waypoints.enumerated().compactMap { offset, waypoint in
            guard isValid(waypoint) else { return nil }
            let index = nearestPointIndex(waypoint, points: points)
            let name = waypoint.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let change = points[index].altitude - origin
            let mark = RouteCheckpointMark(
                id: "w\(offset)",
                name: name,
                latitude: waypoint.latitude,
                longitude: waypoint.longitude,
                distanceMeters: traveled[index],
                changeMeters: change.isFinite ? change : 0,
                snappedIndex: index,
                synthetic: false
            )
            return (offset: offset, mark: mark)
        }
        var real: [RouteCheckpointMark] = placed.sorted { lhs, rhs in
            if lhs.mark.snappedIndex != rhs.mark.snappedIndex { return lhs.mark.snappedIndex < rhs.mark.snappedIndex }
            return lhs.offset < rhs.offset
        }.map(\.mark)
        guard !real.isEmpty else { return .empty }
        real = fallbackNames(real)
        if real[0].snappedIndex != 0 {
            real.insert(endpoint(name: "起点", point: points[0], index: 0, traveled: traveled, origin: origin, id: "start"), at: 0)
        }
        let last = points.count - 1
        if real[real.count - 1].snappedIndex != last {
            real.append(endpoint(name: "终点", point: points[last], index: last, traveled: traveled, origin: origin, id: "end"))
        }
        return RouteCheckpointLayout(marks: real, segments: segments(marks: real, points: points, method: method))
    }

    static func nearestPointIndex(_ waypoint: RouteWaypoint, points: [GeoPoint]) -> Int {
        guard !points.isEmpty else { return 0 }
        let probe = GeoPoint(latitude: waypoint.latitude, longitude: waypoint.longitude, altitude: 0, timestamp: nil)
        var best = 0
        var bestDistance = Double.greatestFiniteMagnitude
        for (index, point) in points.enumerated() {
            let distance = RouteStats.flatMeters(probe, point)
            if distance < bestDistance {
                bestDistance = distance
                best = index
            }
        }
        return best
    }

    private static func endpoint(
        name: String,
        point: GeoPoint,
        index: Int,
        traveled: [Double],
        origin: Double,
        id: String
    ) -> RouteCheckpointMark {
        let change = point.altitude - origin
        return RouteCheckpointMark(
            id: id,
            name: name,
            latitude: point.latitude,
            longitude: point.longitude,
            distanceMeters: traveled[index],
            changeMeters: change.isFinite ? change : 0,
            snappedIndex: index,
            synthetic: true
        )
    }

    private static func fallbackNames(_ marks: [RouteCheckpointMark]) -> [RouteCheckpointMark] {
        var used = Set(marks.map(\.name).filter { !$0.isEmpty })
        var number = 1
        return marks.map { mark in
            guard mark.name.isEmpty else { return mark }
            var copy = mark
            var candidate = "CP\(number)"
            number += 1
            while used.contains(candidate) {
                candidate = "CP\(number)"
                number += 1
            }
            used.insert(candidate)
            copy.name = candidate
            return copy
        }
    }

    private static func segments(
        marks: [RouteCheckpointMark],
        points: [GeoPoint],
        method: RouteClimbMethod
    ) -> [RouteSegmentSummary] {
        guard marks.count >= 2 else { return [] }
        // Same running totals as `progress`, so map segments and pager cards stay aligned
        // under the 3m baseline rule (a fresh slice ascent would disagree at boundaries).
        let traveled = cumulative(points)
        let climbed = prefixElevation(points, loss: false, method: method)
        let dropped = prefixElevation(points, loss: true, method: method)
        var rows: [RouteSegmentSummary] = []
        for index in 1..<marks.count {
            let start = marks[index - 1].snappedIndex
            let end = marks[index].snappedIndex
            let lower = min(start, end)
            let upper = max(start, end)
            func at(_ values: [Double], _ position: Int) -> Double {
                guard values.indices.contains(position) else { return 0 }
                return values[position]
            }
            rows.append(
                RouteSegmentSummary(
                    id: index - 1,
                    title: "\(marks[index - 1].name)→\(marks[index].name)",
                    distanceMeters: at(traveled, upper) - at(traveled, lower),
                    ascentMeters: at(climbed, upper) - at(climbed, lower),
                    descentMeters: at(dropped, upper) - at(dropped, lower)
                )
            )
        }
        return rows
    }

    private static func cumulative(_ points: [GeoPoint]) -> [Double] {
        var values = Array(repeating: 0.0, count: points.count)
        guard points.count >= 2 else { return values }
        for index in 1..<points.count {
            values[index] = values[index - 1] + RouteStats.metersBetween(points[index - 1], points[index])
        }
        return values
    }

    /// Running climb or descent for one method on the whole track.
    /// Index `i` matches `RouteStats.ascent` / `descent` on the same method.
    /// For `step`, that is the 3 m baseline walked through `points[0...i]`.
    /// For `smoothed`, the average looks past `i`, so a fresh slice would disagree.
    /// Segment climb is the difference of these values.
    private static func prefixElevation(
        _ points: [GeoPoint],
        loss: Bool,
        method: RouteClimbMethod
    ) -> [Double] {
        let prefix = RouteClimb.prefix(along: points, method: method)
        return loss ? prefix.loss : prefix.gain
    }

    private static func progressName(_ name: String, number: Int) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "CP\(number)" : trimmed
    }

    private static func progressCutoff(_ cutoff: String?) -> String? {
        guard let cutoff else { return nil }
        let trimmed = cutoff.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func isValid(_ waypoint: RouteWaypoint) -> Bool {
        waypoint.latitude.isFinite && waypoint.longitude.isFinite
            && abs(waypoint.latitude) <= 90 && abs(waypoint.longitude) <= 180
    }

    /// Real checkpoints in track order. Invalid coordinates are dropped.
    static func trackOrdered(_ waypoints: [RouteWaypoint], along points: [GeoPoint]) -> [RouteWaypoint] {
        ranked(waypoints, along: points).map(\.waypoint)
    }

    /// Moves checkpoints in track order and pins each one to the track slot that order owned.
    /// Fact overrides that matched the old coordinates follow the same identity to the new point.
#if os(Linux)
    /// `Array.move(fromOffsets:toOffset:)` is in the Apple Swift overlay. The command-line
    /// checks compile this file on Linux, so the same reorder is provided here.
    private static func moveOffsets(_ order: inout [Int], fromOffsets: IndexSet, toOffset: Int) {
        let indexes = fromOffsets.filter { $0 >= 0 && $0 < order.count }.sorted()
        let moving = indexes.map { order[$0] }
        var insertion = toOffset
        for removal in indexes.reversed() {
            if removal < insertion { insertion -= 1 }
            order.remove(at: removal)
        }
        let clamped = min(max(insertion, 0), order.count)
        order.insert(contentsOf: moving, at: clamped)
    }
#endif

    static func reorder(
        _ route: inout SavedRoute,
        fromOffsets: IndexSet,
        toOffset: Int
    ) {
        let rankedItems = ranked(route.waypoints, along: RouteTrackStore.points(for: route))
        guard !rankedItems.isEmpty else { return }
        var order = Array(rankedItems.indices)
        #if os(Linux)
        moveOffsets(&order, fromOffsets: fromOffsets, toOffset: toOffset)
        #else
        order.move(fromOffsets: fromOffsets, toOffset: toOffset)
        #endif
        applyTrackOrder(&route, rankedItems: rankedItems, order: order)
    }

    /// Same as `reorder`, but the caller already has the final progress-id sequence (0…n-1).
    static func applyProgressOrder(_ route: inout SavedRoute, orderedIDs: [Int]) {
        let rankedItems = ranked(route.waypoints, along: RouteTrackStore.points(for: route))
        guard orderedIDs.count == rankedItems.count,
              Set(orderedIDs) == Set(rankedItems.indices) else { return }
        applyTrackOrder(&route, rankedItems: rankedItems, order: orderedIDs)
    }

    private static func applyTrackOrder(
        _ route: inout SavedRoute,
        rankedItems: [(offset: Int, index: Int, waypoint: RouteWaypoint)],
        order: [Int]
    ) {
        let slots = rankedItems.map(\.index)
        var overrides = route.factOverrides

        // Claim each override against the pre-move identity (progress name + coordinates).
        // Matching happens before any coordinate is rewritten, and one override is never claimed twice.
        var claimed: [Int: Int] = [:]
        if let bag = overrides {
            var taken = Set<Int>()
            for (position, item) in rankedItems.enumerated() {
                let sourceName = progressName(item.waypoint.name, number: position + 1)
                let match = bag.waypoints.indices.first { i in
                    !taken.contains(i)
                        && bag.waypoints[i].sourceName == sourceName
                        && abs(bag.waypoints[i].latitude - item.waypoint.latitude) < 0.0001
                        && abs(bag.waypoints[i].longitude - item.waypoint.longitude) < 0.0001
                }
                if let match {
                    taken.insert(match)
                    claimed[position] = match
                }
            }
        }

        let track = RouteTrackStore.points(for: route)
        var items = order.map { rankedItems[$0].waypoint }
        for index in items.indices {
            let slot = slots[index]
            let point = track.indices.contains(slot)
                ? track[slot]
                : GeoPoint(
                    latitude: items[index].latitude,
                    longitude: items[index].longitude,
                    altitude: items[index].elevation ?? 0,
                    timestamp: nil
                )
            items[index].latitude = point.latitude
            items[index].longitude = point.longitude
            items[index].elevation = point.altitude
            // The override that belonged to the item now at `index` moves with it. An empty GPX name
            // is numbered by position, so its source name follows the new position as well.
            if let match = claimed[order[index]], var bag = overrides {
                bag.waypoints[match].latitude = point.latitude
                bag.waypoints[match].longitude = point.longitude
                bag.waypoints[match].sourceName = progressName(items[index].name, number: index + 1)
                overrides = bag
            }
        }
        let invalid = route.waypoints.filter { !isValid($0) }
        route.waypoints = items + invalid
        route.factOverrides = overrides
        memo = nil
    }

    /// Places a new checkpoint in the longest gap along the track (between ends and existing snaps).
    static func insert(
        _ route: inout SavedRoute,
        name: String,
        cutoff: String?
    ) -> RouteWaypointProgress? {
        let track = RouteTrackStore.points(for: route)
        guard !track.isEmpty else { return nil }
        let rankedItems = ranked(route.waypoints, along: track)
        let snaps = [0] + rankedItems.map(\.index) + [track.count - 1]
        var bestStart = 0
        var bestEnd = max(track.count - 1, 0)
        var bestSpan = -1
        for index in 1..<snaps.count {
            let span = snaps[index] - snaps[index - 1]
            if span > bestSpan {
                bestSpan = span
                bestStart = snaps[index - 1]
                bestEnd = snaps[index]
            }
        }
        let slot = bestStart + max((bestEnd - bestStart) / 2, 0)
        let point = track[min(max(slot, 0), track.count - 1)]
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Progress names that exist now. A new name never repeats one of them, so an existing
        // fact override (matched by name plus coordinates) cannot be mistaken for the new point.
        let used = Set(rankedItems.enumerated().map { position, item in
            progressName(item.waypoint.name, number: position + 1)
        })
        var label = trimmed
        if label.isEmpty {
            var number = rankedItems.count + 1
            label = "CP\(number)"
            while used.contains(label) {
                number += 1
                label = "CP\(number)"
            }
        } else if used.contains(label) {
            var suffix = 2
            while used.contains("\(trimmed) \(suffix)") {
                suffix += 1
            }
            label = "\(trimmed) \(suffix)"
        }
        let waypoint = RouteWaypoint(
            name: label,
            latitude: point.latitude,
            longitude: point.longitude,
            elevation: point.altitude,
            cutoff: cutoff
        )
        route.waypoints.append(waypoint)
        memo = nil
        // The new waypoint is the last array entry. Find its row by that offset, not by coordinates,
        // so a loop or out-and-back with an earlier point at the same place cannot win.
        let newOffset = route.waypoints.count - 1
        let after = ranked(route.waypoints, along: track)
        guard let position = after.firstIndex(where: { $0.offset == newOffset }) else { return nil }
        let rows = progress(waypoints: route.waypoints, points: track)
        return rows.indices.contains(position) ? rows[position] : nil
    }

    private static func ranked(
        _ waypoints: [RouteWaypoint],
        along points: [GeoPoint]
    ) -> [(offset: Int, index: Int, waypoint: RouteWaypoint)] {
        waypoints.enumerated().compactMap { offset, waypoint in
            guard isValid(waypoint) else { return nil }
            let index = points.isEmpty ? 0 : nearestPointIndex(waypoint, points: points)
            return (offset, index, waypoint)
        }.sorted { lhs, rhs in
            if lhs.index != rhs.index { return lhs.index < rhs.index }
            return lhs.offset < rhs.offset
        }
    }

    private static func memoKey(
        waypoints: [RouteWaypoint],
        points: [GeoPoint],
        method: RouteClimbMethod
    ) -> Int {
        var hasher = Hasher()
        hasher.combine(method.rawValue)
        hasher.combine(points.count)
        hasher.combine(waypoints.count)
        let step = max(points.count / 16, 1)
        var index = 0
        while index < points.count {
            hasher.combine(points[index].latitude)
            hasher.combine(points[index].longitude)
            hasher.combine(points[index].altitude)
            index += step
        }
        for waypoint in waypoints {
            hasher.combine(waypoint.name)
            hasher.combine(waypoint.latitude)
            hasher.combine(waypoint.longitude)
            hasher.combine(waypoint.elevation)
        }
        return hasher.finalize()
    }
}

enum RouteFactFieldChange: Equatable {
    /// The field was left blank. Drop the override and show the computed value.
    case clear
    /// Store this many meters. A value that displays the same as the computed one is not stored.
    case set(Double)
    /// Leave whatever override is already saved.
    case invalid
}

enum RouteFactTextChange: Equatable {
    case clear
    case set(String)
}

/// Resolves the route detail card. Overrides live on `SavedRoute` and never touch the GPX.
/// Segment and cumulative overrides are stored independently.
/// The synthetic 终点 card has its own override slot and is not matched like a waypoint.
enum RouteFacts {
    struct Totals: Equatable {
        var distanceMeters: Double
        var ascentMeters: Double
        var descentMeters: Double
        var maxElevationMeters: Double?
    }

    struct Waypoint: Equatable {
        var name: String
        var cutoff: String?
        var segmentDistanceMeters: Double
        var segmentAscentMeters: Double
        var segmentDescentMeters: Double
        var cumulativeDistanceMeters: Double
        var cumulativeAscentMeters: Double
        var cumulativeDescentMeters: Double
    }

    static func parseMeters(_ text: String, kilometers: Bool) -> RouteFactFieldChange {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || clearMarks.contains(trimmed) { return .clear }
        var number = trimmed.replacingOccurrences(of: "公里", with: "")
        number = number.replacingOccurrences(of: "米", with: "")
        number = number.replacingOccurrences(of: " ", with: "")
        number = number.replacingOccurrences(of: ",", with: "")
        guard let value = Double(number), value.isFinite, value >= 0 else { return .invalid }
        let meters = kilometers ? value * 1000 : value
        guard meters.isFinite else { return .invalid }
        return .set(meters)
    }

    static func parseLabel(_ text: String) -> RouteFactTextChange {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || clearMarks.contains(trimmed) { return .clear }
        return .set(trimmed)
    }

    /// Shown beside a waypoint or finish title. A blank field in the editor still clears the override.
    static let missingCutoffLabel = "暂无关门时间"

    static func cutoffLabel(_ cutoff: String?) -> String {
        let trimmed = cutoff?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? missingCutoffLabel : trimmed
    }

    /// Totals, then each real waypoint, then 终点 when needed.
    /// A combined 起终点 becomes a 起点 card (start metrics) plus a final 终点 card
    /// with race totals, so loop races never share one page for both ends.
    static func cards(for route: SavedRoute) -> [RouteDetailCard] {
        var cards: [RouteDetailCard] = [.totals]
        let track = RouteTrackStore.points(for: route)
        let method = route.climbMethod ?? .step
        let rows = RouteCheckpoints.progress(waypoints: route.waypoints, points: track, method: method)
        if let combined = rows.first(where: { RouteCheckpoints.isCombinedStartFinish(name: $0.name) }) {
            cards.append(.waypoint(startProgress(from: combined)))
            for row in rows where row.id != combined.id {
                cards.append(.waypoint(row))
            }
        } else {
            cards.append(contentsOf: rows.map { .waypoint($0) })
        }
        if let finish = RouteCheckpoints.finish(waypoints: route.waypoints, points: track, method: method) {
            cards.append(.finish(finish))
        }
        return cards
    }

    /// The waypoint row the pager shows for `id`. A combined 起终点 is the zeroed 起点 card, so the
    /// editor and `applyWaypoint` compare against the same figures the card paints.
    static func waypointCard(id: Int, route: SavedRoute) -> RouteWaypointProgress? {
        let rows = RouteCheckpoints.progress(
            waypoints: route.waypoints,
            points: RouteTrackStore.points(for: route),
            method: route.climbMethod ?? .step
        )
        guard let row = rows.first(where: { $0.id == id }) else { return nil }
        if RouteCheckpoints.isCombinedStartFinish(name: row.name) {
            return startProgress(from: row)
        }
        return row
    }

    /// Title when the card has no stored rename. A combined 起终点 reads 起点…, other cards keep the GPX name.
    static func defaultWaypointName(_ progress: RouteWaypointProgress) -> String {
        RouteCheckpoints.isCombinedStartFinish(name: progress.name)
            ? RouteCheckpoints.startDisplayName(from: progress.name)
            : progress.name
    }

    /// 起点 page for a combined 起终点. Always start-of-race figures, even when the
    /// GPX point snapped to the track end on a loop. Keeps the waypoint time as 起点时间.
    private static func startProgress(from combined: RouteWaypointProgress) -> RouteWaypointProgress {
        RouteWaypointProgress(
            id: combined.id,
            name: combined.name,
            cutoff: combined.cutoff,
            distanceMeters: 0,
            ascentMeters: 0,
            descentMeters: 0,
            segmentDistanceMeters: 0,
            segmentAscentMeters: 0,
            segmentDescentMeters: 0,
            latitude: combined.latitude,
            longitude: combined.longitude
        )
    }

    static func displayTotals(_ route: SavedRoute) -> Totals {
        let totals = route.factOverrides?.totals
        let track = RouteTrackStore.points(for: route)
        let method = route.climbMethod ?? .step
        return Totals(
            distanceMeters: totals?.distanceMeters ?? RouteStats.distance(track),
            ascentMeters: totals?.ascentMeters ?? RouteStats.ascent(track, method: method),
            descentMeters: totals?.descentMeters ?? RouteStats.descent(track, method: method),
            maxElevationMeters: totals?.maxElevationMeters ?? RouteStats.maxElevation(track)
        )
    }

    static func displayWaypoint(_ progress: RouteWaypointProgress, route: SavedRoute) -> Waypoint {
        let stored = storedWaypoint(route, progress: progress)
        return Waypoint(
            name: stored?.name ?? defaultWaypointName(progress),
            cutoff: stored?.cutoff ?? progress.cutoff,
            segmentDistanceMeters: stored?.segmentDistanceMeters ?? progress.segmentDistanceMeters,
            segmentAscentMeters: stored?.segmentAscentMeters ?? progress.segmentAscentMeters,
            segmentDescentMeters: stored?.segmentDescentMeters ?? progress.segmentDescentMeters,
            cumulativeDistanceMeters: stored?.cumulativeDistanceMeters ?? progress.distanceMeters,
            cumulativeAscentMeters: stored?.cumulativeAscentMeters ?? progress.ascentMeters,
            cumulativeDescentMeters: stored?.cumulativeDescentMeters ?? progress.descentMeters
        )
    }

    /// The finish card. The title is always 终点. Numbers fall back to the track, never to the totals override.
    /// Combined 起终点 keeps its GPX time on the 起点 card as 起点时间; edit the finish card for 关门时间.
    static func displayFinish(_ finish: RouteFinishProgress, route: SavedRoute) -> Waypoint {
        let stored = route.factOverrides?.finish
        return Waypoint(
            name: RouteFinishProgress.title,
            cutoff: stored?.cutoff,
            segmentDistanceMeters: stored?.segmentDistanceMeters ?? finish.segmentDistanceMeters,
            segmentAscentMeters: stored?.segmentAscentMeters ?? finish.segmentAscentMeters,
            segmentDescentMeters: stored?.segmentDescentMeters ?? finish.segmentDescentMeters,
            cumulativeDistanceMeters: stored?.cumulativeDistanceMeters ?? finish.distanceMeters,
            cumulativeAscentMeters: stored?.cumulativeAscentMeters ?? finish.ascentMeters,
            cumulativeDescentMeters: stored?.cumulativeDescentMeters ?? finish.descentMeters
        )
    }

    /// Title-side time when the start card has no 起点时间 yet.
    static let missingStartTimeLabel = "暂无起点时间"

    static func timeLabel(for progress: RouteWaypointProgress, cutoff: String?) -> String {
        if RouteCheckpoints.isCombinedStartFinish(name: progress.name) {
            let trimmed = cutoff?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? missingStartTimeLabel : trimmed
        }
        return cutoffLabel(cutoff)
    }

    /// Pin label. A renamed card uses the override. 起点 / 终点 stay as drawn.
    static func markName(_ mark: RouteCheckpointMark, route: SavedRoute) -> String {
        guard !mark.synthetic, let overrides = route.factOverrides else { return mark.name }
        let chosen = overrides.waypoints.first {
            $0.sourceName == mark.name && close($0, latitude: mark.latitude, longitude: mark.longitude)
        }
        if let name = chosen?.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return mark.name
    }

    static func applyTotals(
        _ route: inout SavedRoute,
        distance: RouteFactFieldChange,
        ascent: RouteFactFieldChange,
        descent: RouteFactFieldChange,
        maxElevation: RouteFactFieldChange
    ) {
        var overrides = route.factOverrides ?? RouteFactOverrides()
        var totals = overrides.totals ?? RouteTotalOverrides()
        let track = RouteTrackStore.points(for: route)
        let method = route.climbMethod ?? .step
        assign(distance, computed: RouteStats.distance(track), kilometers: true, to: &totals.distanceMeters)
        assign(ascent, computed: RouteStats.ascent(track, method: method), kilometers: false, to: &totals.ascentMeters)
        assign(descent, computed: RouteStats.descent(track, method: method), kilometers: false, to: &totals.descentMeters)
        assign(maxElevation, computed: RouteStats.maxElevation(track), kilometers: false, to: &totals.maxElevationMeters)
        overrides.totals = totals
        commit(overrides, to: &route)
    }

    /// Writes one card. A segment change does not rewrite the cumulative fields, and the reverse.
    /// `.invalid` keeps the stored override for that field. `.clear` deletes it.
    static func applyWaypoint(
        _ route: inout SavedRoute,
        progress: RouteWaypointProgress,
        name: RouteFactTextChange,
        cutoff: RouteFactTextChange,
        segmentDistance: RouteFactFieldChange,
        segmentAscent: RouteFactFieldChange,
        segmentDescent: RouteFactFieldChange,
        cumulativeDistance: RouteFactFieldChange,
        cumulativeAscent: RouteFactFieldChange,
        cumulativeDescent: RouteFactFieldChange
    ) {
        var overrides = route.factOverrides ?? RouteFactOverrides()
        var row: RouteWaypointFactOverride
        let existingIndex = waypointIndex(overrides, progress: progress)
        if let existingIndex {
            row = overrides.waypoints[existingIndex]
        } else {
            row = RouteWaypointFactOverride(
                latitude: progress.latitude,
                longitude: progress.longitude,
                sourceName: progress.name
            )
        }
        assign(name, computed: defaultWaypointName(progress), to: &row.name)
        assign(cutoff, computed: progress.cutoff, to: &row.cutoff)
        assign(segmentDistance, computed: progress.segmentDistanceMeters, kilometers: true, to: &row.segmentDistanceMeters)
        assign(segmentAscent, computed: progress.segmentAscentMeters, kilometers: false, to: &row.segmentAscentMeters)
        assign(segmentDescent, computed: progress.segmentDescentMeters, kilometers: false, to: &row.segmentDescentMeters)
        assign(cumulativeDistance, computed: progress.distanceMeters, kilometers: true, to: &row.cumulativeDistanceMeters)
        assign(cumulativeAscent, computed: progress.ascentMeters, kilometers: false, to: &row.cumulativeAscentMeters)
        assign(cumulativeDescent, computed: progress.descentMeters, kilometers: false, to: &row.cumulativeDescentMeters)
        if let existingIndex {
            overrides.waypoints[existingIndex] = row
        } else if !row.isEmpty {
            overrides.waypoints.append(row)
        }
        commit(overrides, to: &route)
    }

    /// Writes the synthetic 终点 card. Does nothing when that card is not shown.
    /// A segment change does not rewrite the cumulative fields, and neither field touches totals or waypoints.
    static func applyFinish(
        _ route: inout SavedRoute,
        cutoff: RouteFactTextChange,
        segmentDistance: RouteFactFieldChange,
        segmentAscent: RouteFactFieldChange,
        segmentDescent: RouteFactFieldChange,
        cumulativeDistance: RouteFactFieldChange,
        cumulativeAscent: RouteFactFieldChange,
        cumulativeDescent: RouteFactFieldChange
    ) {
        guard let finish = RouteCheckpoints.finish(
            waypoints: route.waypoints,
            points: RouteTrackStore.points(for: route),
            method: route.climbMethod ?? .step
        ) else { return }
        var overrides = route.factOverrides ?? RouteFactOverrides()
        var row = overrides.finish ?? RouteFinishFactOverride()
        assign(cutoff, computed: nil, to: &row.cutoff)
        assign(segmentDistance, computed: finish.segmentDistanceMeters, kilometers: true, to: &row.segmentDistanceMeters)
        assign(segmentAscent, computed: finish.segmentAscentMeters, kilometers: false, to: &row.segmentAscentMeters)
        assign(segmentDescent, computed: finish.segmentDescentMeters, kilometers: false, to: &row.segmentDescentMeters)
        assign(cumulativeDistance, computed: finish.distanceMeters, kilometers: true, to: &row.cumulativeDistanceMeters)
        assign(cumulativeAscent, computed: finish.ascentMeters, kilometers: false, to: &row.cumulativeAscentMeters)
        assign(cumulativeDescent, computed: finish.descentMeters, kilometers: false, to: &row.cumulativeDescentMeters)
        overrides.finish = row
        commit(overrides, to: &route)
    }

    private static let clearMarks: Set<String> = ["—", "–", "-", "－", "―"]

    /// Same rounding the card uses: kilometers to two decimals, elevations to the nearest meter.
    private static func sameDisplayed(_ value: Double, _ computed: Double, kilometers: Bool) -> Bool {
        if kilometers {
            return String(format: "%.2f", value / 1000) == String(format: "%.2f", computed / 1000)
        }
        return Int(value.rounded()) == Int(computed.rounded())
    }

    private static func assign(
        _ change: RouteFactFieldChange,
        computed: Double?,
        kilometers: Bool,
        to slot: inout Double?
    ) {
        switch change {
        case .invalid:
            return
        case .clear:
            slot = nil
        case .set(let value):
            if let computed, sameDisplayed(value, computed, kilometers: kilometers) {
                slot = nil
            } else {
                slot = value
            }
        }
    }

    private static func assign(
        _ change: RouteFactTextChange,
        computed: String?,
        to slot: inout String?
    ) {
        switch change {
        case .clear:
            slot = nil
        case .set(let text):
            slot = text == computed ? nil : text
        }
    }

    private static func storedWaypoint(
        _ route: SavedRoute,
        progress: RouteWaypointProgress
    ) -> RouteWaypointFactOverride? {
        guard let overrides = route.factOverrides,
              let index = waypointIndex(overrides, progress: progress) else { return nil }
        return overrides.waypoints[index]
    }

    private static func waypointIndex(
        _ overrides: RouteFactOverrides,
        progress: RouteWaypointProgress
    ) -> Int? {
        overrides.waypoints.indices.first { index in
            let item = overrides.waypoints[index]
            return item.sourceName == progress.name && close(item, latitude: progress.latitude, longitude: progress.longitude)
        }
    }

    private static func close(
        _ override: RouteWaypointFactOverride,
        latitude: Double,
        longitude: Double
    ) -> Bool {
        abs(override.latitude - latitude) < 0.0001 && abs(override.longitude - longitude) < 0.0001
    }

    private static func commit(_ overrides: RouteFactOverrides, to route: inout SavedRoute) {
        var copy = overrides
        copy.waypoints.removeAll { $0.isEmpty }
        if copy.totals?.isEmpty == true {
            copy.totals = nil
        }
        if copy.finish?.isEmpty == true {
            copy.finish = nil
        }
        route.factOverrides = copy.isEmpty ? nil : copy
    }
}

struct ElevationAxisMark: Equatable, Identifiable {
    var id: String
    /// Axis text. Whole-kilometer ticks use `"5"` / `"10"`; the finish uses `Format.kilometers`.
    var name: String
    var distanceMeters: Double
    var fraction: Double
}

struct ElevationAxisLabel: Equatable, Identifiable {
    var id: String
    var name: String
    /// Where the tick is drawn, along the distance axis.
    var tickFraction: Double
    /// Where the short label is drawn. It may shift a little so neighbors stay readable.
    var labelFraction: Double
    var lane: Int
}

/// One segment-card station drawn on the elevation curve.
struct ElevationCheckpointMark: Equatable, Identifiable {
    var id: String
    var name: String
    var distanceMeters: Double
    /// Meters to the next station. Nil on the last card.
    var nextDistanceMeters: Double?
    var fraction: Double
    var altitudeMeters: Double
}

struct ElevationCheckpointLabel: Equatable, Identifiable {
    var id: String
    var name: String
    var cumulativeLabel: String
    var nextLabel: String?
    var tickFraction: Double
    var labelFraction: Double
    var lane: Int
}

/// How wide the elevation curve may grow before the card scrolls horizontally.
enum ElevationProfileLayout {
    /// Stretch long routes so about one kilometer gets this many points of chart width.
    static let pointsPerKilometer: Double = 28
    /// Distance between regular x-axis ticks.
    static let axisStepMeters: Double = 5000
    /// Drop a 5 km tick when it sits this close to the finish label.
    static let finishClearanceMeters: Double = 500

    static func contentWidth(totalKilometers: Double, viewport: Double) -> Double {
        max(max(viewport, 1), max(0, totalKilometers) * pointsPerKilometer)
    }
}

/// Distance ticks and checkpoint callouts for the route-detail elevation profile.
enum ElevationProfileAxis {
    /// `0`, every 5 km, and the finish distance.
    static func marks(for route: SavedRoute) -> [ElevationAxisMark] {
        distanceTicks(totalMeters: RouteStats.distance(RouteTrackStore.points(for: route)))
    }

    static func distanceTicks(totalMeters: Double) -> [ElevationAxisMark] {
        guard totalMeters > 0, totalMeters.isFinite else { return [] }
        var marks: [ElevationAxisMark] = [
            ElevationAxisMark(id: "0", name: "0", distanceMeters: 0, fraction: 0)
        ]
        var step = ElevationProfileLayout.axisStepMeters
        while step < totalMeters - ElevationProfileLayout.finishClearanceMeters {
            let kilometers = Int((step / 1000).rounded())
            marks.append(
                ElevationAxisMark(
                    id: "km\(kilometers)",
                    name: "\(kilometers)",
                    distanceMeters: step,
                    fraction: fraction(step, total: totalMeters)
                )
            )
            step += ElevationProfileLayout.axisStepMeters
        }
        marks.append(
            ElevationAxisMark(
                id: "finish",
                name: Format.kilometers(totalMeters),
                distanceMeters: totalMeters,
                fraction: 1
            )
        )
        return marks
    }

    /// Start / finish callouts: their labels sit on the chart edges, so a leader
    /// stroke becomes a diagonal dashed artifact. Intermediate CPs keep the stroke.
    static func hidesLeader(for mark: ElevationCheckpointMark) -> Bool {
        mark.id == "finish" || mark.fraction <= 0.001 || mark.fraction >= 0.999
    }

    /// Segment cards in track order: real waypoints, then synthetic 终点 when present.
    static func checkpoints(for route: SavedRoute) -> [ElevationCheckpointMark] {
        let points = RouteTrackStore.points(for: route)
        let total = RouteStats.distance(points)
        guard total > 0 else { return [] }
        let samples = RouteStats.altitudeProfile(points, limit: max(points.count, 2))
        let method = route.climbMethod ?? .step
        let rows = RouteCheckpoints.progress(waypoints: route.waypoints, points: points, method: method)
        var stations: [(id: String, name: String, meters: Double)] = []
        for row in rows {
            let shown = RouteFacts.displayWaypoint(row, route: route)
            stations.append(("w\(row.id)", shown.name, shown.cumulativeDistanceMeters))
        }
        if let finish = RouteCheckpoints.finish(waypoints: route.waypoints, points: points, method: method) {
            let shown = RouteFacts.displayFinish(finish, route: route)
            stations.append(("finish", shown.name, shown.cumulativeDistanceMeters))
        }
        return stations.enumerated().map { index, station in
            let next: Double?
            if index + 1 < stations.count {
                next = max(0, stations[index + 1].meters - station.meters)
            } else {
                next = nil
            }
            return ElevationCheckpointMark(
                id: station.id,
                name: station.name,
                distanceMeters: station.meters,
                nextDistanceMeters: next,
                fraction: fraction(station.meters, total: total),
                altitudeMeters: altitude(
                    atKilometers: station.meters / 1000,
                    samples: samples
                )
            )
        }
    }

    /// Every mark keeps its tick. Labels nudge a few points, then step down a lane, rather than disappearing.
    static func labels(
        _ marks: [ElevationAxisMark],
        plotWidth: Double,
        labelWidth: (String) -> Double,
        gap: Double = 3
    ) -> [ElevationAxisLabel] {
        func make(_ mark: ElevationAxisMark, center: Double, lane: Int) -> ElevationAxisLabel {
            let fraction = plotWidth > 1 ? center / plotWidth : mark.fraction
            return ElevationAxisLabel(
                id: mark.id,
                name: mark.name,
                tickFraction: mark.fraction,
                labelFraction: min(1, max(0, fraction)),
                lane: lane
            )
        }
        guard plotWidth > 1 else {
            return marks.map { make($0, center: 0, lane: 0) }
        }
        var boxes: [(lane: Int, lo: Double, hi: Double)] = []
        var placed: [ElevationAxisLabel] = []
        let shiftLimit = 28.0
        let shiftStep = 4.0
        for mark in marks {
            let width = min(max(labelWidth(mark.name), 8), plotWidth)
            let half = width / 2
            let tickX = min(max(mark.fraction, 0), 1) * plotWidth
            var resolved: (center: Double, lane: Int)?
            let laneLimit = max(marks.count, 1)
            search: for lane in 0..<laneLimit {
                var shift = 0.0
                while shift <= shiftLimit {
                    let deltas: [Double] = shift == 0 ? [0] : [shift, -shift]
                    for delta in deltas {
                        let center = min(max(tickX + delta, half), plotWidth - half)
                        let lo = center - half
                        let hi = center + half
                        let blocked = boxes.contains { box in
                            box.lane == lane && hi + gap > box.lo && lo < box.hi + gap
                        }
                        if !blocked {
                            resolved = (center, lane)
                            break search
                        }
                    }
                    shift += shiftStep
                }
            }
            let choice = resolved ?? (
                min(max(tickX, half), plotWidth - half),
                (boxes.map(\.lane).max() ?? -1) + 1
            )
            boxes.append((choice.lane, choice.center - half, choice.center + half))
            placed.append(make(mark, center: choice.center, lane: choice.lane))
        }
        return placed
    }

    /// Checkpoint callouts above the curve. Lanes stack when names would collide.
    static func checkpointLabels(
        _ marks: [ElevationCheckpointMark],
        plotWidth: Double,
        labelWidth: (ElevationCheckpointMark) -> Double,
        gap: Double = 6
    ) -> [ElevationCheckpointLabel] {
        func copy(_ mark: ElevationCheckpointMark, center: Double, lane: Int) -> ElevationCheckpointLabel {
            let fraction = plotWidth > 1 ? center / plotWidth : mark.fraction
            let next: String?
            if let meters = mark.nextDistanceMeters {
                next = "距下一站 \(Format.kilometers(meters)) 公里"
            } else {
                next = nil
            }
            return ElevationCheckpointLabel(
                id: mark.id,
                name: mark.name,
                cumulativeLabel: "累计 \(Format.kilometers(mark.distanceMeters)) 公里",
                nextLabel: next,
                tickFraction: mark.fraction,
                labelFraction: min(1, max(0, fraction)),
                lane: lane
            )
        }
        guard plotWidth > 1 else {
            return marks.map { copy($0, center: 0, lane: 0) }
        }
        var boxes: [(lane: Int, lo: Double, hi: Double)] = []
        var placed: [ElevationCheckpointLabel] = []
        let shiftLimit = 36.0
        let shiftStep = 6.0
        for mark in marks {
            let width = min(max(labelWidth(mark), 24), plotWidth)
            let half = width / 2
            let tickX = min(max(mark.fraction, 0), 1) * plotWidth
            var resolved: (center: Double, lane: Int)?
            let laneLimit = max(marks.count, 1)
            search: for lane in 0..<laneLimit {
                var shift = 0.0
                while shift <= shiftLimit {
                    let deltas: [Double] = shift == 0 ? [0] : [shift, -shift]
                    for delta in deltas {
                        let center = min(max(tickX + delta, half), plotWidth - half)
                        let lo = center - half
                        let hi = center + half
                        let blocked = boxes.contains { box in
                            box.lane == lane && hi + gap > box.lo && lo < box.hi + gap
                        }
                        if !blocked {
                            resolved = (center, lane)
                            break search
                        }
                    }
                    shift += shiftStep
                }
            }
            let choice = resolved ?? (
                min(max(tickX, half), plotWidth - half),
                (boxes.map(\.lane).max() ?? -1) + 1
            )
            boxes.append((choice.lane, choice.center - half, choice.center + half))
            placed.append(copy(mark, center: choice.center, lane: choice.lane))
        }
        return placed
    }

    static func altitude(atKilometers kilometers: Double, samples: [RouteAltitudeSample]) -> Double {
        guard let first = samples.first, let last = samples.last else { return 0 }
        if kilometers <= first.distanceKilometers { return first.altitudeMeters }
        if kilometers >= last.distanceKilometers { return last.altitudeMeters }
        for index in 1..<samples.count {
            let previous = samples[index - 1]
            let next = samples[index]
            guard kilometers <= next.distanceKilometers else { continue }
            let span = next.distanceKilometers - previous.distanceKilometers
            guard span > 0 else { return next.altitudeMeters }
            let unit = (kilometers - previous.distanceKilometers) / span
            return previous.altitudeMeters + (next.altitudeMeters - previous.altitudeMeters) * unit
        }
        return last.altitudeMeters
    }

    private static func fraction(_ distance: Double, total: Double) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, distance / total))
    }
}
