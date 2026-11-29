import Foundation

/// Primary metrics on the workout detail summary card.
/// Order matches the three-column grid: 训练时间 → … → 负荷 → 能量（第四行第一列）→ 有氧恢复心率 → 最大摄氧量.
/// Recovery HR and VO2 Max stay out of the grid when their stored values are missing.
/// Strength and mixed training also drop empty cells (distance, pace, and the rest).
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
    case aerobicRecoveryHeartRate
    case vo2Max

    /// Fixed display order for the summary grid.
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
        .energy,
        .aerobicRecoveryHeartRate,
        .vo2Max
    ]

    /// Kinds that appear for this workout. Optional fitness numbers drop out when ≤ 0.
    /// Strength / mixed training also hide any metric that would render as 「—」.
    /// `climbMeters` is the climb the summary sheet actually displays; nil falls back to the stored gain.
    static func visible(in workout: WorkoutRecord, climbMeters: Double? = nil) -> [DetailPrimaryMetricKind] {
        let omitEmpty = !workout.sport.detailShowsRouteModules
        let climb = climbMeters ?? workout.elevationGainMeters
        return displayOrder.filter { kind in
            switch kind {
            case .aerobicRecoveryHeartRate:
                return workout.aerobicRecoveryHeartRate > 0
            case .vo2Max:
                return workout.vo2Max > 0
            default:
                guard omitEmpty else { return true }
                return hasStoredValue(kind, in: workout, climbMeters: climb)
            }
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
        case .aerobicRecoveryHeartRate:
            return workout.aerobicRecoveryHeartRate > 0
        case .vo2Max:
            return workout.vo2Max > 0
        }
    }
}
