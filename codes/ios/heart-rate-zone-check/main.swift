import Foundation

/// Minimal symbols `ZoneDwell.swift` needs when this check is built without the app module.
struct SeriesPoint: Codable, Hashable, Identifiable {
    var second: Double
    var value: Double
    var id: Double { second }
}

enum TrainingSeriesMath {
    static let pauseGapSeconds = 30.0
}

// swiftc -swift-version 5 \
//   codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/HeartRateZoneProfile.swift \
//   codes/ios/Shared/HeartRateZoneMath.swift \
//   codes/ios/heart-rate-zone-check/main.swift \
//   -o /tmp/heart-rate-zone-check && /tmp/heart-rate-zone-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func near(_ actual: Double, _ expected: Double, _ tolerance: Double, _ message: String) {
    check(abs(actual - expected) <= tolerance, "\(message): \(actual) !~ \(expected)")
}

var p = HeartRateZoneProfile.draft
p.max.auto = false
p.max.manual = 198
p.resting.auto = false
p.resting.manual = 54
p.lactateThreshold.auto = false
p.lactateThreshold.manual = 175

p.method = .maxHR
let maxBands = HeartRateZoneMath.bands(p)
check(maxBands.count == 5, "maxHR five bands")
check(maxBands[0].range.contains("50") || maxBands[0].lower == 198 * 0.5, "Z1 from 50%")
near(maxBands[0].lower, 99, 0.6, "50% of 198")
near(maxBands[4].lower, 178.2, 0.6, "90% of 198")

p.method = .heartRateReserve
let hrrBands = HeartRateZoneMath.bands(p)
near(hrrBands[0].lower, 54 + 0.5 * (198 - 54), 0.6, "HRR 50%")
check(hrrBands.count == 5, "HRR five")

p.method = .lactateThreshold
let friel = HeartRateZoneMath.bands(p)
check(friel.count == 7, "Friel seven")
check(
    friel.map(\.name) == ["恢复", "有氧", "节奏", "次阈", "超阈", "最大摄氧", "无氧"],
    "Friel names"
)
near(friel[1].lower, 175 * 0.85, 0.6, "Z2 85%")
near(friel[4].lower, 175 * 1.00, 0.6, "Z5a 100%")
check(HeartRateZoneMath.edwardsWeight(bandIndex: 6, method: .lactateThreshold) == 5, "Z5c weight 5")
check(HeartRateZoneMath.edwardsWeight(bandIndex: 4, method: .maxHR) == 5, "Z5 weight 5")
check(friel[1].contains(148.75), "148.75 is Z2 exact lower")
check(!friel[1].contains(148.74), "just under Z2 stays out")
check(friel[1].range == "149–157" || friel[1].range.hasPrefix("149"), "Z2 label starts at 149 not 148")

if failures.isEmpty {
    print("heart-rate-zone-check ok")
} else {
    for message in failures {
        fputs("FAIL: \(message)\n", stderr)
    }
    exit(1)
}