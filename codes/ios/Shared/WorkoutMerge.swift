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

    static func suggestedSport(in records: [WorkoutRecord], survivors: [Survivor]) -> SportKind {
        let ids = Set(survivors.map(\.sourceID))
        let pool = records.filter { ids.contains($0.id) }
        let ranked = pool.sorted { lhs, rhs in
            if lhs.trainingDuration != rhs.trainingDuration {
                return lhs.trainingDuration > rhs.trainingDuration
            }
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
