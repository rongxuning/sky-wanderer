import Foundation

/// Builds one local workout from several records. Disk writes stay with the caller.
enum WorkoutMerge {
    static let gapIgnoreSeconds: TimeInterval = 5
    static let gapWarnSeconds: TimeInterval = 30 * 60
    static let gapBlockSeconds: TimeInterval = 2 * 60 * 60
    static let selectionLimit = 8
    static let minimumTrainingSeconds: TimeInterval = 30
    static let minimumDistanceMeters = 1.0

    struct Survivor: Equatable {
        var sourceID: UUID
        var start: Date
        var end: Date
        var keptDistanceMeters: Double
        var keptTrainingSeconds: TimeInterval
    }

    static func survivors(of records: [WorkoutRecord]) -> [Survivor] {
        scan(records).survivors
    }

    struct Preview {
        var survivors: [Survivor]
        var gapSeconds: [TimeInterval]
        var pauseIntervals: [WorkoutPause]
        var warnings: [String]
        var blockedReason: String?
        var sportConflict: Bool
        var suggestedSport: SportKind
        var mergedStart: Date?
        var mergedEnd: Date?
    }

    static func preview(records: [WorkoutRecord], forceLongGap: Bool) -> Preview {
        let scanned = scan(records)
        let survivors = scanned.survivors
        let sports = Set(scanned.ordered.filter { record in
            survivors.contains { $0.sourceID == record.id }
        }.map(\.sport))
        let suggested = suggestedSport(in: scanned.ordered, survivors: survivors)
        var gaps: [TimeInterval] = []
        var pauses: [WorkoutPause] = []
        var warnings: [String] = []
        var blocked: String?
        if survivors.count < 2 {
            blocked = "至少需要 2 条可以合并的记录"
        }
        let mergedStart = survivors.map(\.start).min()
        if survivors.count >= 2, let mergedStart {
            for index in 0..<(survivors.count - 1) {
                let gap = survivors[index + 1].start.timeIntervalSince(survivors[index].end)
                gaps.append(gap)
                guard gap > gapIgnoreSeconds else { continue }
                let startSecond = survivors[index].end.timeIntervalSince(mergedStart)
                let endSecond = survivors[index + 1].start.timeIntervalSince(mergedStart)
                pauses.append(WorkoutPause(startSecond: startSecond, endSecond: endSecond))
                let minutes = Int((gap / 60).rounded())
                if gap > gapBlockSeconds && !forceLongGap {
                    blocked = "中间空档超过 2 小时，暂不合并"
                } else if gap > gapWarnSeconds {
                    warnings.append("中间空档约 \(minutes) 分钟，可能是两趟训练，将记为暂停")
                } else {
                    warnings.append("中间空档约 \(minutes) 分钟，将记为暂停")
                }
            }
        }
        if sports.count > 1 {
            warnings.append("运动类型不同，合并后为「\(suggested.title)」")
        }
        return Preview(
            survivors: survivors,
            gapSeconds: gaps,
            pauseIntervals: WorkoutPause.merged(pauses),
            warnings: warnings,
            blockedReason: blocked,
            sportConflict: sports.count > 1,
            suggestedSport: suggested,
            mergedStart: mergedStart,
            mergedEnd: survivors.map(\.end).max()
        )
    }

    struct Result {
        var record: WorkoutRecord?
        var track: [GeoPoint]
        var blockedReason: String?
    }

    static func build(
        records: [WorkoutRecord],
        sport: SportKind,
        forceLongGap: Bool,
        id: UUID = UUID()
    ) -> Result {
        let preview = preview(records: records, forceLongGap: forceLongGap)
        if let blocked = preview.blockedReason {
            return Result(record: nil, track: [], blockedReason: blocked)
        }
        guard let mergedStart = preview.mergedStart, let mergedEnd = preview.mergedEnd else {
            return Result(record: nil, track: [], blockedReason: "至少需要 2 条可以合并的记录")
        }
        let scanned = scan(records)
        let byID = Dictionary(uniqueKeysWithValues: scanned.ordered.map { ($0.id, $0) })
        let survivors = preview.survivors
        var distancePoints: [(second: Double, value: Double, anchor: Bool)] = []
        var heart: [(second: Double, value: Double, order: Int)] = []
        var cadence: [(second: Double, value: Double, order: Int)] = []
        var pace: [(second: Double, value: Double, order: Int)] = []
        var stride: [(second: Double, value: Double, order: Int)] = []
        var elevation: [(second: Double, value: Double, order: Int)] = []
        var ground: [(second: Double, value: Double, order: Int)] = []
        var power: [(second: Double, value: Double, order: Int)] = []
        var oscillation: [(second: Double, value: Double, order: Int)] = []
        var pauses = preview.pauseIntervals
        var track: [GeoPoint] = []
        var distance = 0.0
        var energy = 0.0
        var climb = 0.0
        var training = 0.0
        var order = 0
        for survivor in survivors {
            guard let source = byID[survivor.sourceID] else { continue }
            let earlier = survivors.last { $0.end == survivor.start && $0.sourceID != survivor.sourceID && precedesIDs($0, survivor, records: scanned.ordered) }
            let ownsStart = earlier == nil
            let delta = survivor.keptDistanceMeters
            let startSecond = survivor.start.timeIntervalSince(mergedStart)
            let endSecond = survivor.end.timeIntervalSince(mergedStart)
            distancePoints.append((startSecond, distance, true))
            appendDistanceInterior(
                source,
                survivor: survivor,
                mergedStart: mergedStart,
                prefix: distance,
                ownsStart: ownsStart,
                into: &distancePoints
            )
            distance += delta
            distancePoints.append((endSecond, distance, true))
            var segmentHeart: [(second: Double, value: Double, order: Int)] = []
            var segmentCadence: [(second: Double, value: Double, order: Int)] = []
            appendSeries(source.heartRate, source: source, survivor: survivor, mergedStart: mergedStart, ownsStart: ownsStart, order: order, into: &segmentHeart)
            appendSeries(source.cadenceSeries, source: source, survivor: survivor, mergedStart: mergedStart, ownsStart: ownsStart, order: order, into: &segmentCadence)
            let segmentPauses = clippedPauses(source, survivor: survivor, mergedStart: mergedStart)
            heart.append(contentsOf: densifyTuples(segmentHeart, pauses: segmentPauses, cadence: false))
            cadence.append(contentsOf: densifyTuples(segmentCadence, pauses: segmentPauses, cadence: true))
            appendSeries(source.paceSeries, source: source, survivor: survivor, mergedStart: mergedStart, ownsStart: ownsStart, order: order, into: &pace)
            appendSeries(source.stride, source: source, survivor: survivor, mergedStart: mergedStart, ownsStart: ownsStart, order: order, into: &stride)
            appendSeries(source.elevation, source: source, survivor: survivor, mergedStart: mergedStart, ownsStart: ownsStart, order: order, into: &elevation)
            appendSeries(source.groundContact, source: source, survivor: survivor, mergedStart: mergedStart, ownsStart: ownsStart, order: order, into: &ground)
            appendSeries(source.power, source: source, survivor: survivor, mergedStart: mergedStart, ownsStart: ownsStart, order: order, into: &power)
            appendSeries(source.verticalOscillation, source: source, survivor: survivor, mergedStart: mergedStart, ownsStart: ownsStart, order: order, into: &oscillation)
            pauses.append(contentsOf: clippedPauses(source, survivor: survivor, mergedStart: mergedStart))
            track.append(contentsOf: trackPoints(source, survivor: survivor, ownsStart: ownsStart))
            let fraction = source.trainingDuration > 0 ? survivor.keptTrainingSeconds / source.trainingDuration : 0
            energy += source.energyKilocalories * fraction
            climb += climbMeters(source, survivor: survivor, ownsStart: ownsStart)
            training += survivor.keptTrainingSeconds
            order += 1
        }
        var heartSeries = collapse(heart)
        var cadenceSeries = collapse(cadence)
        let anyHeartSeries = survivors.contains { byID[$0.sourceID]?.heartRate.isEmpty == false }
        let heartCovered = survivors.allSatisfy { survivor in
            guard let source = byID[survivor.sourceID] else { return true }
            return !source.heartRate.isEmpty || source.averageHeartRate <= 0
        }
        if anyHeartSeries && !heartCovered {
            fillAverage(survivors: survivors, records: byID, mergedStart: mergedStart, pauses: pauses, value: { $0.averageHeartRate }, series: &heartSeries)
        }
        let anyCadenceSeries = survivors.contains { byID[$0.sourceID]?.cadenceSeries.isEmpty == false }
        let cadenceCovered = survivors.allSatisfy { survivor in
            guard let source = byID[survivor.sourceID] else { return true }
            return !source.cadenceSeries.isEmpty || source.averageCadence <= 0
        }
        if anyCadenceSeries && !cadenceCovered {
            fillAverage(survivors: survivors, records: byID, mergedStart: mergedStart, pauses: pauses, value: { $0.averageCadence }, series: &cadenceSeries)
        }
        heartSeries = heartSeries.sorted { $0.second < $1.second }
        cadenceSeries = cadenceSeries.sorted { $0.second < $1.second }
        let mergedPauses = WorkoutPause.merged(pauses)
        let curve = flattened(collapseDistance(distancePoints), pauses: mergedPauses)
        let splits = HealthSeries.splits(
            distanceProgress: curve,
            pauses: mergedPauses,
            heartRate: heartSeries,
            cadence: cadenceSeries,
            trainingDuration: training,
            referenceDistanceMeters: distance,
            laps: [],
            elapsed: mergedEnd.timeIntervalSince(mergedStart)
        )
        let origins = Set(survivors.compactMap { byID[$0.sourceID]?.origin })
        let origin: WorkoutOrigin = origins == [.apple] ? .apple : .simulated
        let sports = Set(survivors.compactMap { byID[$0.sourceID]?.sport })
        let userChangedSport = sport != preview.suggestedSport
        let threshold = sports.count == 1 && !userChangedSport && survivors.contains { byID[$0.sourceID]?.thresholdPaceMarked == true }
        let last = survivors.last
        let lastSource = last.flatMap { byID[$0.sourceID] }
        let endKept = lastSource.map { last?.end == $0.end && mergedEnd == $0.end } ?? false
        var conditions: WorkoutConditions?
        for survivor in survivors {
            if let next = byID[survivor.sourceID]?.conditions {
                conditions = WorkoutConditions.merging(conditions, with: next)
            }
        }
        let routeIDs = survivors.map { byID[$0.sourceID]?.plannedRouteID }
        let planned = routeIDs.allSatisfy { $0 != nil && $0 == routeIDs.first } ? routeIDs.first ?? nil : nil
        let motivation = survivors.compactMap { byID[$0.sourceID]?.motivationLine }.first { !$0.isEmpty }
        let place = survivors.compactMap { byID[$0.sourceID]?.startPlace }.first
        let recovery = endKept ? (lastSource?.heartRateRecovery ?? []) : []
        let recoveryHR = endKept ? (lastSource?.aerobicRecoveryHeartRate ?? 0) : 0
        let vo2 = survivors.reversed().compactMap { byID[$0.sourceID]?.vo2Max }.first { $0 > 0 } ?? 0
        var record = WorkoutRecord(
            id: id,
            sport: sport,
            start: mergedStart,
            end: mergedEnd,
            distanceMeters: distance,
            energyKilocalories: energy,
            averageHeartRate: 0,
            averageCadence: 0,
            elevationGainMeters: climb,
            route: WorkoutTrackStore.summarize(track),
            splits: splits,
            heartRate: heartSeries,
            cadenceSeries: cadenceSeries,
            paceSeries: collapse(pace),
            stride: collapse(stride),
            elevation: collapse(elevation),
            groundContact: collapse(ground),
            power: collapse(power),
            origin: origin,
            healthKitUUID: nil
        )
        record.verticalOscillation = collapse(oscillation)
        record.trainingDurationSeconds = training
        record.conditions = conditions
        record.startPlace = place
        record.distanceProgress = curve
        record.pauseIntervals = mergedPauses
        record.lapMarks = []
        record.motivationLine = motivation
        record.plannedRouteID = planned ?? nil
        record.aerobicRecoveryHeartRate = recoveryHR
        record.vo2Max = vo2
        record.heartRateRecovery = recovery
        record.thresholdPaceMarked = threshold
        record.mergedFromIDs = survivors.map(\.sourceID)
        record.routePointCount = track.count
        record.routeTrackFilename = nil
        record.averageHeartRate = record.resolvedAverageHeartRate
        record.averageCadence = record.resolvedAverageCadence
        if record.averageHeartRate <= 0 {
            record.averageHeartRate = weightedAverage(survivors: survivors, records: byID, value: \.averageHeartRate)
        }
        if record.averageCadence <= 0 {
            record.averageCadence = weightedAverage(survivors: survivors, records: byID, value: \.averageCadence)
        }
        return Result(record: record, track: track, blockedReason: nil)
    }

    private static func precedesIDs(_ earlier: Survivor, _ later: Survivor, records: [WorkoutRecord]) -> Bool {
        guard let left = records.first(where: { $0.id == earlier.sourceID }),
              let right = records.first(where: { $0.id == later.sourceID }) else { return false }
        return precedes(left, right)
    }

    private static func appendDistanceInterior(
        _ source: WorkoutRecord,
        survivor: Survivor,
        mergedStart: Date,
        prefix: Double,
        ownsStart: Bool,
        into points: inout [(second: Double, value: Double, anchor: Bool)]
    ) {
        let base = progress(source, at: survivor.start)
        for point in source.distanceProgress {
            let date = source.start.addingTimeInterval(point.second)
            guard date > survivor.start || (ownsStart && date == survivor.start) else { continue }
            guard date < survivor.end || date == survivor.end else { continue }
            if date == survivor.start || date == survivor.end { continue }
            let value = prefix + max(0, progress(source, at: date) - base)
            points.append((date.timeIntervalSince(mergedStart), value, false))
        }
    }

    private static func appendSeries(
        _ series: [SeriesPoint],
        source: WorkoutRecord,
        survivor: Survivor,
        mergedStart: Date,
        ownsStart: Bool,
        order: Int,
        into bucket: inout [(second: Double, value: Double, order: Int)]
    ) {
        for point in series {
            let date = source.start.addingTimeInterval(point.second)
            let afterStart = date > survivor.start || (ownsStart && date >= survivor.start)
            guard afterStart, date <= survivor.end else { continue }
            if !ownsStart && date == survivor.start { continue }
            bucket.append((date.timeIntervalSince(mergedStart), point.value, order))
        }
    }

    private static func collapse(_ points: [(second: Double, value: Double, order: Int)]) -> [SeriesPoint] {
        let ordered = points.sorted { lhs, rhs in
            if lhs.second != rhs.second { return lhs.second < rhs.second }
            return lhs.order < rhs.order
        }
        var result: [SeriesPoint] = []
        for point in ordered {
            if let last = result.last, abs(last.second - point.second) < 0.000_1 { continue }
            result.append(SeriesPoint(second: point.second, value: point.value))
        }
        return result
    }

    private static func collapseDistance(_ points: [(second: Double, value: Double, anchor: Bool)]) -> [SeriesPoint] {
        let ordered = points.sorted { lhs, rhs in
            if lhs.second != rhs.second { return lhs.second < rhs.second }
            if lhs.anchor != rhs.anchor { return lhs.anchor && !rhs.anchor }
            return lhs.value < rhs.value
        }
        var result: [SeriesPoint] = []
        for point in ordered {
            if let last = result.last, abs(last.second - point.second) < 0.000_1 {
                if point.anchor { result[result.count - 1] = SeriesPoint(second: point.second, value: point.value) }
                continue
            }
            result.append(SeriesPoint(second: point.second, value: point.value))
        }
        return result
    }

    private static func clippedPauses(_ source: WorkoutRecord, survivor: Survivor, mergedStart: Date) -> [WorkoutPause] {
        source.pauseIntervals.compactMap { pause in
            let start = source.start.addingTimeInterval(pause.startSecond)
            let end = source.start.addingTimeInterval(pause.endSecond)
            let clippedStart = max(start, survivor.start)
            let clippedEnd = min(end, survivor.end)
            guard clippedEnd > clippedStart else { return nil }
            return WorkoutPause(
                startSecond: clippedStart.timeIntervalSince(mergedStart),
                endSecond: clippedEnd.timeIntervalSince(mergedStart)
            )
        }
    }

    private static func trackPoints(_ source: WorkoutRecord, survivor: Survivor, ownsStart: Bool) -> [GeoPoint] {
        let points = WorkoutTrackStore.points(for: source)
        let traveled = cumulativeMeters(points)
        let trackLength = traveled.last ?? 0
        return points.enumerated().compactMap { index, point in
            let timestamp: Date
            if let stamped = point.timestamp {
                timestamp = stamped
            } else if points.count == 1 {
                timestamp = source.start
            } else {
                let fraction: Double
                if trackLength > 0 {
                    fraction = traveled[index] / trackLength
                } else {
                    fraction = Double(index) / Double(points.count - 1)
                }
                timestamp = source.start.addingTimeInterval(second(atDistanceFraction: fraction, record: source))
            }
            let afterStart = timestamp > survivor.start || (ownsStart && timestamp >= survivor.start)
            if !ownsStart && timestamp == survivor.start { return nil }
            guard afterStart && timestamp <= survivor.end else { return nil }
            return point
        }
    }

    private static func cumulativeMeters(_ points: [GeoPoint]) -> [Double] {
        var traveled = Array(repeating: 0.0, count: points.count)
        guard points.count > 1 else { return traveled }
        for index in 1..<points.count {
            traveled[index] = traveled[index - 1] + RouteStats.metersBetween(points[index - 1], points[index])
        }
        return traveled
    }

    /// Wall-clock second for a fraction of the route. A distance curve places the
    /// fraction on that curve unless the curve gains distance during a recorded pause.
    /// Otherwise the fraction walks moving time and skips pauses.
    static func second(atDistanceFraction fraction: Double, record: WorkoutRecord) -> Double {
        let clamped = min(1, max(0, fraction))
        let points = usableCurve(record)
        if let first = points.first, let last = points.last, last.value > first.value {
            let target = first.value + (last.value - first.value) * clamped
            if target <= first.value { return first.second }
            if target >= last.value { return last.second }
            guard let upper = points.firstIndex(where: { $0.value >= target }), upper > 0 else {
                return last.second
            }
            let left = points[upper - 1]
            let right = points[upper]
            let span = right.value - left.value
            guard span > 0 else { return right.second }
            let portion = (target - left.value) / span
            return left.second + (right.second - left.second) * portion
        }
        return wallSecond(forMovingFraction: clamped, record: record)
    }

    /// Holds distance still across a pause when the stored curve kept rising through it.
    /// A pause that reaches the end keeps the original final distance.
    static func flattened(_ curve: [SeriesPoint], pauses: [WorkoutPause]) -> [SeriesPoint] {
        var points = curve.sorted { $0.second < $1.second }
        let finalSecond = points.last?.second
        let finalValue = points.last?.value
        let orderedPauses = pauses
            .filter { $0.endSecond > $0.startSecond }
            .sorted { $0.startSecond < $1.startSecond }
        for pause in orderedPauses {
            guard curveRises(during: pause, points: points) else { continue }
            let startValue = curveValue(points, at: pause.startSecond)
            let reachesEnd = finalSecond.map { pause.endSecond >= $0 - 0.000_1 } ?? false
            let hold = reachesEnd ? (finalValue ?? startValue) : startValue
            points.removeAll { $0.second > pause.startSecond && $0.second < pause.endSecond }
            upsert(&points, second: pause.startSecond, value: hold)
            upsert(&points, second: pause.endSecond, value: hold)
            points.sort { $0.second < $1.second }
        }
        if let finalSecond, let finalValue, let last = points.last, last.value + 0.01 < finalValue {
            upsert(&points, second: finalSecond, value: finalValue)
        }
        return points.sorted { $0.second < $1.second }
    }

    private static func usableCurve(_ record: WorkoutRecord) -> [SeriesPoint] {
        let points = record.distanceProgress
            .filter { $0.second.isFinite && $0.value.isFinite }
            .sorted { $0.second < $1.second }
        guard points.count >= 2 else { return [] }
        for pause in record.pauseIntervals where pause.endSecond > pause.startSecond {
            if curveRises(during: pause, points: points) { return [] }
        }
        return points
    }

    /// A pause rises only when a sample inside it gains distance, or when a straight
    /// segment crosses the pause with no flat sample to show that distance held still.
    /// The instant a pause ends is already moving time, so it is not part of the pause.
    private static func curveRises(during pause: WorkoutPause, points: [SeriesPoint]) -> Bool {
        let startValue = curveValue(points, at: pause.startSecond)
        let inside = points.filter { $0.second > pause.startSecond && $0.second < pause.endSecond }
        if inside.contains(where: { $0.value > startValue + 0.01 }) { return true }
        if inside.contains(where: { abs($0.value - startValue) <= 0.01 }) { return false }
        guard let next = points.first(where: { $0.second >= pause.endSecond }) else { return false }
        if next.second > pause.endSecond {
            let previous = points.last(where: { $0.second <= pause.startSecond }) ?? points.first
            return next.value > (previous?.value ?? startValue) + 0.01
        }
        return next.value > startValue + 0.01
    }

    private static func curveValue(_ points: [SeriesPoint], at second: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if second <= first.second { return first.value }
        if second >= last.second { return last.value }
        guard let upper = points.firstIndex(where: { $0.second >= second }), upper > 0 else {
            return last.value
        }
        let left = points[upper - 1]
        let right = points[upper]
        let span = right.second - left.second
        guard span > 0 else { return right.value }
        let portion = (second - left.second) / span
        return left.value + (right.value - left.value) * portion
    }

    private static func upsert(_ points: inout [SeriesPoint], second: Double, value: Double) {
        if let index = points.firstIndex(where: { abs($0.second - second) < 0.000_1 }) {
            points[index] = SeriesPoint(second: second, value: value)
        } else {
            points.append(SeriesPoint(second: second, value: value))
        }
    }

    static func wallSecond(forMovingFraction fraction: Double, record: WorkoutRecord) -> Double {
        let elapsed = record.elapsedDuration
        let total = movingSeconds(record, from: 0, to: elapsed)
        guard total > 0, elapsed > 0 else { return 0 }
        let target = min(1, max(0, fraction)) * total
        if target <= 0 { return 0 }
        if target >= total { return elapsed }
        var low = 0.0
        var high = elapsed
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if movingSeconds(record, from: 0, to: mid) < target {
                low = mid
            } else {
                high = mid
            }
        }
        return high
    }

    private static func climbMeters(_ source: WorkoutRecord, survivor: Survivor, ownsStart: Bool) -> Double {
        let points = trackPoints(source, survivor: survivor, ownsStart: ownsStart)
        let usable = points.filter { $0.altitude.isFinite && $0.altitude != 0 }
        let clipped = survivor.start != source.start || survivor.end != source.end
        if usable.count >= 2 {
            let method = RouteClimb.choose(along: points)
            return RouteClimb.totals(along: points, method: method).gain
        }
        if !clipped { return max(0, source.elevationGainMeters) }
        guard source.trainingDuration > 0 else { return 0 }
        return max(0, source.elevationGainMeters) * (survivor.keptTrainingSeconds / source.trainingDuration)
    }

    private static func fillAverage(
        survivors: [Survivor],
        records: [UUID: WorkoutRecord],
        mergedStart: Date,
        pauses: [WorkoutPause],
        value: (WorkoutRecord) -> Double,
        series: inout [SeriesPoint]
    ) {
        for survivor in survivors {
            guard let source = records[survivor.sourceID] else { continue }
            let reading = value(source)
            guard reading > 0 else { continue }
            let hasSample = series.contains { sample in
                let date = mergedStart.addingTimeInterval(sample.second)
                return date > survivor.start && date <= survivor.end
            }
            if hasSample { continue }
            var second = survivor.start.timeIntervalSince(mergedStart)
            let end = survivor.end.timeIntervalSince(mergedStart)
            while second <= end {
                let paused = pauses.contains { second > $0.startSecond && second < $0.endSecond }
                if !paused {
                    series.append(SeriesPoint(second: second, value: reading))
                }
                second += 15
            }
            if !series.contains(where: { abs($0.second - end) < 0.01 }) {
                series.append(SeriesPoint(second: end, value: reading))
            }
        }
        series.sort { $0.second < $1.second }
    }

    private static func densifyTuples(
        _ points: [(second: Double, value: Double, order: Int)],
        pauses: [WorkoutPause],
        cadence: Bool
    ) -> [(second: Double, value: Double, order: Int)] {
        let series = densify(collapse(points), pauses: pauses, cadence: cadence)
        let order = points.first?.order ?? 0
        return series.map { ($0.second, $0.value, order) }
    }

    private static func densify(_ points: [SeriesPoint], pauses: [WorkoutPause], cadence: Bool) -> [SeriesPoint] {
        let ordered = points.sorted { $0.second < $1.second }
        guard ordered.count >= 2 else { return ordered }
        let gaps = zip(ordered, ordered.dropFirst()).map { $1.second - $0.second }.filter { $0 > 0 }
        let allLong = gaps.allSatisfy { $0 > TrainingSeriesMath.pauseGapSeconds }
        let median = medianGap(gaps)
        var result: [SeriesPoint] = []
        for index in 0..<(ordered.count - 1) {
            let left = ordered[index]
            let right = ordered[index + 1]
            result.append(left)
            let gap = right.second - left.second
            let crossesPause = pauses.contains { pause in
                left.second < pause.endSecond && right.second > pause.startSecond
            }
            guard gap > 15, !crossesPause else { continue }
            let allowed: Bool
            if cadence {
                allowed = allLong || gap <= TrainingSeriesMath.pauseGapSeconds
            } else if allLong {
                allowed = gap <= max(TrainingSeriesMath.pauseGapSeconds, median * 1.5)
            } else {
                allowed = gap <= TrainingSeriesMath.pauseGapSeconds
            }
            guard allowed else { continue }
            var second = left.second + 15
            while second < right.second - 0.01 {
                let fraction = (second - left.second) / gap
                let value = left.value + (right.value - left.value) * fraction
                result.append(SeriesPoint(second: second, value: value))
                second += 15
            }
        }
        if let last = ordered.last { result.append(last) }
        return result
    }

    private static func medianGap(_ gaps: [Double]) -> Double {
        let sorted = gaps.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted[sorted.count / 2]
    }

    private static func weightedAverage(
        survivors: [Survivor],
        records: [UUID: WorkoutRecord],
        value: KeyPath<WorkoutRecord, Double>
    ) -> Double {
        var total = 0.0
        var weight = 0.0
        for survivor in survivors {
            guard let source = records[survivor.sourceID] else { continue }
            let reading = source[keyPath: value]
            guard reading > 0, survivor.keptTrainingSeconds > 0 else { continue }
            total += reading * survivor.keptTrainingSeconds
            weight += survivor.keptTrainingSeconds
        }
        return weight > 0 ? total / weight : 0
    }

    static func suggestedSport(in records: [WorkoutRecord], survivors: [Survivor]) -> SportKind {
        var kept: [UUID: TimeInterval] = [:]
        for survivor in survivors {
            kept[survivor.sourceID, default: 0] += survivor.keptTrainingSeconds
        }
        let pool = records.filter { kept[$0.id] != nil }
        let ranked = pool.sorted { lhs, rhs in
            let left = kept[lhs.id] ?? 0
            let right = kept[rhs.id] ?? 0
            if left != right { return left > right }
            return lhs.start < rhs.start
        }
        return ranked.first?.sport ?? .other
    }

    struct Scan {
        var ordered: [WorkoutRecord]
        var survivors: [Survivor]
        var ignoredIDs: [UUID]
    }

    static func scan(_ records: [WorkoutRecord]) -> Scan {
        let ordered = records.sorted(by: precedes)
        var occupancy: [(start: Date, end: Date)] = []
        var survivors: [Survivor] = []
        var ignored: [UUID] = []
        for record in ordered {
            let fragments = subtract(start: record.start, end: record.end, occupancy: occupancy)
            let candidates = fragments.compactMap { fragment -> Survivor? in
                let distance = distanceDelta(record, from: fragment.start, to: fragment.end)
                let training = trainingSeconds(record, from: fragment.start, to: fragment.end)
                guard fragment.end > fragment.start else { return nil }
                return Survivor(
                    sourceID: record.id,
                    start: fragment.start,
                    end: fragment.end,
                    keptDistanceMeters: distance,
                    keptTrainingSeconds: training
                )
            }
            let training = candidates.reduce(0.0) { $0 + $1.keptTrainingSeconds }
            let distance = candidates.reduce(0.0) { $0 + $1.keptDistanceMeters }
            if candidates.isEmpty || (training < minimumTrainingSeconds && distance < minimumDistanceMeters) {
                ignored.append(record.id)
                continue
            }
            survivors.append(contentsOf: candidates)
            for candidate in candidates {
                occupancy.append((candidate.start, candidate.end))
            }
        }
        survivors.sort { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.sourceID.uuidString < rhs.sourceID.uuidString
        }
        return Scan(ordered: ordered, survivors: survivors, ignoredIDs: ignored)
    }

    static func precedes(_ lhs: WorkoutRecord, _ rhs: WorkoutRecord) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        if lhs.elapsedDuration != rhs.elapsedDuration { return lhs.elapsedDuration > rhs.elapsedDuration }
        if lhs.trainingDuration != rhs.trainingDuration { return lhs.trainingDuration > rhs.trainingDuration }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    static func subtract(
        start: Date,
        end: Date,
        occupancy: [(start: Date, end: Date)]
    ) -> [(start: Date, end: Date)] {
        var pieces = [(start: start, end: end)]
        for occupied in occupancy {
            var next: [(start: Date, end: Date)] = []
            for piece in pieces {
                if piece.end < occupied.start || occupied.end < piece.start {
                    next.append(piece)
                    continue
                }
                if piece.start < occupied.start {
                    next.append((piece.start, min(piece.end, occupied.start)))
                }
                if occupied.end < piece.end {
                    next.append((occupied.end, piece.end))
                }
            }
            pieces = next.filter { $0.end > $0.start }
        }
        return pieces
    }

    static func progress(_ record: WorkoutRecord, at date: Date) -> Double {
        let second = date.timeIntervalSince(record.start)
        let points = usableCurve(record)
        guard let first = points.first, let last = points.last else {
            let total = movingSeconds(record, from: 0, to: record.elapsedDuration)
            guard total > 0 else { return 0 }
            let fraction = min(1, max(0, movingSeconds(record, from: 0, to: second) / total))
            return record.distanceMeters * fraction
        }
        if second <= first.second { return first.value }
        if second >= last.second { return last.value }
        guard let upper = points.firstIndex(where: { $0.second >= second }), upper > 0 else {
            return last.value
        }
        let left = points[upper - 1]
        let right = points[upper]
        let span = right.second - left.second
        guard span > 0 else { return right.value }
        let fraction = (second - left.second) / span
        return left.value + (right.value - left.value) * fraction
    }

    static func distanceDelta(_ record: WorkoutRecord, from start: Date, to end: Date) -> Double {
        max(0, progress(record, at: end) - progress(record, at: start))
    }

    static func trainingSeconds(_ record: WorkoutRecord, from start: Date, to end: Date) -> TimeInterval {
        let from = start.timeIntervalSince(record.start)
        let to = end.timeIntervalSince(record.start)
        let moving = movingSeconds(record, from: from, to: to)
        let sourceMoving = movingSeconds(record, from: 0, to: record.elapsedDuration)
        guard sourceMoving > 0 else { return moving }
        // `trainingDuration` already excludes pauses. Scale only when the stored
        // moving time is shorter than the wall clock left after recorded pauses.
        let scale = min(1, record.trainingDuration / sourceMoving)
        return moving * scale
    }

    static func movingSeconds(_ record: WorkoutRecord, from start: Double, to end: Double) -> TimeInterval {
        let wall = end - start
        guard wall > 0 else { return 0 }
        let paused = WorkoutPause.overlap(record.pauseIntervals, from: start, to: end)
        return max(0, wall - paused)
    }
}
