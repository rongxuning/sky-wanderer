import Foundation

// swiftc -swift-version 5 \
//   codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/HeartRateZoneProfile.swift \
//   codes/ios/Shared/PaceZoneMath.swift \
//   codes/ios/pace-zone-check/main.swift \
//   -o /tmp/pace-zone-check && /tmp/pace-zone-check

/// `ZoneDwell` uses these from `Models.swift`. This check does not compile Models.
struct SeriesPoint {
    var second: Double
    var value: Double
}

enum TrainingSeriesMath {
    static let pauseGapSeconds = 30.0
}

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func near(_ actual: Double, _ expected: Double, _ tolerance: Double, _ message: String) {
    check(abs(actual - expected) <= tolerance, "\(message): \(actual) !~ \(expected)")
}

func bandsMatch(_ lhs: [ZoneBand], _ rhs: [ZoneBand], _ message: String) {
    check(lhs.count == rhs.count, "\(message) count")
    guard lhs.count == rhs.count else { return }
    for index in lhs.indices {
        check(lhs[index].name == rhs[index].name, "\(message) name[\(index)]")
        near(lhs[index].lower, rhs[index].lower, 0.001, "\(message) lower[\(index)]")
        let lUpper = lhs[index].upper
        let rUpper = rhs[index].upper
        if lUpper.isInfinite && rUpper.isInfinite {
            continue
        }
        near(lUpper, rUpper, 0.001, "\(message) upper[\(index)]")
    }
}

let ftpa = 355.0

let draft = PaceZoneMath.draftBands
check(draft.count == 5, "draft five bands")
check(
    draft.map(\.name) == ["有氧基础", "有氧耐力", "乳酸阈值", "速度耐力", "冲刺能力"],
    "draft names"
)

let nilFtpa = PaceZoneMath.bands(method: .maxHR, ftpaSecPerKm: nil)
bandsMatch(nilFtpa, draft, "nil FTPa returns draft")
bandsMatch(PaceZoneMath.bands(method: .heartRateReserve, ftpaSecPerKm: nil), draft, "nil FTPa HRR")
bandsMatch(PaceZoneMath.bands(method: .lactateThreshold, ftpaSecPerKm: nil), draft, "nil FTPa LTHR")

var profile = HeartRateZoneProfile.draft
profile.method = .maxHR
bandsMatch(PaceZoneMath.bands(profile), draft, "profile without FTPa uses draft")

let maxFive = PaceZoneMath.bands(method: .maxHR, ftpaSecPerKm: ftpa)
check(maxFive.count == 5, "maxHR five pace bands")
near(maxFive[0].lower, ftpa * 1.29, 2, "Z1 lower")
near(maxFive[4].upper, ftpa * 0.99, 2, "Z5 upper")
check(
    maxFive.map(\.name) == ["有氧基础", "有氧耐力", "乳酸阈值", "速度耐力", "冲刺能力"],
    "five-zone pace names"
)

let hrrFive = PaceZoneMath.bands(method: .heartRateReserve, ftpaSecPerKm: ftpa)
bandsMatch(hrrFive, maxFive, "HRR same five pace table as maxHR")

let seven = PaceZoneMath.bands(method: .lactateThreshold, ftpaSecPerKm: ftpa)
check(seven.count == 7, "Friel seven pace bands")
check(
    seven.map(\.name) == ["恢复", "有氧", "节奏", "次阈", "超阈", "最大摄氧", "无氧"],
    "Friel pace names"
)
near(seven[4].lower, ftpa * 0.97, 1, "Z5a lower")
near(seven[6].upper, ftpa * 0.90, 2, "Z5c upper")

// Friel overlap: Z4 is checked before Z5a (slow→fast). Z5a band stays [0.97, 1.00)×FTPa.
let z4 = seven[3]
let z5a = seven[4]
check(z4.contains(ftpa * 0.99), "0.99×FTPa is Z4")
check(!z5a.contains(ftpa * 0.99), "0.99×FTPa is not Z5a")
check(z5a.contains(ftpa * 0.98), "0.98×FTPa is Z5a")

if failures.isEmpty {
    print("pace-zone-check ok")
} else {
    for message in failures {
        fputs("FAIL: \(message)\n", stderr)
    }
    exit(1)
}