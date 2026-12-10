import Foundation

// swiftc -swift-version 5 \
//   codes/ios/Shared/ZoneDwell.swift \
//   codes/ios/Shared/HeartRateZoneProfile.swift \
//   codes/ios/Shared/PaceZoneMath.swift \
//   codes/ios/Shared/PaceAnchorMath.swift \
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

enum SportKind {
    case outdoorRunning
    var isRunFamily: Bool { self == .outdoorRunning }
}

enum HeartRateAnchorMath {
    static let lthrWindowDays = 180
}

struct WorkoutRecord {
    var id: UUID
    var sport: SportKind
    var start: Date
    var trainingDuration: TimeInterval
    var distanceMeters: Double
    var thresholdPaceMarked: Bool = false

    var averagePaceSecPerKm: Double {
        guard distanceMeters > 1, trainingDuration > 0 else { return 0 }
        return trainingDuration / (distanceMeters / 1000)
    }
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

// Friel overlap: Z5a keeps design [0.97, 1.00)×FTPa; slow→fast first match gives Z4 [0.99, 1.06).
let z4 = seven[3]
let z5a = seven[4]
near(z5a.upper, ftpa * 1.00, 0.001, "Z5a design upper 1.00×FTPa")
check(z4.contains(ftpa * 0.99), "0.99×FTPa is in Z4 band")
check(z5a.contains(ftpa * 0.99), "0.99×FTPa also in Z5a band bounds")
check(z5a.contains(ftpa * 0.98), "0.98×FTPa is Z5a")
let overlapIndex = seven.firstIndex(where: { $0.contains(ftpa * 0.99) })
check(overlapIndex == 3, "slow→fast first match assigns 0.99×FTPa to Z4")

// Design fixture captions (FTPa = 5'55"). Allow ±1 s on each clock end.
func parsePaceClock(_ text: String) -> Int? {
    let cleaned = text
        .replacingOccurrences(of: "≥", with: "")
        .replacingOccurrences(of: "<", with: "")
        .replacingOccurrences(of: "\"", with: "")
    let parts = cleaned.split(separator: "'")
    guard parts.count == 2, let minutes = Int(parts[0]), let seconds = Int(parts[1]) else {
        return nil
    }
    return minutes * 60 + seconds
}

func rangeClocksNear(_ actual: String, _ expected: String, _ message: String) {
    let actualParts = actual
        .replacingOccurrences(of: "≥", with: "")
        .replacingOccurrences(of: "<", with: "")
        .split(separator: "–")
        .map(String.init)
    let expectedParts = expected
        .replacingOccurrences(of: "≥", with: "")
        .replacingOccurrences(of: "<", with: "")
        .split(separator: "–")
        .map(String.init)
    check(actualParts.count == expectedParts.count, "\(message) part count (\(actual) vs \(expected))")
    guard actualParts.count == expectedParts.count else { return }
    for index in actualParts.indices {
        guard let a = parsePaceClock(actualParts[index]), let e = parsePaceClock(expectedParts[index]) else {
            check(false, "\(message) parse \(actualParts[index]) / \(expectedParts[index])")
            continue
        }
        check(abs(a - e) <= 1, "\(message)[\(index)]: \(actual) !~ \(expected)")
    }
    if actual.hasPrefix("≥") { check(expected.hasPrefix("≥"), "\(message) ≥ prefix") }
    if actual.hasPrefix("<") { check(expected.hasPrefix("<"), "\(message) < prefix") }
}

rangeClocksNear(maxFive[0].range, "≥7'38\"", "five Z1 range")
rangeClocksNear(maxFive[1].range, "6'45\"–7'38\"", "five Z2 range")
rangeClocksNear(maxFive[2].range, "6'16\"–6'41\"", "five Z3 range")
rangeClocksNear(maxFive[3].range, "5'51\"–6'13\"", "five Z4 range")
rangeClocksNear(maxFive[4].range, "<5'51\"", "five Z5 range")
// 351 s still in Z5 membership; open label must not read as excluding it.
check(maxFive[4].contains(351), "351 s inside Z5 membership")
if let openSeconds = parsePaceClock(maxFive[4].range.replacingOccurrences(of: "<", with: "")) {
    check(351 < openSeconds, "Z5 open label includes 351 s")
}

rangeClocksNear(seven[0].range, "≥7'38\"", "seven Z1 range")
rangeClocksNear(seven[1].range, "6'45\"–7'38\"", "seven Z2 range")
rangeClocksNear(seven[2].range, "6'16\"–6'41\"", "seven Z3 range")
rangeClocksNear(seven[3].range, "5'51\"–6'13\"", "seven Z4 range")
rangeClocksNear(seven[4].range, "5'44\"–5'55\"", "seven Z5a range")
rangeClocksNear(seven[5].range, "5'20\"–5'41\"", "seven Z5b range")
rangeClocksNear(seven[6].range, "<5'20\"", "seven Z5c range")

near(PaceAnchorMath.ftpaFromHalfMarathonPace(366), 355, 1, "HM 6'06\" → FTPa 5'55\"")

let legacyJSON = """
{"method":"maxHR","resting":{"auto":true,"manual":null,"computed":null,"note":""},"max":{"auto":true,"manual":null,"computed":null,"note":""},"lactateThreshold":{"auto":true,"manual":null,"computed":null,"note":""},"updatedAt":0}
""".data(using: .utf8)!
let legacyProfile = try JSONDecoder().decode(HeartRateZoneProfile.self, from: legacyJSON)
check(legacyProfile.thresholdPace.auto, "legacy profile defaults thresholdPace to auto")
check(legacyProfile.thresholdPace.effective == nil, "legacy profile has no computed FTPa")

var withFtpa = HeartRateZoneProfile.draft
withFtpa.method = .maxHR
withFtpa.thresholdPace.computed = 355
let profileBands = PaceZoneMath.bands(withFtpa)
check(profileBands.count == 5, "profile with FTPa yields five bands")
near(profileBands[0].lower, 458, 2, "profile FTPa Z1 lower")

let encoded = try JSONEncoder().encode(withFtpa)
let roundTrip = try JSONDecoder().decode(HeartRateZoneProfile.self, from: encoded)
near(roundTrip.thresholdPace.computed ?? -1, 355, 0.001, "encode round-trip keeps thresholdPace")

let now = Date(timeIntervalSince1970: 1_700_000_000)
let hm = WorkoutRecord(
    id: UUID(),
    sport: .outdoorRunning,
    start: now.addingTimeInterval(-86_400),
    trainingDuration: 90 * 60,
    distanceMeters: 90 * 60 / 366 * 1000
)
let marked = WorkoutRecord(
    id: UUID(),
    sport: .outdoorRunning,
    start: now.addingTimeInterval(-3_600),
    trainingDuration: 30 * 60,
    distanceMeters: 30 * 60 / 340 * 1000,
    thresholdPaceMarked: true
)
let hmOnly = PaceAnchorMath.computeFTPa(workouts: [hm], now: now)
near(hmOnly.value ?? -1, PaceAnchorMath.ftpaFromHalfMarathonPace(366), 1, "HM path ×0.97")
near(hmOnly.sourcePaceSecPerKm ?? -1, 366, 1, "HM note source pace is race avg not FTPa")
let preferMarked = PaceAnchorMath.computeFTPa(workouts: [hm, marked], now: now)
near(preferMarked.value ?? -1, 340, 1, "marked 25–50 min preferred over HM")
near(preferMarked.sourcePaceSecPerKm ?? -1, 340, 1, "marked source pace equals avg")
check(preferMarked.workoutID == marked.id, "marked workout id returned")

if failures.isEmpty {
    print("pace-zone-check ok")
} else {
    for message in failures {
        fputs("FAIL: \(message)\n", stderr)
    }
    exit(1)
}
