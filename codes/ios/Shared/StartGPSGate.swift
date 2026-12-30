import Foundation

/// Progress and readiness for the training-start GPS → GO button.
///
/// Progress maps horizontal accuracy onto 0…1. Worse than `weakMeters` stays near
/// zero; at or better than `readyMeters` the ring is full and the label can flip to GO.
/// Arming uses **one** live sensor source at a time (`LiveSensorSource`): either the
/// watch or the phone. Readiness and ring fill come only from that source’s accuracy,
/// not from combining both devices. When the watch is the armed source, GPS arming may
/// also prewarm `startWatchApp` so the phone can **recognize** optical HR before GO.
/// Workout **recording** starts only after GO → LiveSession.
enum StartGPSGate {
    /// Outdoor sports. Matches the start-map green signal band.
    static let outdoorReadyMeters = 25.0
    /// Indoor / gym. A coarse Wi‑Fi fix is enough to arm GO.
    static let indoorReadyMeters = 150.0
    /// Accuracies at or worse than this sit at progress 0.
    static let weakMeters = 100.0

    static func readyMeters(outdoor: Bool) -> Double {
        outdoor ? outdoorReadyMeters : indoorReadyMeters
    }

    /// 0…1 ring fill from horizontal accuracy. Unknown accuracy stays at 0.
    static func progress(accuracyMeters: Double?, readyMeters: Double, weakMeters: Double = weakMeters) -> Double {
        guard let accuracyMeters, accuracyMeters >= 0, accuracyMeters.isFinite else { return 0 }
        if accuracyMeters <= readyMeters { return 1 }
        if accuracyMeters >= weakMeters { return 0 }
        let span = weakMeters - readyMeters
        guard span > 0 else { return 1 }
        return max(0, min(1, 1 - (accuracyMeters - readyMeters) / span))
    }

    static func isReady(accuracyMeters: Double?, readyMeters: Double) -> Bool {
        guard let accuracyMeters, accuracyMeters >= 0, accuracyMeters.isFinite else { return false }
        return accuracyMeters <= readyMeters
    }

    /// Button copy for each phase.
    static func label(phase: Phase) -> String {
        switch phase {
        case .idle: return "开始"
        case .acquiring: return "GPS"
        case .ready: return "GO"
        }
    }

    enum Phase: String, Equatable {
        case idle
        case acquiring
        case ready
    }
}

/// Compact payload for phone ↔ watch GPS warm-up before GO.
enum PhoneWatchGPSWarmup {
    static let key = "sky.gps.warmup.v1"
    static let phaseKey = "phase"
    static let accuracyKey = "accuracy"
    static let readyKey = "ready"

    enum Phase: String {
        case acquire
        case cancel
        case status
    }

    static func acquireMessage() -> [String: Any] {
        [key: [phaseKey: Phase.acquire.rawValue]]
    }

    static func cancelMessage() -> [String: Any] {
        [key: [phaseKey: Phase.cancel.rawValue]]
    }

    static func statusMessage(accuracyMeters: Double?, ready: Bool) -> [String: Any] {
        var body: [String: Any] = [
            phaseKey: Phase.status.rawValue,
            readyKey: ready
        ]
        if let accuracyMeters, accuracyMeters.isFinite {
            body[accuracyKey] = accuracyMeters
        }
        return [key: body]
    }

    static func parseStatus(_ message: [String: Any]) -> (accuracy: Double?, ready: Bool)? {
        guard let body = message[key] as? [String: Any] else { return nil }
        let phase = body[phaseKey] as? String
        guard phase == Phase.status.rawValue || phase == nil else { return nil }
        let accuracy = body[accuracyKey] as? Double
        let ready = body[readyKey] as? Bool ?? false
        return (accuracy, ready)
    }

    static func parseCommand(_ message: [String: Any]) -> Phase? {
        guard let body = message[key] as? [String: Any],
              let raw = body[phaseKey] as? String else { return nil }
        return Phase(rawValue: raw)
    }
}

/// Start page leaving the screen. GO and a resumed live workout must keep the watch session.
enum StartArmingCancelPolicy {
    /// `true` ends an unadopted watch prewarm. `false` keeps the parked mirror for LiveSession.
    static func shouldEndWatchPrewarm(launching: Bool, liveSessionRunning: Bool) -> Bool {
        !launching && !liveSessionRunning
    }
}

enum LiveSensorSource: String, Equatable {
    case watch
    case phone

    var displayLabel: String {
        switch self {
        case .watch: return "手表"
        case .phone: return "手机"
        }
    }
}

/// Showing the current position whenever the training map opens.
enum StartMapLocate {
    /// A cached fix this recent may place the marker while a fresh one is on its way.
    /// It only draws the marker. GO and the workout anchor still need a fresh fix.
    static let displaySeedMaxAge: TimeInterval = 10 * 60
    /// Approximate Location refreshes far less often.
    static let approximateSeedMaxAge: TimeInterval = 30 * 60
    /// Waits before restarting updates when no fresh fix has arrived since opening.
    static let retryDelays: [TimeInterval] = [8, 15]
    /// Share of the map on each edge where a drifting marker triggers a refit.
    static let frameEdgeFraction = 0.08

    /// Manual locate always centers the user. Opening the map does the same for a
    /// free run; with a course selected the map frames the course and the user together.
    static func followsUser(manual: Bool, automatic: Bool, coursePointCount: Int) -> Bool {
        manual || (automatic && coursePointCount < 2)
    }

    static func acceptsDisplaySeed(
        timestamp: Date,
        accuracyMeters: Double,
        shownTimestamp: Date?,
        approximate: Bool,
        now: Date = Date()
    ) -> Bool {
        guard accuracyMeters.isFinite, accuracyMeters >= 0 else { return false }
        let age = now.timeIntervalSince(timestamp)
        let limit = approximate ? approximateSeedMaxAge : displaySeedMaxAge
        guard age.isFinite, age >= -2, age <= limit else { return false }
        if let shownTimestamp, timestamp <= shownTimestamp { return false }
        return true
    }

    /// Stop before starting again when delivery was paused or the last fix is stale.
    static func shouldRestartUpdates(hasFreshFix: Bool, paused: Bool) -> Bool {
        paused || !hasFreshFix
    }

    static func retryDelay(attempt: Int) -> TimeInterval? {
        retryDelays.indices.contains(attempt) ? retryDelays[attempt] : nil
    }

    /// True when the marker, in map points, is at or past the edge of the view.
    static func userLeftFrame(x: Double, y: Double, width: Double, height: Double) -> Bool {
        guard width > 0, height > 0, x.isFinite, y.isFinite else { return false }
        let insetX = width * frameEdgeFraction
        let insetY = height * frameEdgeFraction
        return x < insetX || x > width - insetX || y < insetY || y > height - insetY
    }

    /// Reports one return per trip to the background. Permission prompts only make
    /// the scene inactive, so closing one leaves the camera alone.
    struct ForegroundReturn {
        private var wasInBackground = false

        mutating func returned(active: Bool, background: Bool) -> Bool {
            if background {
                wasInBackground = true
                return false
            }
            guard active, wasInBackground else { return false }
            wasInBackground = false
            return true
        }
    }
}
