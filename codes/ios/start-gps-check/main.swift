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

// Opening the training map.
check(StartMapLocate.followsUser(manual: false, automatic: true, coursePointCount: 0), "opening a free run follows the user")
check(StartMapLocate.followsUser(manual: false, automatic: true, coursePointCount: 1), "a single point is not a course")
check(!StartMapLocate.followsUser(manual: false, automatic: true, coursePointCount: 20), "opening with a course frames course and user")
check(StartMapLocate.followsUser(manual: true, automatic: false, coursePointCount: 20), "manual locate still centers over a course")
check(!StartMapLocate.followsUser(manual: false, automatic: false, coursePointCount: 0), "a pan releases the camera")

var foreground = StartMapLocate.ForegroundReturn()
check(!foreground.returned(active: false, background: false), "a system prompt is not a return")
check(!foreground.returned(active: true, background: false), "closing a system prompt keeps the camera")
check(!foreground.returned(active: false, background: true), "going to background waits")
check(!foreground.returned(active: false, background: false), "inactive on the way back waits")
check(foreground.returned(active: true, background: false), "coming back from background locates again")
check(!foreground.returned(active: true, background: false), "one return locates once")

let now = Date(timeIntervalSince1970: 1_800_000_000)
func seed(_ age: TimeInterval, accuracy: Double = 30, shownAge: TimeInterval? = nil, approximate: Bool = false) -> Bool {
    StartMapLocate.acceptsDisplaySeed(
        timestamp: now.addingTimeInterval(-age),
        accuracyMeters: accuracy,
        shownTimestamp: shownAge.map { now.addingTimeInterval(-$0) },
        approximate: approximate,
        now: now
    )
}
check(seed(60), "a recent cached fix can fill an empty map")
check(!seed(StartMapLocate.displaySeedMaxAge + 1), "an old cached fix stays off the map")
check(!seed(60, accuracy: -1), "an invalid cached fix stays off the map")
check(!seed(60, accuracy: .nan), "a non-finite accuracy stays off the map")
check(!seed(-60), "a fix from the future stays off the map")
check(seed(60, shownAge: 3600), "a newer cached fix replaces an older marker")
check(!seed(120, shownAge: 60), "an older cached fix never replaces a newer marker")
check(!seed(60, shownAge: 60), "the same fix is not applied twice")
check(seed(20 * 60, accuracy: 3000, approximate: true), "approximate location accepts its slower updates")

check(StartMapLocate.shouldRestartUpdates(hasFreshFix: false, paused: false), "a stale fix restarts updates")
check(StartMapLocate.shouldRestartUpdates(hasFreshFix: true, paused: true), "paused updates restart even with a fresh fix")
check(!StartMapLocate.shouldRestartUpdates(hasFreshFix: true, paused: false), "running updates with a fresh fix keep going")

check(StartMapLocate.retryDelay(attempt: 0) != nil, "a missing fix is retried")
check(StartMapLocate.retryDelay(attempt: StartMapLocate.retryDelays.count) == nil, "retries stop")
check(StartMapLocate.retryDelay(attempt: -1) == nil, "negative attempt does not retry")

check(!StartMapLocate.userLeftFrame(x: 200, y: 400, width: 400, height: 800), "centered user stays framed")
check(StartMapLocate.userLeftFrame(x: 450, y: 400, width: 400, height: 800), "user past the right edge needs a refit")
check(StartMapLocate.userLeftFrame(x: 200, y: 790, width: 400, height: 800), "user at the bottom edge needs a refit")
check(!StartMapLocate.userLeftFrame(x: 0, y: 0, width: 0, height: 0), "an unlaid map does not refit")
// GeoFit pads 1.6x, so a fitted edge sits (1 - 1/1.6) / 2 = 18.75% inside.
check(!StartMapLocate.userLeftFrame(x: 75, y: 150, width: 400, height: 800), "a freshly fitted user stays framed")

if failures.isEmpty {
    print("start-gps-check: ok")
} else {
    for failure in failures {
        print("FAIL \(failure)")
    }
    exit(1)
}