import Foundation

/// Threshold pace (FTPa) in sec/km from saved running workouts.
enum PaceAnchorMath {
    static let halfMarathonPaceFactor = 0.97
    private static let day: TimeInterval = 24 * 60 * 60
    static let ftpaWindowDays = HeartRateAnchorMath.lthrWindowDays

    static func ftpaFromHalfMarathonPace(_ secPerKm: Double) -> Double {
        secPerKm * halfMarathonPaceFactor
    }

    /// - `value`: FTPa (sec/km) for zone math — marked test avg, or HM avg × 0.97.
    /// - `sourcePaceSecPerKm`: the cited workout's average pace (never the scaled FTPa).
    static func computeFTPa(
        workouts: [WorkoutRecord],
        now: Date
    ) -> (value: Double?, note: String, workoutID: UUID?, sourcePaceSecPerKm: Double?) {
        let cutoff = now.addingTimeInterval(-Double(ftpaWindowDays) * day)
        var markedBest: (pace: Double, id: UUID, start: Date)?
        var halfBest: (ftpa: Double, source: Double, id: UUID, start: Date)?

        for workout in workouts {
            guard workout.sport.isRunFamily else { continue }
            guard workout.start >= cutoff, workout.start <= now else { continue }
            let minutes = workout.trainingDuration / 60

            if isMarkedThresholdPaceTest(workout), minutes >= 25, minutes < 50 {
                guard let pace = legalPace(workout.averagePaceSecPerKm) else { continue }
                if let current = markedBest {
                    if workout.start > current.start {
                        markedBest = (pace, workout.id, workout.start)
                    }
                } else {
                    markedBest = (pace, workout.id, workout.start)
                }
                continue
            }

            if minutes >= 50, minutes <= 150 {
                guard let avg = legalPace(workout.averagePaceSecPerKm) else { continue }
                let scaled = ftpaFromHalfMarathonPace(avg)
                if let current = halfBest {
                    if workout.start > current.start {
                        halfBest = (scaled, avg, workout.id, workout.start)
                    }
                } else {
                    halfBest = (scaled, avg, workout.id, workout.start)
                }
            }
        }

        if let markedBest {
            return (
                markedBest.pace,
                "标记的 25–50 分钟阈配速测试平均配速",
                markedBest.id,
                markedBest.pace
            )
        }
        if let halfBest {
            return (
                halfBest.ftpa,
                "180 天内最近的 50–150 分钟跑步均配 × 0.97",
                halfBest.id,
                halfBest.source
            )
        }
        return (nil, "180 天内没有可用的阈配速跑步记录", nil, nil)
    }

    /// P1 UI will persist a mark on workouts; until then this stays false.
    static func isMarkedThresholdPaceTest(_ workout: WorkoutRecord) -> Bool {
        workout.thresholdPaceMarked
    }

    private static func legalPace(_ secPerKm: Double) -> Double? {
        guard secPerKm.isFinite, secPerKm >= 120, secPerKm <= 900 else { return nil }
        return secPerKm
    }
}
