import Foundation

/// Primary metrics on the workout detail summary card.
/// Order matches the three-column grid: 训练时间 → … → 负荷 → 能量.
/// Distance (or energy for strength / mixed) leaves the grid and becomes the card title.
/// Aerobic recovery HR and VO2 Max stay off the summary card.
/// Strength and mixed training also drop empty cells (pace, cadence, and the rest).
enum DetailPrimaryMetricKind: String, CaseIterable, Equatable, Hashable {
    case trainingTime
    case elapsedTime
    case distance
    case pace
    case heartRate
    case cadence
    case climb
    case stride
    case load
    case energy

    /// Fixed display order for the summary grid (before title promotion).
    static let displayOrder: [DetailPrimaryMetricKind] = [
        .trainingTime,
        .elapsedTime,
        .distance,
        .pace,
        .heartRate,
        .cadence,
        .climb,
        .stride,
        .load,
        .energy
    ]

    /// Metric shown as the summary-card title instead of the sport name.
    /// Strength and mixed training promote energy; every other sport promotes distance.
    static func titleMetric(for sport: SportKind) -> DetailPrimaryMetricKind {
        switch sport {
        case .functionalStrength, .hiit:
            return .energy
        case .outdoorRunning, .indoorRunning, .trailRunning, .outdoorWalking, .hiking, .other:
            return .distance
        }
    }

    /// Card title: `10.01 公里` or `1109 千卡`, or 「—」 when that value is missing.
    static func summaryTitle(for workout: WorkoutRecord) -> String {
        if let parts = summaryTitleParts(for: workout) {
            return "\(parts.value) \(parts.unit)"
        }
        return "—"
    }

    /// Value and unit for the summary-card title, so the number can be styled alone.
    /// Nil when the promoted metric is missing (title shows 「—」).
    static func summaryTitleParts(for workout: WorkoutRecord) -> (value: String, unit: String)? {
        switch titleMetric(for: workout.sport) {
        case .energy:
            guard workout.energyKilocalories > 0 else { return nil }
            return ("\(Int(workout.energyKilocalories.rounded()))", "千卡")
        case .distance:
            guard workout.distanceMeters > 1 else { return nil }
            return (Format.kilometers(workout.distanceMeters), "公里")
        default:
            return nil
        }
    }

    /// Kinds that appear for this workout. The title metric never appears in the grid.
    /// Strength / mixed training also hide any metric that would render as 「—」.
    /// `climbMeters` is the climb the summary sheet actually displays; nil falls back to the stored gain.
    static func visible(in workout: WorkoutRecord, climbMeters: Double? = nil) -> [DetailPrimaryMetricKind] {
        let omitEmpty = !workout.sport.detailShowsRouteModules
        let climb = climbMeters ?? workout.elevationGainMeters
        let promoted = titleMetric(for: workout.sport)
        return displayOrder.filter { kind in
            if kind == promoted { return false }
            guard omitEmpty else { return true }
            return hasStoredValue(kind, in: workout, climbMeters: climb)
        }
    }

    /// Chunks visible kinds into rows of up to three for the detail grid.
    static func rows(in workout: WorkoutRecord, climbMeters: Double? = nil) -> [[DetailPrimaryMetricKind]] {
        let items = visible(in: workout, climbMeters: climbMeters)
        var rows: [[DetailPrimaryMetricKind]] = []
        var index = 0
        while index < items.count {
            let end = min(index + 3, items.count)
            rows.append(Array(items[index..<end]))
            index = end
        }
        return rows
    }

    /// Same emptiness rules the detail sheet uses for 「—」 cells.
    private static func hasStoredValue(
        _ kind: DetailPrimaryMetricKind,
        in workout: WorkoutRecord,
        climbMeters: Double
    ) -> Bool {
        switch kind {
        case .trainingTime, .elapsedTime:
            return true
        case .distance:
            return workout.distanceMeters > 1
        case .pace:
            return Format.pace(workout.averagePaceSecPerKm) != "—"
        case .heartRate:
            return Format.integer(workout.resolvedAverageHeartRate) != "—"
        case .cadence:
            return Format.integer(workout.resolvedAverageCadence) != "—"
        case .climb:
            return climbMeters > 0
        case .stride:
            return workout.averageStrideMeters > 0
        case .load:
            return workout.sessionLoad > 0
        case .energy:
            return workout.energyKilocalories > 0
        }
    }
}
