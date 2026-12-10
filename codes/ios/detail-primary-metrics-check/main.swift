import Foundation

// swiftc -swift-version 5 codes/ios/Shared/Models.swift \
//   codes/ios/Shared/TrainingEstimate.swift codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/HeartRateZoneProfile.swift \
//   codes/ios/Shared/HeartRateZoneMath.swift \
//   codes/ios/Shared/HeartRateZoneStore.swift \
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
        .energy
    ],
    "display order matches the detail grid contract"
)

check(
    DetailPrimaryMetricKind.titleMetric(for: .outdoorRunning) == .distance,
    "running promotes distance to the title"
)
check(
    DetailPrimaryMetricKind.titleMetric(for: .functionalStrength) == .energy,
    "strength promotes energy to the title"
)
check(
    DetailPrimaryMetricKind.titleMetric(for: .hiit) == .energy,
    "mixed training promotes energy to the title"
)

check(
    DetailPrimaryMetricKind.summaryTitle(for: baseWorkout(distanceMeters: 10_010)) == "10.01 公里",
    "running title is distance with 公里"
)
let runParts = DetailPrimaryMetricKind.summaryTitleParts(for: baseWorkout(distanceMeters: 10_010))
check(runParts?.value == "10.01" && runParts?.unit == "公里", "running title parts split value and 公里")
check(
    DetailPrimaryMetricKind.summaryTitle(
        for: baseWorkout(sport: .functionalStrength, energyKilocalories: 1_109)
    ) == "1109 千卡",
    "strength title is energy with 千卡"
)
let strengthParts = DetailPrimaryMetricKind.summaryTitleParts(
    for: baseWorkout(sport: .functionalStrength, energyKilocalories: 1_109)
)
check(strengthParts?.value == "1109" && strengthParts?.unit == "千卡", "strength title parts split value and 千卡")
check(
    DetailPrimaryMetricKind.summaryTitle(for: baseWorkout(distanceMeters: 0)) == "—",
    "missing distance title is an em dash"
)
check(
    DetailPrimaryMetricKind.summaryTitleParts(for: baseWorkout(distanceMeters: 0)) == nil,
    "missing distance has no title parts"
)
check(
    DetailPrimaryMetricKind.summaryTitle(
        for: baseWorkout(sport: .hiit, energyKilocalories: 0)
    ) == "—",
    "missing energy title is an em dash"
)
check(
    DetailPrimaryMetricKind.summaryTitleParts(
        for: baseWorkout(sport: .hiit, energyKilocalories: 0)
    ) == nil,
    "missing energy has no title parts"
)

let missingFitness = DetailPrimaryMetricKind.visible(in: baseWorkout())
check(
    !missingFitness.contains(.distance),
    "distance leaves the grid when promoted to the title"
)
check(
    missingFitness == [
        .trainingTime, .elapsedTime, .pace,
        .heartRate, .cadence, .climb,
        .stride, .load, .energy
    ],
    "nine base metrics after distance promotion"
)
check(
    DetailPrimaryMetricKind.rows(in: baseWorkout()).map(\.count) == [3, 3, 3],
    "nine metrics fill three complete rows"
)

let withFitness = DetailPrimaryMetricKind.visible(in: baseWorkout(recovery: 118, vo2: 46.5))
check(
    withFitness == missingFitness,
    "aerobic recovery and VO2 Max never appear on the summary card"
)
check(
    DetailPrimaryMetricKind.rows(in: baseWorkout(recovery: 118, vo2: 46.5)).map(\.count) == [3, 3, 3],
    "fitness numbers do not add rows"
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
        && !strengthEmpty.contains(.stride)
        && !strengthEmpty.contains(.energy),
    "strength drops empty route metrics and promotes energy out of the grid"
)
check(
    strengthEmpty.contains(.trainingTime)
        && strengthEmpty.contains(.elapsedTime)
        && strengthEmpty.contains(.heartRate),
    "strength keeps time and heart rate when present"
)

let strengthProfileClimb = DetailPrimaryMetricKind.visible(
    in: baseWorkout(sport: .functionalStrength, distanceMeters: 0, elevationGainMeters: 0, averageCadence: 0),
    climbMeters: 12
)
check(
    strengthProfileClimb.contains(.climb),
    "strength keeps climb when the displayed climb comes from the elevation profile"
)
check(
    !strengthProfileClimb.contains(.energy),
    "strength energy stays in the title, not the climb row"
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
