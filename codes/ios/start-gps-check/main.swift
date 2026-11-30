import Foundation

// swiftc -swift-version 5 codes/ios/Shared/StartGPSGate.swift \
//   codes/ios/start-gps-check/main.swift \
//   -o /tmp/start-gps-check && /tmp/start-gps-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func near(_ actual: Double, _ expected: Double, _ tolerance: Double, _ message: String) {
    check(abs(actual - expected) <= tolerance, "\(message): \(actual) !~ \(expected)")
}

check(StartGPSGate.label(phase: .idle) == "开始", "idle label")
check(StartGPSGate.label(phase: .acquiring) == "GPS", "acquiring label")
check(StartGPSGate.label(phase: .ready) == "GO", "ready label")

near(StartGPSGate.progress(accuracyMeters: nil, readyMeters: 25), 0, 0.001, "unknown accuracy is empty")
near(StartGPSGate.progress(accuracyMeters: 120, readyMeters: 25), 0, 0.001, "weak fix is empty")
near(StartGPSGate.progress(accuracyMeters: 25, readyMeters: 25), 1, 0.001, "ready accuracy fills the ring")
near(StartGPSGate.progress(accuracyMeters: 10, readyMeters: 25), 1, 0.001, "stronger than ready stays full")
near(StartGPSGate.progress(accuracyMeters: 62.5, readyMeters: 25), 0.5, 0.02, "midway accuracy is half ring")

check(StartGPSGate.isReady(accuracyMeters: 20, readyMeters: 25), "20m is ready outdoors")
check(!StartGPSGate.isReady(accuracyMeters: 40, readyMeters: 25), "40m is not ready outdoors")
check(StartGPSGate.isReady(accuracyMeters: 100, readyMeters: 150), "indoor ready accepts a coarse fix")

near(
    StartGPSGate.combinedProgress(
        phoneAccuracyMeters: 20,
        watchAccuracyMeters: 80,
        watchRequired: true,
        readyMeters: 25
    ),
    StartGPSGate.progress(accuracyMeters: 80, readyMeters: 25),
    0.001,
    "combined progress follows the weaker device"
)
near(
    StartGPSGate.combinedProgress(
        phoneAccuracyMeters: 20,
        watchAccuracyMeters: nil,
        watchRequired: false,
        readyMeters: 25
    ),
    1,
    0.001,
    "phone-only ignores a missing watch"
)
near(
    StartGPSGate.combinedProgress(
        phoneAccuracyMeters: 62.5,
        watchAccuracyMeters: nil,
        watchRequired: true,
        readyMeters: 25
    ),
    0.5,
    0.02,
    "watch required but silent still shows phone GPS progress"
)
near(
    StartGPSGate.combinedProgress(
        phoneAccuracyMeters: 20,
        watchAccuracyMeters: nil,
        watchRequired: true,
        readyMeters: 25
    ),
    1,
    0.001,
    "ready phone keeps a full ring while waiting on the watch"
)

check(
    StartGPSGate.isCombinedReady(
        phoneAccuracyMeters: 20,
        watchAccuracyMeters: 20,
        watchRequired: true,
        readyMeters: 25,
        acquiringForSeconds: 1
    ),
    "both devices ready → GO"
)
check(
    !StartGPSGate.isCombinedReady(
        phoneAccuracyMeters: 20,
        watchAccuracyMeters: 80,
        watchRequired: true,
        readyMeters: 25,
        acquiringForSeconds: 1
    ),
    "weak watch blocks GO early"
)
check(
    StartGPSGate.isCombinedReady(
        phoneAccuracyMeters: 20,
        watchAccuracyMeters: 80,
        watchRequired: true,
        readyMeters: 25,
        acquiringForSeconds: 12
    ),
    "silent or slow watch gives up after the wait"
)
check(
    StartGPSGate.isCombinedReady(
        phoneAccuracyMeters: 20,
        watchAccuracyMeters: nil,
        watchRequired: false,
        readyMeters: 25,
        acquiringForSeconds: 0
    ),
    "no watch required → phone alone arms GO"
)

let acquire = PhoneWatchGPSWarmup.acquireMessage()
check(PhoneWatchGPSWarmup.parseCommand(acquire) == .acquire, "acquire command parses")
let status = PhoneWatchGPSWarmup.statusMessage(accuracyMeters: 18, ready: true)
let parsed = PhoneWatchGPSWarmup.parseStatus(status)
check(parsed?.ready == true, "status ready flag")
near(parsed?.accuracy ?? -1, 18, 0.001, "status accuracy")

if failures.isEmpty {
    print("start-gps-check: ok")
} else {
    for failure in failures {
        print("FAIL \(failure)")
    }
    exit(1)
}
