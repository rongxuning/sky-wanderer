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
    StartGPSGate.progress(accuracyMeters: 20, readyMeters: 25),
    1,
    0.001,
    "phone-or-watch alone ready fills ring"
)
check(
    StartGPSGate.isReady(accuracyMeters: 20, readyMeters: 25),
    "20m ready outdoors"
)
check(
    !StartGPSGate.isReady(accuracyMeters: 80, readyMeters: 25),
    "80m not ready"
)
check(LiveSensorSource.watch.rawValue == "watch", "source watch raw")
check(LiveSensorSource.phone.rawValue == "phone", "source phone raw")
check(
    StartArmingCancelPolicy.shouldEndWatchPrewarm(launching: false, liveSessionRunning: false),
    "leaving GPS/GO without starting ends the watch prewarm"
)
check(
    !StartArmingCancelPolicy.shouldEndWatchPrewarm(launching: true, liveSessionRunning: false),
    "GO keeps the parked watch mirror"
)
check(
    !StartArmingCancelPolicy.shouldEndWatchPrewarm(launching: false, liveSessionRunning: true),
    "a resumed live workout is not cancelled when the start page disappears"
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