import Foundation

/// Primary metrics on the workout detail summary card.
/// Order matches the three-column grid: 训练时间 → … → 能量 → 有氧恢复心率 → 最大摄氧量.
/// Recovery HR and VO2 Max stay out of the grid when their stored values are missing.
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
    static func visible(in workout: WorkoutRecord) -> [DetailPrimaryMetricKind] {
        displayOrder.filter { kind in
            switch kind {
            case .aerobicRecoveryHeartRate:
                return workout.aerobicRecoveryHeartRate > 0
            case .vo2Max:
                return workout.vo2Max > 0
            default:
                return true
            }
        }
    }

    /// Chunks visible kinds into rows of up to three for the detail grid.
    static func rows(in workout: WorkoutRecord) -> [[DetailPrimaryMetricKind]] {
        let items = visible(in: workout)
        var rows: [[DetailPrimaryMetricKind]] = []
        var index = 0
        while index < items.count {
            let end = min(index + 3, items.count)
            rows.append(Array(items[index..<end]))
            index = end
        }
        return rows
    }
}
