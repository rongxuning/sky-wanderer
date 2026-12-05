import Foundation

/// Progress and readiness for the training-start GPS → GO button.
///
/// Progress maps horizontal accuracy onto 0…1. Worse than `weakMeters` stays near
/// zero; at or better than `readyMeters` the ring is full and the label can flip to GO.
/// When a paired watch is present, GPS arming also prewarms `startWatchApp` so the
/// phone can **recognize** optical HR before GO. Workout **recording** of HR starts
/// only after GO → LiveSession. Both phone and watch GPS must be ready (or the
/// watch wait times out) before GO.
enum StartGPSGate {
    /// Outdoor sports. Matches the start-map green signal band.
    static let outdoorReadyMeters = 25.0
    /// Indoor / gym. A coarse Wi‑Fi fix is enough to arm GO.
    static let indoorReadyMeters = 150.0
    /// Accuracies at or worse than this sit at progress 0.
    static let weakMeters = 100.0
    /// Give up waiting on a silent watch after this many seconds once the phone is ready.
    static let watchGiveUpSeconds: TimeInterval = 12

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

    /// Combined ring when a watch is also acquiring. Phone-only when `watchRequired` is false.
    /// When a watch is required but has not reported yet, keep the phone ring so GPS
    /// calibrate stays visible; readiness still waits on the watch (or the give-up timer).
    static func combinedProgress(
        phoneAccuracyMeters: Double?,
        watchAccuracyMeters: Double?,
        watchRequired: Bool,
        readyMeters: Double
    ) -> Double {
        let phone = progress(accuracyMeters: phoneAccuracyMeters, readyMeters: readyMeters)
        guard watchRequired else { return phone }
        guard watchAccuracyMeters != nil else { return phone }
        let watch = progress(accuracyMeters: watchAccuracyMeters, readyMeters: readyMeters)
        return min(phone, watch)
    }

    static func isCombinedReady(
        phoneAccuracyMeters: Double?,
        watchAccuracyMeters: Double?,
        watchRequired: Bool,
        readyMeters: Double,
        acquiringForSeconds: TimeInterval,
        watchGiveUpSeconds: TimeInterval = watchGiveUpSeconds
    ) -> Bool {
        let phoneReady = isReady(accuracyMeters: phoneAccuracyMeters, readyMeters: readyMeters)
        guard phoneReady else { return false }
        guard watchRequired else { return true }
        if isReady(accuracyMeters: watchAccuracyMeters, readyMeters: readyMeters) {
            return true
        }
        return acquiringForSeconds >= watchGiveUpSeconds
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
