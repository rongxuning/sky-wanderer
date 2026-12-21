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
        let points = record.distanceProgress
            .filter { $0.second.isFinite && $0.value.isFinite }
            .sorted { $0.second < $1.second }
        guard let first = points.first, let last = points.last else {
            let span = record.elapsedDuration
            guard span > 0 else { return 0 }
            let fraction = min(1, max(0, second / span))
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
        let wall = end.timeIntervalSince(start)
        guard wall > 0 else { return 0 }
        let from = start.timeIntervalSince(record.start)
        let to = end.timeIntervalSince(record.start)
        let paused = WorkoutPause.overlap(record.pauseIntervals, from: from, to: to)
        let moving = max(0, wall - paused)
        let sourceWall = record.elapsedDuration
        guard sourceWall > 0 else { return moving }
        let scale = record.trainingDuration / sourceWall
        return moving * scale
    }
}
