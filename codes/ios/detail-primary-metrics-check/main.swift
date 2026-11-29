import Foundation

// swiftc -swift-version 5 codes/ios/Shared/Models.swift \
//   codes/ios/Shared/TrainingEstimate.swift codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/Formatting.swift codes/ios/Shared/DetailPrimaryMetrics.swift \
//   codes/ios/detail-primary-metrics-check/main.swift \
//   -o /tmp/detail-primary-metrics-check && /tmp/detail-primary-metrics-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func baseWorkout(
    sport: SportKind = .outdoorRunning,
    recovery: Double = 0,
    vo2: Double = 0,
    distanceMeters: Double = 10_000,
    elevationGainMeters: Double = 40,
    averageHeartRate: Double = 150,
    averageCadence: Double = 170,
    energyKilocalories: Double = 600
) -> WorkoutRecord {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    return WorkoutRecord(
        id: UUID(),
        sport: sport,
        start: start,
        end: start.addingTimeInterval(3600),
        distanceMeters: distanceMeters,
        energyKilocalories: energyKilocalories,
        averageHeartRate: averageHeartRate,
        averageCadence: averageCadence,
        elevationGainMeters: elevationGainMeters,
        route: [],
        splits: [],
        heartRate: [],
        cadenceSeries: [],
        paceSeries: [],
        stride: [],
        elevation: [],
        groundContact: [],
        power: [],
        origin: .apple,
        healthKitUUID: nil,
        trainingDurationSeconds: 3600,
        aerobicRecoveryHeartRate: recovery,
        vo2Max: vo2
    )
}

check(
    DetailPrimaryMetricKind.displayOrder == [
        .trainingTime, .elapsedTime, .distance,
        .pace, .heartRate, .cadence,
        .climb, .stride, .load,
        .energy, .aerobicRecoveryHeartRate, .vo2Max
    ],
    "display order matches the detail grid contract"
)

let missingFitness = DetailPrimaryMetricKind.visible(in: baseWorkout())
check(
    missingFitness == Array(DetailPrimaryMetricKind.displayOrder.dropLast(2)),
    "missing recovery and VO2 stay hidden"
)
check(
    DetailPrimaryMetricKind.rows(in: baseWorkout()).map(\.count) == [3, 3, 3, 1],
    "ten base metrics fill three full rows plus energy in column one"
)

let recoveryOnly = DetailPrimaryMetricKind.visible(in: baseWorkout(recovery: 118))
check(
    recoveryOnly.last == .aerobicRecoveryHeartRate,
    "recovery heart rate appends after energy when present"
)
check(
    !recoveryOnly.contains(.vo2Max),
    "VO2 stays hidden when zero"
)
check(
    DetailPrimaryMetricKind.rows(in: baseWorkout(recovery: 118)).map(\.count) == [3, 3, 3, 2],
    "eleven metrics end on a two-cell row"
)

let both = DetailPrimaryMetricKind.visible(in: baseWorkout(recovery: 118, vo2: 46.5))
check(
    Array(both.suffix(2)) == [.aerobicRecoveryHeartRate, .vo2Max],
    "recovery then VO2 when both are present"
)
check(
    DetailPrimaryMetricKind.rows(in: baseWorkout(recovery: 118, vo2: 46.5)).map(\.count) == [3, 3, 3, 3],
    "twelve metrics fill four complete rows"
)

check(SportKind.outdoorRunning.detailShowsRouteModules, "running keeps route modules")
check(SportKind.functionalStrength.detailShowsRouteModules == false, "strength hides route modules")
check(SportKind.hiit.detailShowsRouteModules == false, "mixed training hides route modules")

let strengthEmpty = DetailPrimaryMetricKind.visible(
    in: baseWorkout(
        sport: .functionalStrength,
        distanceMeters: 0,
        elevationGainMeters: 0,
        averageHeartRate: 133,
        averageCadence: 0,
        energyKilocalories: 595
    )
)
check(
    !strengthEmpty.contains(.distance)
        && !strengthEmpty.contains(.pace)
        && !strengthEmpty.contains(.cadence)
        && !strengthEmpty.contains(.climb)
        && !strengthEmpty.contains(.stride),
    "strength drops empty distance / pace / cadence / climb / stride"
)
check(
    strengthEmpty.contains(.trainingTime)
        && strengthEmpty.contains(.elapsedTime)
        && strengthEmpty.contains(.heartRate)
        && strengthEmpty.contains(.energy),
    "strength keeps time, heart rate, and energy when present"
)

let strengthProfileClimb = DetailPrimaryMetricKind.visible(
    in: baseWorkout(sport: .functionalStrength, distanceMeters: 0, elevationGainMeters: 0, averageCadence: 0),
    climbMeters: 12
)
check(
    strengthProfileClimb.contains(.climb),
    "strength keeps climb when the displayed climb comes from the elevation profile"
)

let hiitEmpty = DetailPrimaryMetricKind.visible(
    in: baseWorkout(
        sport: .hiit,
        distanceMeters: 0,
        elevationGainMeters: 0,
        averageHeartRate: 0,
        averageCadence: 0,
        energyKilocalories: 0
    )
)
check(
    hiitEmpty == [.trainingTime, .elapsedTime],
    "mixed training with no optional data keeps only the two clocks"
)

if failures.isEmpty {
    print("detail-primary-metrics-check: ok")
} else {
    fputs("detail-primary-metrics-check failed:\n", stderr)
    for failure in failures {
        fputs("- \(failure)\n", stderr)
    }
    exit(1)
}
